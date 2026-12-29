import AppKit
import ServiceManagement

/**
 * @Author lt_xiaoyi
 * @Description 菜单栏按钮 + 自定义工作台面板。
 * 收纳：通过 macOS 27 的逐 App 可见性开关隐藏用户选择的第三方图标；
 * 展示：面板里只展示用户在偏好设置里勾选、排序好的 App 图标。
 * @Version 1.0
 */
@MainActor
final class StatusBarController: NSObject {
    private let toggleItem: NSStatusItem
    private let panel = PopupPanel()
    // 收纳状态统一由协调器持有，避免多处状态不一致。
    private var isRestricted: Bool { MenuBarVisibilityCoordinator.shared.restricted }
    private var outsideClickMonitor: Any?
    // 临时显示已收纳 App 的原菜单时，等待菜单关闭后恢复收纳。
    private var menuCloseMonitor: Any?
    private var menuCloseTimer: Timer?
    // 面板可见时的实时刷新定时器；工作台内容快照，避免内容没变也重建面板。
    private var refreshTimer: Timer?
    private var lastWorkbenchIDs: [String] = []

    /**
     * 创建菜单栏入口，注册系统事件，并在启动后恢复用户选择的第三方 App。
     */
    override init() {
        toggleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = toggleItem.button {
            button.image = Self.symbol("square.grid.2x2")
            button.target = self
            button.action = #selector(toggleClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("BarNest 工作台")
        }

        // 若还没辅助功能权限，主动弹一次系统授权（精确读取菜单栏图标必需）。
        if !MenuBarScanner.isTrusted {
            MenuBarScanner.requestPermission()
        }
        // 工作台数据源是「实时扫描 + 已收纳集合」，不再用硬编码的持久化名单。
        // 关键：绝不把当前扫描结果写死成配置——那会把假图标/一次性状态固化下来。
        // 顺手清掉历史版本误塞进收纳名单里的系统项（实时活动），它不属于这份名单。
        IconConfig.shared.purgeSystemEntries()
        IconConfig.shared.purgeLegacyStandIn()

        NotificationCenter.default.addObserver(
            self, selector: #selector(openPreferences), name: .notchOpenPreferences, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(collapseChanged), name: .notchCollapseChanged, object: nil
        )
        // 安全网：⌥⌘R 强制恢复；⌥⌘N 打开/关闭面板（按钮找不到也能用）。
        HotKeyMonitor.shared.install(
            onRestore: { [weak self] in MainActor.assumeIsolated { self?.forceRestore() } },
            onPanel: { [weak self] in MainActor.assumeIsolated { self?.togglePanel() } }
        )

        // 重启后恢复用户选中的第三方 App；系统播放模块不在逐 App 开关名单中。
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self else { return }
            let hidden = self.effectiveHidden()
            if !hidden.isEmpty || MenuBarVisibilityCoordinator.shared.hasSavedState {
                self.applyVisibility(enabled: !hidden.isEmpty)
            }
        }

        // App 启动或退出后刷新工作台；已选 App 的开关由启动事件重新应用。
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(appListChanged),
                       name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        nc.addObserver(self, selector: #selector(appListChanged),
                       name: NSWorkspace.didTerminateApplicationNotification, object: nil)

        // 该定时器只在面板打开时比较工作台 App 列表，不检查音乐或系统播放状态。
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfVisible() }
        }

    }

    /**
     * 导出 BarNest 自身状态，供诊断窗口和本地日志定位收纳问题。
     */
    func dumpDiagnosticsOnce() {
        var lines: [String] = []
        lines.append("time=\(Date())")
        lines.append("restricted=\(isRestricted)")
        lines.append("isTrusted=\(MenuBarScanner.isTrusted)")
        lines.append("collapsed=\(IconConfig.shared.collapsedIDs.sorted().joined(separator: ","))")
        let bench = IconConfig.shared.workbenchItems()
        lines.append("--- 工作台 (\(bench.count)) ---")
        for it in bench { lines.append("  \(it.bundleID) | \(it.name)") }
        let text = lines.joined(separator: "\n")
        NSLog("BarNest DIAG\n%@", text)
        try? text.write(toFile: "/tmp/notchtool-diag.txt", atomically: true, encoding: .utf8)
        let alt = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/BarNest-diag.txt")
        try? text.write(toFile: alt, atomically: true, encoding: .utf8)
    }

    /**
     * App 启动或退出后刷新工作台，并重新应用已选 App 的收纳状态。
     */
    @objc private func appListChanged() {
        refreshIfVisible()
        if isRestricted { applyVisibility(enabled: true) }
    }

    /**
     * 根据当前面板状态切换显示或关闭。
     */
    private func togglePanel() {
        panel.isVisible ? closePanel() : openPanel()
    }

    /**
     * 恢复 BarNest 收纳期间改变过的 App 菜单栏开关。
     */
    private func forceRestore() {
        clearMenuWatch()
        closePanel()
        Task { @MainActor [weak self] in
            self?.applyVisibility(enabled: false)
        }
    }

    /**
     * 响应菜单栏按钮的左右键点击。
     */
    @objc private func toggleClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
            return
        }
        panel.isVisible ? closePanel() : openPanel()
    }

    /**
     * 读取已收纳且仍在运行的 App，并在菜单栏按钮旁打开工作台。
     */
    private func openPanel() {
        // 工作台 = 用户已收纳的图标（且 App 仍在运行）。不依赖当前菜单栏显示状态，
        // 也不需要每次展开溢出区做深度扫描——打开更快、不会闪菜单。
        let selected = panelItems()
        lastWorkbenchIDs = selected.map(\.bundleID)
        panel.configure(items: selected) { [weak self] item in self?.activate(item) }
        // 用点击时的鼠标位置判断在哪块屏，并把面板弹在菜单栏按钮旁边。
        let screen = ScreenLocator.screenForMenuBarClick() ?? NSScreen.main ?? NSScreen.screens.first
        let anchorX = ScreenLocator.menuBarItemCenterX()
        if let screen { panel.show(on: screen, anchorX: anchorX) }
        installOutsideClickMonitor()
    }

    /**
     * 点击面板图标时，只临时显示这个 App 的菜单栏项，再打开它自己的原菜单。
     */
    private func activate(_ item: TrackedItem) {
        let bid = item.bundleID
        let coordinator = MenuBarVisibilityCoordinator.shared
        let needsTemporaryShow = isRestricted && IconConfig.shared.isCollapsed(bid)

        Task { @MainActor [weak self] in
            guard let self else { return }
            if needsTemporaryShow {
                do {
                    try await coordinator.setTemporarilyVisible(bid, visible: true)
                    try? await Task.sleep(for: .milliseconds(350))
                } catch {
                    self.showAlert("暂时无法显示图标", error.localizedDescription)
                    return
                }
            }
            let pressed = MenuBarAction.pressMenuBarItem(for: bid)
            if !pressed { IconStore.launch(item) }
            if needsTemporaryShow { self.restoreAfterMenu(bid: bid, pressed: pressed) }
        }
    }

    /**
     * 原菜单弹出后，等用户操作完（点击别处 / 关闭菜单 / 超时）再把图标收回。
     * 期间保持临时借用，避免菜单刚弹出就被收进溢出区导致窗口跳走。
     */
    private func restoreAfterMenu(bid: String, pressed: Bool) {
        clearMenuWatch()
        // AXPress 失败时没有菜单可等，立刻归还。
        guard pressed else {
            Task { try? await MenuBarVisibilityCoordinator.shared.setTemporarilyVisible(bid, visible: false) }
            return
        }
        menuCloseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // 延迟一点，等这次点击把菜单真正关掉。
                self?.menuCloseTimer?.invalidate()
                self?.menuCloseTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.finishMenu(bid: bid) }
                }
            }
        }
        // 硬兜底：任何情况下 8 秒内必须归还，防止图标永久留在菜单栏。
        menuCloseTimer = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishMenu(bid: bid) }
        }
    }

    /**
     * 菜单关闭后恢复目标 App 原先的收纳状态。
     *
     * - Parameter bid: 要重新收纳的 App bundle identifier。
     */
    private func finishMenu(bid: String) {
        clearMenuWatch()
        Task { try? await MenuBarVisibilityCoordinator.shared.setTemporarilyVisible(bid, visible: false) }
    }

    /**
     * 移除菜单关闭监听并取消对应的兜底定时器。
     */
    private func clearMenuWatch() {
        if let monitor = menuCloseMonitor { NSEvent.removeMonitor(monitor); menuCloseMonitor = nil }
        menuCloseTimer?.invalidate()
        menuCloseTimer = nil
    }

    /**
     * 关闭工作台并移除点击外部关闭监听。
     */
    private func closePanel() {
        panel.orderOut(nil)
        removeOutsideClickMonitor()
    }

    /**
     * 关闭工作台并展示偏好设置窗口。
     */
    @objc private func openPreferences() {
        closePanel()
        PreferencesWindow.shared.show { [weak self] in
            self?.refreshIfVisible()
        }
    }

    /**
     * 工作台只展示用户明确选择收纳且仍在运行的真实 App 图标。
     */
    private func panelItems() -> [TrackedItem] {
        IconConfig.shared.workbenchItems()
    }

    /**
     * 仅在工作台打开且 App 列表变化时重建图标，避免无变化时打断交互。
     */
    private func refreshIfVisible() {
        guard panel.isVisible else { return }
        let selected = panelItems()
        let ids = selected.map(\.bundleID)
        // 内容没变就不重建：定时刷新时避免闪烁、打断拖拽或右键菜单。
        guard ids != lastWorkbenchIDs else { return }
        lastWorkbenchIDs = ids
        panel.configure(items: selected) { [weak self] item in self?.activate(item) }
        // 不重新 show()：定时刷新时鼠标可能已移走，按鼠标位置重定位会让面板跳到别的屏幕。
    }

    // MARK: - 收纳 / 恢复

    /**
     * 返回偏好设置中用户明确选择的第三方 App；系统项目永远不写入收纳配置。
     *
     * - Returns: 可交给 macOS 27 逐 App 菜单栏开关处理的 bundle identifier 集合。
     */
    private func effectiveHidden() -> Set<String> {
        let selected = Set(IconConfig.shared.collapsedIDs.filter { !MenuBarBridge.isSystemOwned($0) })
        return MenuBarBridge.bundleIDsIncludingHosts(for: selected)
    }

    /**
     * 按当前偏好设置把第三方 App 的菜单栏开关写入系统配置。
     *
     * - Parameter enabled: true 时收纳当前勾选项，false 时恢复修改前的状态。
     */
    private func setRestricted(_ enabled: Bool) {
        guard !enabled || !effectiveHidden().isEmpty else {
            showAlert("还没有选择要收纳的图标", "请先在偏好设置中打开要收纳的 App 开关。")
            return
        }
        applyVisibility(enabled: enabled)
    }

    /**
     * 异步更新逐 App 菜单栏开关，避免等待系统偏好服务时阻塞界面。
     *
     * - Parameter enabled: 是否将当前勾选的第三方 App 从系统菜单栏隐藏。
     */
    private func applyVisibility(enabled: Bool) {
        let hidden = effectiveHidden()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await MenuBarVisibilityCoordinator.shared.setRestricted(enabled, hiddenIDs: hidden)
                self.updateIcon()
                if enabled { self.closePanel() }
                self.dumpDiagnosticsOnce()
            } catch {
                if case MenuBarBridgeError.noAccess = error,
                   MenuBarBridge.requestPreferencesAccess() {
                    do {
                        try await MenuBarVisibilityCoordinator.shared.setRestricted(enabled, hiddenIDs: hidden)
                        self.updateIcon()
                        if enabled { self.closePanel() }
                        self.dumpDiagnosticsOnce()
                        return
                    } catch {
                        self.showAlert("收纳失败", error.localizedDescription)
                        return
                    }
                }
                self.showAlert("收纳失败", error.localizedDescription)
            }
        }
    }

    /**
     * 根据协调器中的收纳状态更新菜单栏按钮图标。
     */
    private func updateIcon() {
        toggleItem.button?.image = Self.symbol(isRestricted ? "square.grid.2x2.fill" : "square.grid.2x2")
    }

    // MARK: - 右键菜单

    /**
     * 构建并展示 BarNest 菜单栏按钮的右键菜单。
     */
    private func showMenu() {
        let menu = NSMenu()
        let open = NSMenuItem(title: "打开工作台", action: #selector(openPanelFromMenu), keyEquivalent: "n")
        open.target = self
        open.keyEquivalentModifierMask = [.option, .command]
        menu.addItem(open)

        menu.addItem(.separator())
        let prefs = NSMenuItem(title: "偏好设置…", action: #selector(openPreferences), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)
        // 只统计第三方 App；原生系统模块不写入逐 App 收纳名单。
        let count = IconConfig.shared.collapsedIDs.filter {
            !MenuBarBridge.isSystemOwned($0)
        }.count
        let toggle = NSMenuItem(title: isRestricted ? "恢复菜单栏图标（或按 ⌥⌘R）" : "收纳已选图标（\(count) 个）",
                                action: #selector(toggleRestrict), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        let ax = NSMenuItem(title: WindowManager.shared.isTrusted ? "窗口操作权限：已开启 ✓" : "开启窗口操作权限…",
                            action: #selector(requestAX), keyEquivalent: "")
        ax.target = self
        menu.addItem(ax)
        let diag = NSMenuItem(title: "诊断信息…", action: #selector(showDiagnostics), keyEquivalent: "")
        diag.target = self
        menu.addItem(diag)
        let login = NSMenuItem(title: "开机启动", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 BarNest", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.autoenablesItems = false
        toggleItem.menu = menu
        toggleItem.button?.performClick(nil)
        toggleItem.menu = nil
    }

    /**
     * 偏好设置里拨动收纳开关后立即应用新的第三方 App 集合。
     */
    @objc private func collapseChanged() {
        let hidden = effectiveHidden()
        if !isRestricted {
            // 从非收纳态拨开了第一个开关 → 自动进入收纳态
            if !hidden.isEmpty { setRestricted(true) }
            return
        }
        if hidden.isEmpty {
            // 全部开关关掉 → 恢复全部图标
            forceRestore()
            return
        }
        applyVisibility(enabled: true)
        refreshIfVisible()
    }

    /**
     * 打开辅助功能权限设置页面。
     */
    @objc private func requestAX() { PreferencesWindow.openAccessibilitySettings() }

    /**
     * 从右键菜单打开工作台。
     */
    @objc private func openPanelFromMenu() { openPanel() }

    /**
     * 从右键菜单切换收纳和恢复状态。
     */
    @objc private func toggleRestrict() { setRestricted(!isRestricted) }

    /**
     * 注册或取消 BarNest 的登录时启动服务。
     */
    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch { NSLog("开机启动设置失败：\(error)") }
    }

    /**
     * 展示系统版本、权限和当前收纳状态，用于排查环境问题。
     */
    @objc private func showDiagnostics() {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let screens = NSScreen.screens.enumerated().map { i, s in
            "屏幕\(i + 1): \(Int(s.frame.width))x\(Int(s.frame.height)) origin=(\(Int(s.frame.minX)),\(Int(s.frame.minY)))\(s === NSScreen.main ? " [主屏]" : "")"
        }.joined(separator: "\n")
        let lines = [
            "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            "收纳方式：macOS 27 逐 App 菜单栏开关",
            "窗口操作权限：\(WindowManager.shared.isTrusted ? "已开启" : "未开启")",
            "当前状态：\(isRestricted ? "已收纳" : "未收纳")",
            "已选图标：\(IconConfig.shared.selectedBundleIDs.count) 个",
            screens,
        ]
        showAlert("BarNest 诊断", lines.joined(separator: "\n"))
    }

    /**
     * 展示 BarNest 提示窗口并将应用带到前台。
     *
     * - Parameters:
     *   - title: 提示标题。
     *   - message: 提示内容。
     */
    private func showAlert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - 点击外部关闭

    /**
     * 监听工作台外部点击，并排除菜单栏区域以保留按钮的切换行为。
     */
    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            // 点菜单栏区域（含我们的按钮）时不要在这里关闭，
            // 交给按钮自己的 action 做 toggle，否则「再点一次关闭」会被抢先执行成开启。
            if self != nil, ScreenLocator.isInMenuBar(event.locationInWindow) {
                return
            }
            MainActor.assumeIsolated { self?.closePanel() }
        }
    }

    /**
     * 移除工作台外部点击监听。
     */
    private func removeOutsideClickMonitor() {
        if let monitor = outsideClickMonitor { NSEvent.removeMonitor(monitor); outsideClickMonitor = nil }
    }

    /**
     * 应用退出时停止监听并恢复 BarNest 改写过的菜单栏开关。
     */
    func cleanup() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        clearMenuWatch()
        MenuBarVisibilityCoordinator.shared.restoreSynchronously()
        removeOutsideClickMonitor()
    }

    /**
     * 创建用于菜单栏按钮的模板系统图标。
     *
     * - Parameter name: SF Symbols 图标名称。
     * - Returns: 找到对应符号时返回模板图像。
     */
    private static func symbol(_ name: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        image?.isTemplate = true
        return image
    }
}
