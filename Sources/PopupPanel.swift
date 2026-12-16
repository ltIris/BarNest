import AppKit

/**
 * @Author lt_xiaoyi
 * @Description 原创设计的深色玻璃面板：标题栏 + 自选 App 图标网格 + 系统信息条。
 * @Version 1.0
 */
@MainActor
final class PopupPanel: NSPanel {
    private var items: [TrackedItem] = []
    private var onActivate: ((TrackedItem) -> Void)?
    private var refreshTimer: Timer?
    private var infoLabels: [Int: NSTextField] = [:]
    private var infoChips: [Int: NSView] = [:]
    private let gridHost = GridDropView()
    private let stats = SystemStats.shared
    private let timeLabel = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "工作台")
    private let headerDot = NSView()

    private let columns = 5
    private let cellW: CGFloat = 70
    private let cellH: CGFloat = 74
    private let headerH: CGFloat = 58
    private let footerH: CGFloat = 58

    /**
     * 创建无标题栏的工作台面板，并初始化基础窗口行为。
     */
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        buildUI()
    }

    /**
     * 创建标题、图标网格和系统状态信息条。
     */
    private func buildUI() {
        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .darkAqua)
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 18
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        contentView = effect

        // 标题区（具体 y 坐标在 layout() 里按面板高度确定）
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .white
        effect.addSubview(titleLabel)

        headerDot.wantsLayer = true
        headerDot.layer?.cornerRadius = 3.5
        headerDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
        effect.addSubview(headerDot)

        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .white.withAlphaComponent(0.55)
        effect.addSubview(countLabel)

        dateLabel.font = .systemFont(ofSize: 10)
        dateLabel.textColor = .white.withAlphaComponent(0.5)
        dateLabel.alignment = .right
        effect.addSubview(dateLabel)
        timeLabel.font = .systemFont(ofSize: 20, weight: .light)
        timeLabel.textColor = .white
        timeLabel.alignment = .right
        effect.addSubview(timeLabel)

        // 图标网格容器（支持接收拖拽 reorder）
        gridHost.frame = .zero
        gridHost.columns = columns
        gridHost.cellW = cellW
        gridHost.cellH = cellH
        gridHost.onDrop = { [weak self] bundleID, toIndex in
            self?.moveItem(bundleID, to: toIndex)
        }
        effect.addSubview(gridHost)

        // 系统信息条
        let infoBar = NSView()
        infoBar.wantsLayer = true
        infoBar.layer?.cornerRadius = 10
        infoBar.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
        effect.addSubview(infoBar)
        infoBar.frame = NSRect(x: 14, y: 12, width: 100, height: footerH - 20)
        self.infoBar = infoBar

        let fields: [(String, Int)] = [("处理器", 0), ("内存", 1), ("网络", 2), ("磁盘", 3)]
        for (name, idx) in fields {
            let chip = NSView(frame: .zero)
            let t = NSTextField(labelWithString: name)
            t.font = .systemFont(ofSize: 9, weight: .medium)
            t.textColor = .white.withAlphaComponent(0.55)
            t.alignment = .center
            chip.addSubview(t)
            let v = NSTextField(labelWithString: "—")
            v.font = .systemFont(ofSize: 12, weight: .semibold)
            v.textColor = .white
            v.alignment = .center
            chip.addSubview(v)
            infoLabels[idx] = v
            infoChips[idx] = chip
            infoBar.addSubview(chip)
        }

        stats.start()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        refresh()
    }

    private var infoBar: NSView = NSView()

    /**
     * 设置工作台展示的 App 和点击图标时的回调。
     *
     * - Parameters:
     *   - items: 按用户顺序展示的已收纳 App。
     *   - onActivate: 用户点击图标后的处理闭包。
     */
    func configure(items: [TrackedItem], onActivate: @escaping (TrackedItem) -> Void) {
        self.items = items
        self.onActivate = onActivate
        rebuildGrid()
        layout()
    }

    /**
     * 根据当前 App 列表重建图标网格并更新空状态文案。
     */
    private func rebuildGrid() {
        for v in gridHost.subviews { v.removeFromSuperview() }
        if items.isEmpty {
            if !MenuBarScanner.isTrusted {
                countLabel.stringValue = "⚠️ 需先授权 → 窗口操作权限"
            } else if IconConfig.shared.collapsedIDs.isEmpty {
                // 工作台为空不等于「菜单栏没图标」：只是还没收纳任何图标。
                countLabel.stringValue = "尚未收纳 · 右键 → 偏好设置"
            } else {
                countLabel.stringValue = "已收纳应用未运行 → 偏好设置"
            }
        } else {
            countLabel.stringValue = "\(items.count) 个已收纳 · 点击打开原菜单"
        }

        let rows = (items.count + columns - 1) / columns
        let gridH = CGFloat(rows) * cellH
        // 关键：这里只按 gridH 计算每个格子「在网格内部」的位置，
        // gridHost 自身的 frame（尤其 origin）一律由 layout() 统一设置。
        // 以前在这里写 gridHost.frame = (0, 0, ...)，拖拽重排后不调 layout()，
        // 网格就会整体下移、最后一行压到信息条上。
        for (i, item) in items.enumerated() {
            let col = i % columns
            let row = i / columns
            let x = CGFloat(col) * cellW
            // AppKit 坐标，底部为 0：第一行在最上面
            let y = gridH - CGFloat(row + 1) * cellH
            let cell = IconCell(item: item,
                                frame: NSRect(x: x, y: y, width: cellW, height: cellH))
            cell.onActivate = { [weak self] in self?.activate(item) }
            cell.onContextMenu = { [weak self] point in self?.showItemMenu(item, from: cell, at: point) }
            gridHost.addSubview(cell)
        }
    }

    /**
     * 拖拽到位后重排：只改顺序，不动收藏状态。持久化到 IconConfig。
     */
    private func moveItem(_ bundleID: String, to index: Int) {
        guard items.contains(where: { $0.bundleID == bundleID }) else { return }
        var ids = items.map(\.bundleID)
        ids.removeAll { $0 == bundleID }
        let target = max(0, min(index, ids.count))
        ids.insert(bundleID, at: target)
        IconConfig.shared.selectedBundleIDs = ids
        // 按新顺序重排当前数据并刷新（下拉顺序即新顺序）。
        items = ids.compactMap { id in self.items.first { $0.bundleID == id } }
        rebuildGrid()
        // 重排后重新计算网格容器坐标，避免拖拽后覆盖底部信息条。
        layout()
    }

    /**
     * 按图标行数计算面板尺寸和各子视图的位置。
     */
    private func layout() {
        let rows = (items.count + columns - 1) / columns
        let usedCols = min(columns, max(1, items.count))
        let gridW = CGFloat(usedCols) * cellW
        let gridH = CGFloat(rows) * cellH
        let width = max(340, gridW + 28)
        let height = headerH + gridH + footerH

        // 实时刷新导致图标增减时，保持面板顶边贴着菜单栏不动，避免上下跳动。
        let savedTop = frame.maxY
        setContentSize(NSSize(width: width, height: height))
        contentView?.frame = NSRect(x: 0, y: 0, width: width, height: height)
        if savedTop > 0 {
            setFrameOrigin(NSPoint(x: frame.minX, y: savedTop - frame.height))
        }

        // 标题区固定在面板顶部（AppKit 原点左下，顶部 y = height - ...）
        headerDot.frame = NSRect(x: 16, y: height - 24, width: 7, height: 7)
        titleLabel.frame = NSRect(x: 30, y: height - 29, width: 120, height: 20)
        countLabel.frame = NSRect(x: 16, y: height - 44, width: 180, height: 14)
        timeLabel.frame = NSRect(x: width - 108, y: height - 40, width: 92, height: 28)
        dateLabel.frame = NSRect(x: width - 108, y: height - 16, width: 92, height: 14)

        // 从下往上：信息条 → App 图标网格 → 标题区。
        let gridBottom = footerH + 2
        gridHost.frame = NSRect(x: 14, y: gridBottom, width: gridW, height: gridH)
        gridHost.isHidden = items.isEmpty
        infoBar.frame = NSRect(x: 14, y: 12, width: width - 28, height: footerH - 20)

        // 4 个状态格子按信息条实际宽度等分，中文标签也不会挤在一起。
        let chipW = (width - 36) / 4
        for (idx, chip) in infoChips {
            chip.frame = NSRect(x: CGFloat(idx) * chipW + 10, y: 6, width: chipW, height: footerH - 30)
            if let label = chip.subviews[0] as? NSTextField {
                label.frame = NSRect(x: 0, y: chip.frame.height - 13, width: chipW, height: 12)
            }
            if let value = chip.subviews[1] as? NSTextField {
                value.frame = NSRect(x: 0, y: 0, width: chipW, height: chip.frame.height - 14)
            }
        }
    }

    /**
     * 将面板定位在指定屏幕的菜单栏按钮附近并显示。
     *
     * - Parameters:
     *   - screen: 面板所在的屏幕。
     *   - anchorX: 菜单栏按钮的水平中心点；缺省时使用屏幕默认位置。
     */
    func show(on screen: NSScreen, anchorX: CGFloat? = nil) {
        layout()
        let origin = ScreenLocator.origin(forPanelSize: frame.size, on: screen, anchorX: anchorX)
        setFrameOrigin(origin)
        orderFront(nil)
    }

    /**
     * 收起工作台并把 App 激活交给控制器处理。
     *
     * - Parameter item: 用户点击的 App 图标。
     */
    private func activate(_ item: TrackedItem) {
        orderOut(nil)
        onActivate?(item)
    }

    /**
     * 展示 App 的打开、隐藏、退出和窗口位置菜单。
     *
     * - Parameters:
     *   - item: 菜单对应的 App。
     *   - cell: 图标所在视图，用于定位菜单。
     *   - point: 触发菜单的鼠标位置；缺省时使用图标下方位置。
     */
    private func showItemMenu(_ item: TrackedItem, from cell: NSView, at point: NSPoint?) {
        let menu = NSMenu()
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: item.bundleID).first

        let open = NSMenuItem(title: "打开 / 激活", action: #selector(openItem), keyEquivalent: "")
        open.target = self
        open.representedObject = item
        menu.addItem(open)

        if let app, !app.isHidden {
            let hide = NSMenuItem(title: "隐藏 \(app.localizedName ?? "")", action: #selector(hideItem), keyEquivalent: "")
            hide.target = self; hide.representedObject = item
            menu.addItem(hide)
        }
        if app != nil {
            let quit = NSMenuItem(title: "退出", action: #selector(quitItem), keyEquivalent: "")
            quit.target = self; quit.representedObject = item
            menu.addItem(quit)
        }
        menu.addItem(.separator())

        let winMenu = NSMenu()
        var group = -1
        for preset in WindowPreset.allCases {
            if preset.group != group {
                if group >= 0 { winMenu.addItem(.separator()) }
                group = preset.group
            }
            let mi = NSMenuItem(title: preset.rawValue, action: #selector(windowAction), keyEquivalent: "")
            mi.target = self
            mi.representedObject = ["item": item, "preset": preset] as [String: Any]
            winMenu.addItem(mi)
        }
        if !WindowManager.shared.isTrusted {
            let tip = NSMenuItem(title: "⚠️ 需先授权辅助功能", action: #selector(openAXSettings), keyEquivalent: "")
            tip.target = self
            winMenu.addItem(.separator())
            winMenu.addItem(tip)
        }
        let winItem = NSMenuItem(title: "窗口位置", action: nil, keyEquivalent: "")
        winItem.submenu = winMenu
        menu.addItem(winItem)

        menu.addItem(.separator())
        let prefs = NSMenuItem(title: "偏好设置…", action: #selector(openPrefs), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)

        // event.locationInWindow 转成 cell 局部坐标；这样点哪一列菜单就在哪一列弹出。
        let localPoint: NSPoint
        if let point, let win = cell.window {
            localPoint = cell.convert(point, from: win.contentView)
        } else {
            localPoint = NSPoint(x: cell.bounds.midX, y: cell.bounds.minY + 6)
        }
        menu.popUp(positioning: nil, at: localPoint, in: cell)
    }

    /**
     * 从右键菜单激活对应 App。
     *
     * - Parameter sender: 保存目标 App 的菜单项。
     */
    @objc private func openItem(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? TrackedItem else { return }
        activate(item)
    }
    /**
     * 从右键菜单隐藏对应的运行中 App。
     *
     * - Parameter sender: 保存目标 App 的菜单项。
     */
    @objc private func hideItem(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? TrackedItem,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: item.bundleID).first else { return }
        app.hide()
    }
    /**
     * 退出目标 App，并在正常退出请求未结束其 Helper 进程时清理同一 App 包下的残留进程。
     *
     * - Parameter sender: 保存目标 App 的菜单项。
     */
    @objc private func quitItem(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? TrackedItem else { return }
        let runningApps = NSWorkspace.shared.runningApplications
        let app = runningApps.first { $0.bundleIdentifier == item.bundleID }
        let appURL = app.flatMap { AppIdentity.host(for: $0)?.url }
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID)
        guard let hostURL = appURL.flatMap({ AppIdentity.outermostApp(startingAt: $0) }) ?? appURL else { return }
        let hostPath = hostURL.standardizedFileURL.path
        let relatedApps = runningApps.filter { app in
            guard let appURL = AppIdentity.host(for: app)?.url else { return false }
            return appURL.standardizedFileURL.path == hostPath
        }
        guard !relatedApps.isEmpty else { return }

        // 先走 macOS 正常退出流程；Helper 或忽略退出请求的进程残留时，再结束同一 .app 的原进程。
        let processIDs = relatedApps.map(\.processIdentifier)
        relatedApps.forEach { $0.terminate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            for processID in processIDs {
                guard let survivor = NSRunningApplication(processIdentifier: processID),
                      AppIdentity.host(for: survivor)?.url.standardizedFileURL.path == hostPath else { continue }
                survivor.forceTerminate()
            }
        }
    }
    /**
     * 将窗口位置菜单项对应的预设应用到目标 App。
     *
     * - Parameter sender: 同时保存目标 App 与位置预设的菜单项。
     */
    @objc private func windowAction(_ sender: NSMenuItem) {
        guard let dict = sender.representedObject as? [String: Any],
              let item = dict["item"] as? TrackedItem, let preset = dict["preset"] as? WindowPreset else { return }
        WindowManager.shared.apply(preset, to: item.bundleID)
    }
    /**
     * 请求窗口管理所需的辅助功能权限。
     */
    @objc private func requestAX() { WindowManager.shared.requestPermission() }

    /**
     * 打开 macOS 的辅助功能授权设置页面。
     */
    @objc private func openAXSettings() { PreferencesWindow.openAccessibilitySettings() }

    /**
     * 收起工作台并打开 BarNest 偏好设置。
     */
    @objc private func openPrefs() {
        orderOut(nil)
        NotificationCenter.default.post(name: .notchOpenPreferences, object: nil)
    }

    /**
     * 刷新处理器、内存、网络、磁盘和当前日期时间的显示。
     */
    private func refresh() {
        infoLabels[0]?.stringValue = "\(Int(stats.cpuUsage))%"
        infoLabels[1]?.stringValue = "\(Int(stats.memoryUsed / 1024 / 1024 / 1024))%"
        infoLabels[2]?.stringValue = "↑\(Int(stats.netUp)) ↓\(Int(stats.netDown))"
        infoLabels[3]?.stringValue = "\(Int(stats.diskUsed))%"
        let f = DateFormatter(); f.dateFormat = "HH:mm"; timeLabel.stringValue = f.string(from: Date())
        let d = DateFormatter(); d.dateFormat = "M月d日 EEE"; dateLabel.stringValue = d.string(from: Date())
    }

    /**
     * 关闭面板前停止本面板持有的刷新定时器。
     */
    override func close() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        super.close()
    }
}

/**
 * @Author lt_xiaoyi
 * @Description 展示单个应用图标，并处理点击、右键菜单和拖动。
 * @Version 1.0
 */
@MainActor
final class IconCell: NSView, NSDraggingSource {
    let item: TrackedItem
    var isDraggable = true
    private var dragOrigin: NSPoint?
    var onActivate: (() -> Void)?
    var onContextMenu: ((NSPoint) -> Void)?
    private let hover = NSView()

    /**
     * 创建 App 图标单元，并设置图标和名称视图。
     *
     * - Parameters:
     *   - item: 要展示的 App。
     *   - frame: 单元格在网格中的位置和大小。
     */
    init(item: TrackedItem, frame: NSRect) {
        self.item = item
        super.init(frame: frame)
        wantsLayer = true

        hover.wantsLayer = true
        hover.layer?.cornerRadius = 12
        hover.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.0).cgColor
        hover.frame = NSRect(x: 4, y: 4, width: frame.width - 8, height: frame.height - 8)
        addSubview(hover)

        let iv = NSImageView(frame: NSRect(x: (frame.width - 40) / 2, y: frame.height - 50, width: 40, height: 40))
        iv.image = item.icon
        iv.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iv)

        let name = NSTextField(labelWithString: item.name)
        name.font = .systemFont(ofSize: 10)
        name.textColor = .white.withAlphaComponent(0.85)
        name.alignment = .center
        name.lineBreakMode = .byTruncatingTail
        name.frame = NSRect(x: 2, y: 8, width: frame.width - 4, height: 14)
        addSubview(name)
    }

    required init?(coder: NSCoder) { fatalError() }

    /**
     * 记录鼠标按下位置，供后续区分点击和拖动。
     *
     * - Parameter event: 当前鼠标事件。
     */
    override func mouseDown(with event: NSEvent) {
        // 记录按下位置；拖动超过阈值才发起拖拽，否则抬起视为点击。
        dragOrigin = convert(event.locationInWindow, from: nil)
    }
    /**
     * 鼠标移动超过拖动阈值后发起图标重排操作。
     *
     * - Parameter event: 当前鼠标拖动事件。
     */
    override func mouseDragged(with event: NSEvent) {
        guard isDraggable else { return }
        guard let origin = dragOrigin else { return }
        let p = convert(event.locationInWindow, from: nil)
        guard hypot(p.x - origin.x, p.y - origin.y) > 6 else { return }
        dragOrigin = nil
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(item.bundleID, forType: .string)
        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        draggingItem.setDraggingFrame(bounds, contents: item.icon)
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }
    /**
     * 鼠标在图标范围内抬起时激活对应 App。
     *
     * - Parameter event: 当前鼠标事件。
     */
    override func mouseUp(with event: NSEvent) {
        defer { dragOrigin = nil }
        let p = convert(event.locationInWindow, from: nil)
        if bounds.contains(p), event.buttonNumber == 0 {
            onActivate?()
        }
    }

    // MARK: NSDraggingSource
    /**
     * 声明图标拖动在本应用内执行移动操作。
     *
     * - Parameters:
     *   - session: 当前拖动会话。
     *   - context: 拖动操作发生的上下文。
     * - Returns: 允许执行的拖动操作。
     */
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return .move
    }
    /**
     * 拖动结束时清理按下位置记录。
     *
     * - Parameters:
     *   - session: 已结束的拖动会话。
     *   - point: 拖动结束的屏幕坐标。
     *   - operation: 系统最终执行的拖动操作。
     */
    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        dragOrigin = nil
    }
    /**
     * 在图标上点击右键时请求显示上下文菜单。
     *
     * - Parameter event: 当前右键事件。
     */
    override func rightMouseDown(with event: NSEvent) {
        onContextMenu?(event.locationInWindow)
    }
    /**
     * 鼠标进入图标区域时显示悬停底色。
     *
     * - Parameter event: 当前鼠标事件。
     */
    override func mouseEntered(with event: NSEvent) { setHover(0.12) }

    /**
     * 鼠标离开图标区域时清除悬停底色。
     *
     * - Parameter event: 当前鼠标事件。
     */
    override func mouseExited(with event: NSEvent) { setHover(0.0) }

    /**
     * 设置图标悬停底色的透明度。
     *
     * - Parameter alpha: 背景色透明度。
     */
    private func setHover(_ alpha: CGFloat) {
        hover.layer?.backgroundColor = NSColor.white.withAlphaComponent(alpha).cgColor
    }
    /**
     * 按当前单元格范围更新鼠标进入和离开的追踪区域。
     */
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self, userInfo: nil))
    }
}

/**
 * @Author lt_xiaoyi
 * @Description 接收图标拖动并计算网格中的目标位置。
 * @Version 1.0
 */
@MainActor
final class GridDropView: NSView {
    var columns: Int = 5
    var cellW: CGFloat = 70
    var cellH: CGFloat = 74
    var onDrop: ((String, Int) -> Void)?

    /**
     * 创建接收图标拖放的网格视图。
     *
     * - Parameter frameRect: 网格视图的位置和大小。
     */
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.string])
    }
    required init?(coder: NSCoder) { fatalError() }

    /**
     * 检查拖入数据是否包含可识别的 App bundle identifier。
     *
     * - Parameter sender: 当前拖放会话。
     * - Returns: 可移动的数据返回 move，否则拒绝操作。
     */
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.string(forType: .string) == nil ? [] : .move
    }
    /**
     * 保持有效拖动会话的移动操作。
     *
     * - Parameter sender: 当前拖放会话。
     * - Returns: move 操作。
     */
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .move }

    /**
     * 允许进入网格的有效拖动数据执行放置。
     *
     * - Parameter sender: 当前拖放会话。
     * - Returns: true 表示继续执行放置。
     */
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

    /**
     * 将放置坐标换算为网格索引，并通知面板保存新的顺序。
     *
     * - Parameter sender: 当前拖放会话。
     * - Returns: bundle identifier 有效且回调完成时返回 true。
     */
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let bundleID = sender.draggingPasteboard.string(forType: .string) else { return false }
        // sender.draggingLocation 是本视图坐标（左下原点）；把中心点换算成网格索引。
        let p = convert(sender.draggingLocation, from: nil)
        let col = max(0, min(columns - 1, Int(p.x / cellW)))
        // AppKit y 自下而上，第一行在顶部：row 0 = 最上面一行。
        let row = max(0, Int((bounds.height - p.y) / cellH))
        let index = row * columns + col
        onDrop?(bundleID, index)
        return true
    }
}

extension Notification.Name {
    static let notchOpenPreferences = Notification.Name("notchOpenPreferences")
    static let notchCollapseChanged = Notification.Name("notchCollapseChanged")
}
