import AppKit
import ApplicationServices

/**
 * @Author lt_xiaoyi
 * @Description 通过 MenuBarAgent 的辅助功能树读取菜单栏图标。
 * 元素可能缺少标题，因此优先使用所属进程识别应用；系统项不纳入第三方图标列表。
 * @Version 1.0
 */
enum MenuBarScanner {
    private static let nowPlayingIdentifier = "com.apple.menuextra.now-playing"

    /**
     * 检查当前进程是否获得辅助功能权限。
     *
     * - Returns: 已授权时返回 true。
     */
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /**
     * 排除原生“正在播放”模块和贴近屏幕右侧的宽型系统组件。
     * 此判断只用于扫描候选图标，不读取播放状态，也不修改系统模块。
     *
     * - Parameter leaf: MenuBarAgent 辅助功能树中的菜单栏元素。
     * - Returns: 元素属于原生播放模块或系统扩展区时返回 true。
     */
    static func isSystemZoneElement(_ leaf: AXUIElement) -> Bool {
        if string(leaf, "AXIdentifier") == nowPlayingIdentifier { return true }
        guard let x = positionX(leaf) else { return false }
        if let w = width(leaf), w >= 100, let screen = NSScreen.main,
           x >= screen.frame.width - 460 {
            return true
        }
        return false
    }

    /**
     * 请求 macOS 展示辅助功能授权提示。
     */
    static func requestPermission() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    /**
     * 扫描当前可见的第三方菜单栏图标，不展开系统溢出菜单。
     *
     * - Returns: 按菜单栏位置排序的可见 App 图标。
     */
    static func scanRealIcons() -> [TrackedItem] {
        scan(includeHidden: false)
    }

    /**
     * 深度扫描：额外把「被藏进溢出区」的图标也读出来（收纳后、或菜单栏空间不足被系统自动隐藏的）。
     * 实现方式是临时展开 MenuBarAgent 的溢出菜单、读完立刻关掉，全程约 0.3 秒。
     */
    /**
     * 扫描当前可见图标及系统收纳区内的第三方图标。
     *
     * 临时展开溢出菜单读取隐藏项，完成后立即关闭菜单。
     *
     * - Returns: 按可见状态和菜单栏位置排序的 App 图标。
     */
    static func scanAllIcons() -> [TrackedItem] {
        scan(includeHidden: true)
    }

    // MARK: - 实现

    /**
     * 遍历 MenuBarAgent 的辅助功能树并归并到宿主 App。
     *
     * - Parameter includeHidden: 是否临时展开溢出菜单并读取其中的图标。
     * - Returns: 去重后的第三方菜单栏图标。
     */
    private static func scan(includeHidden: Bool) -> [TrackedItem] {
        guard isTrusted else { return [] }
        guard let agent = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.apple.MenuBarAgent"
        }) else { return [] }

        let axAgent = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(axAgent, 1.0)

        var ordered: [(item: TrackedItem, x: CGFloat, hidden: Bool)] = []
        var seen = Set<String>()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let agentPID = agent.processIdentifier

        // 收集当前树里所有可识别的第三方图标。
        func collect(hidden: Bool) {
            for leaf in menuBarButtons(axAgent) {
                let leafX = positionX(leaf)
                // 播放模块按系统标识排除；宽型实时活动按位置排除，避免把它归给宿主 App。
                // Apple bundle 还会在下方统一过滤，避免系统菜单项进入用户的收纳名单。
                if isSystemZoneElement(leaf) { continue }
                let pid = pid(of: leaf)
                guard pid > 0, pid != ownPID, pid != agentPID else { continue }
                guard let app = NSRunningApplication(processIdentifier: pid),
                      let bid = app.bundleIdentifier,
                      bid != Bundle.main.bundleIdentifier,
                      !bid.hasPrefix("com.apple.") else { continue }
                guard !seen.contains(bid) else { continue }
                seen.insert(bid)
                // 名字和图标都从「宿主 App」取：飞书这类由 Helper 承载状态项的
                // 情况，否则列表里会显示成「Lark Helper」而不是「飞书」。
                let host = AppIdentity.host(for: app)
                let name = host?.name ?? app.localizedName ?? (bid as NSString).lastPathComponent
                let img = host.flatMap { NSWorkspace.shared.icon(forFile: $0.url.path) }
                ordered.append((TrackedItem(bundleID: bid, name: name, icon: img),
                                leafX ?? .greatestFiniteMagnitude, hidden))
            }
        }

        collect(hidden: false)

        if includeHidden, let overflow = overflowIndicator(axAgent) {
            _ = AXUIElementPerformAction(overflow, kAXPressAction as CFString)
            // 等待系统完成溢出菜单展开后再读取辅助功能树。
            usleep(220_000)
            collect(hidden: true)
            // 立刻关闭：再按一次折叠；ESC 兜底。
            _ = AXUIElementPerformAction(overflow, kAXPressAction as CFString)
            usleep(60_000)
            postEscape()
        }

        // 可见图标按菜单栏上的真实位置从左到右排序；隐藏图标排在其后。
        return ordered
            .sorted { a, b in
                if a.hidden != b.hidden { return !a.hidden }
                return a.x < b.x
            }
            .map(\.item)
    }

    /**
     * 从 MenuBarAgent 窗口层级中筛选菜单栏按钮和菜单项。
     *
     * - Parameter axAgent: MenuBarAgent 的辅助功能根元素。
     * - Returns: 所有 AXButton 和 AXMenuBarItem 元素。
     */
    private static func menuBarButtons(_ axAgent: AXUIElement) -> [AXUIElement] {
        var result: [AXUIElement] = []
        collectMenuBarButtons(axAgent, into: &result)
        return result
    }

    /**
     * 递归遍历 MenuBarAgent 的辅助功能树，兼容系统更新后新增的中间容器节点。
     *
     * - Parameters:
     *   - element: 当前辅助功能节点。
     *   - result: 收集菜单栏按钮的结果数组。
     */
    private static func collectMenuBarButtons(_ element: AXUIElement, into result: inout [AXUIElement]) {
        let role = string(element, kAXRoleAttribute)
        if role == "AXButton" || role == "AXMenuBarItem" {
            result.append(element)
        }
        for child in children(element) {
            collectMenuBarButtons(child, into: &result)
        }
    }

    /**
     * 查找菜单栏右侧用于展开隐藏项目的溢出入口。
     *
     * - Parameter axAgent: MenuBarAgent 的辅助功能根元素。
     * - Returns: 找到的入口元素；未找到时返回 nil。
     */
    private static func overflowIndicator(_ axAgent: AXUIElement) -> AXUIElement? {
        findElement(axAgent) { string($0, "AXIdentifier") == "menu-bar-overflow-indicator" }
    }

    /**
     * 递归查找满足条件的辅助功能节点。
     *
     * - Parameters:
     *   - element: 当前辅助功能节点。
     *   - predicate: 节点筛选条件。
     * - Returns: 找到的第一个节点。
     */
    private static func findElement(_ element: AXUIElement, where predicate: (AXUIElement) -> Bool) -> AXUIElement? {
        if predicate(element) { return element }
        for child in children(element) {
            if let match = findElement(child, where: predicate) { return match }
        }
        return nil
    }

    /**
     * 向当前应用发送 Escape，作为关闭溢出菜单的兜底操作。
     */
    private static func postEscape() {
        let down = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true)
        down?.post(tap: .cghidEventTap)
        let up = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: false)
        up?.post(tap: .cghidEventTap)
    }

    /**
     * 读取辅助功能元素的直接子节点。
     *
     * - Parameter el: 要读取的父元素。
     * - Returns: 读取成功时返回子元素数组，否则返回空数组。
     */
    private static func children(_ el: AXUIElement) -> [AXUIElement] {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &ref) == .success else { return [] }
        return ref as? [AXUIElement] ?? []
    }

    /**
     * 获取辅助功能元素所属进程的 PID。
     *
     * - Parameter el: 要查询的辅助功能元素。
     * - Returns: 元素所属进程的 PID；查询失败时为 0。
     */
    private static func pid(of el: AXUIElement) -> pid_t {
        var p: pid_t = 0
        AXUIElementGetPid(el, &p)
        return p
    }

    /**
     * 读取辅助功能元素的字符串属性。
     *
     * - Parameters:
     *   - el: 要查询的辅助功能元素。
     *   - attr: 属性名称。
     * - Returns: 属性字符串；读取失败或类型不符时返回空字符串。
     */
    private static func string(_ el: AXUIElement, _ attr: String) -> String {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success, let raw = v else { return "" }
        return (raw as? String) ?? ""
    }

    /**
     * 读取辅助功能元素的宽度。
     *
     * - Parameter el: 要查询的辅助功能元素。
     * - Returns: 成功读取时返回宽度，属性不可用时返回 nil。
     */
    private static func width(_ el: AXUIElement) -> CGFloat? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &v) == .success,
              let raw = v, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(raw as! AXValue, .cgSize, &s) ? s.width : nil
    }

    /**
     * 读取辅助功能元素屏幕位置的水平坐标。
     *
     * - Parameter el: 要查询的辅助功能元素。
     * - Returns: 成功读取时返回 x 坐标，属性不可用时返回 nil。
     */
    private static func positionX(_ el: AXUIElement) -> CGFloat? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &v) == .success,
              let raw = v, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        let ax = raw as! AXValue
        var p = CGPoint.zero
        return AXValueGetValue(ax, .cgPoint, &p) ? p.x : nil
    }
}
