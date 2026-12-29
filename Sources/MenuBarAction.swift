import AppKit
import ApplicationServices

/**
 * @Author lt_xiaoyi
 * @Description 复刻 iBar 的核心交互：点击面板里的图标时，对该 App 真实的菜单栏项做 AXPress，
 * 从而弹出 App 原本的菜单（例如 Logitech G HUB 的设备/配置文件菜单）。
 * @Version 1.0
 */
enum MenuBarAction {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    // 触发指定 App 菜单栏状态项的原始菜单。成功返回 true。
    //
    // macOS 27 上图标由 MenuBarAgent 统一合成，所以首选「在 MenuBarAgent 的 AX 树里
    // 按 PID 找到该 App 的图标按钮」——空文本图标（微信/Pane/QQ 等）也能精确命中。
    // 找不到再回退到 App 自己的 AXExtrasMenuBar。
    @discardableResult
    static func pressMenuBarItem(for bundleID: String) -> Bool {
        guard isTrusted else { return false }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return false }

        if let item = itemInMenuBarAgent(for: app.processIdentifier), press(item) { return true }
        if let item = itemInOwnExtrasMenuBar(app), press(item) { return true }
        return false
    }

    // 在 MenuBarAgent 窗口树里，找到归属该 PID 的菜单栏图标元素。
    private static func itemInMenuBarAgent(for pid: pid_t) -> AXUIElement? {
        guard let agent = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.apple.MenuBarAgent"
        }) else { return nil }
        let axAgent = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(axAgent, 0.4)
        return findElement(axAgent) { leaf in
            let role = string(leaf, kAXRoleAttribute)
            guard role == "AXButton" || role == "AXMenuBarItem" else { return false }
            var ownerPID: pid_t = 0
            AXUIElementGetPid(leaf, &ownerPID)
            return ownerPID == pid
        }
    }

    // 回退：App 自己的 AXExtrasMenuBar 状态项。
    private static func itemInOwnExtrasMenuBar(_ app: NSRunningApplication) -> AXUIElement? {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.3)
        var barRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXExtrasMenuBarAttribute as CFString, &barRef) == .success,
              let raw = barRef, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let bar = raw as! AXUIElement
        return children(bar).first
    }

    // MARK: - 触发

    private static func press(_ item: AXUIElement) -> Bool {
        var actions: CFArray?
        guard AXUIElementCopyActionNames(item, &actions) == .success,
              let names = actions as? [String], names.contains("AXPress") else { return false }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }

    private static func children(_ el: AXUIElement) -> [AXUIElement] {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &ref) == .success else { return [] }
        return ref as? [AXUIElement] ?? []
    }

    /**
     * 递归查找菜单栏元素，兼容 macOS 更新后改变的 AX 层级。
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

    private static func string(_ el: AXUIElement, _ attr: String) -> String {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success, let raw = v else { return "" }
        return (raw as? String) ?? ""
    }

}
