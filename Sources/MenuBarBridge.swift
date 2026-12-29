import AppKit
import Foundation

/**
 * @Author lt_xiaoyi
 * @Description 表示读取、解析或写入 macOS 27 菜单栏偏好设置时发生的错误。
 * @Version 1.0
 */
enum MenuBarBridgeError: LocalizedError {
    case noAccess
    case invalidPreferences
    case writeFailed(String)

    /**
     * 返回适合向用户展示的错误说明。
     */
    var errorDescription: String? {
        switch self {
        case .noAccess:
            return "无法读取菜单栏配置。macOS 27.3 及以上请在文件选择器中选择 Control Center 配置目录后重试。"
        case .invalidPreferences:
            return "macOS 27 菜单栏配置格式与预期不同，BarNest 未修改系统设置。"
        case .writeFailed(let detail):
            return "macOS 27 菜单栏设置写入失败：\(detail)"
        }
    }
}

/**
 * @Author lt_xiaoyi
 * @Description 读写 macOS 27 Control Center 保存的逐 App 菜单栏开关。
 * @Version 1.0
 */
final class MenuBarBridge {
    static let shared = MenuBarBridge()

    private let defaults = UserDefaults.standard
    private static let listKey = "trackedApplications"
    private let domainPath = NSHomeDirectory()
        + "/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter"
    private let accessBookmarkKey = "notchtool.controlCenterPreferencesBookmark"

    private init() {
        startSavedAccess()
    }

    /**
     * 请求用户授予 Control Center 配置目录的应用数据访问权限。
     * macOS 27.3 起，完全磁盘访问不一定覆盖该目录，用户选择目录后系统会保存授权。
     *
     * - Returns: 用户选择并成功保存目录授权时返回 true。
     */
    @MainActor
    static func requestPreferencesAccess() -> Bool {
        let panel = NSOpenPanel()
        panel.title = "允许 BarNest 访问菜单栏配置"
        panel.message = "请选择 Control Center 的 Preferences 文件夹，然后点击“选择”。"
        panel.prompt = "选择"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        let preferencesURL = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter/Library/Preferences", isDirectory: true)
        panel.directoryURL = preferencesURL
        guard panel.runModal() == .OK, let url = panel.url,
              url.standardizedFileURL.path == preferencesURL.standardizedFileURL.path else { return false }
        guard let bookmark = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) else { return false }
        UserDefaults.standard.set(bookmark, forKey: "notchtool.controlCenterPreferencesBookmark")
        return url.startAccessingSecurityScopedResource()
    }

    /**
     * 恢复上次保存的安全作用域，避免每次启动都要求重新选择目录。
     */
    private func startSavedAccess() {
        guard let data = defaults.data(forKey: accessBookmarkKey) else { return }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale) else { return }
        _ = url.startAccessingSecurityScopedResource()
    }

    /**
     * 判断 bundle 是否属于 Apple 系统组件，系统组件不进入 BarNest 的逐 App 收纳列表。
     *
     * - Parameter bundleID: App 的 bundle identifier。
     * - Returns: Apple 系统 bundle 返回 true。
     */
    static func isSystemOwned(_ bundleID: String) -> Bool {
        bundleID.hasPrefix("com.apple.") || bundleID == "com.apple"
    }

    /**
     * 将 Helper bundle identifier 扩展为其最外层宿主 App 的 identifier。
     *
     * macOS 可能以 Helper 注册菜单栏图标，却用宿主 App 作为系统开关的归属；
     * 同时传入两者才能覆盖这种拆分结构，并分别保存原始开关状态。
     *
     * - Parameter bundleIDs: 用户选择收纳的 App 标识集合。
     * - Returns: 包含原始标识及已运行 Helper 宿主标识的集合。
     */
    static func bundleIDsIncludingHosts(for bundleIDs: Set<String>) -> Set<String> {
        var result = bundleIDs
        for bundleID in bundleIDs {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
                  let appURL = app.bundleURL,
                  let hostURL = AppIdentity.outermostApp(startingAt: appURL),
                  hostURL.standardizedFileURL != appURL.standardizedFileURL,
                  let hostID = Bundle(url: hostURL)?.bundleIdentifier,
                  !isSystemOwned(hostID) else { continue }
            result.insert(hostID)
        }
        return result
    }

    /**
     * 导出系统当前的逐 App 菜单栏开关。
     *
     * - Returns: 以 bundle identifier 为键、是否允许显示为值的字典。
     * - Throws: 配置文件不可读或格式无效时抛出 MenuBarBridgeError。
     */
    func allowedStates() throws -> [String: Bool] {
        let data = try runDefaults(["export", domainPath, "-"])
        return try Self.states(in: data)
    }

    /**
     * 更新指定 App 的菜单栏可见性设置。
     *
     * - Parameter changes: bundle identifier 到允许显示状态的映射。
     * - Throws: 系统配置不可读、结构不受支持或写入失败时抛出 MenuBarBridgeError。
     */
    func setAllowed(_ changes: [String: Bool]) throws {
        let safeChanges = changes.filter { !Self.isSystemOwned($0.key) }
        guard !safeChanges.isEmpty else { return }

        let current = try runDefaults(["export", domainPath, "-"])
        let states = try Self.states(in: current)
        let needed = safeChanges.filter { (states[$0.key] ?? true) != $0.value }
        guard !needed.isEmpty else { return }

        let updated = try Self.updatedDomain(current, changes: needed)
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("barnest-menubar-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: file) }

        do {
            try updated.write(to: file, options: .atomic)
            _ = try runDefaults(["import", domainPath, file.path])
        } catch let error as MenuBarBridgeError {
            throw error
        } catch {
            throw MenuBarBridgeError.writeFailed(error.localizedDescription)
        }
    }

    /**
     * 从系统导出的偏好数据中解析逐 App 开关。
     *
     * - Parameter data: defaults export 输出的 plist 数据。
     * - Returns: 已登记 App 的可见状态；缺少开关字段时按系统默认的显示处理。
     * - Throws: 两层 plist 结构不符合 macOS 27 格式时抛出 invalidPreferences。
     */
    private static func states(in data: Data) throws -> [String: Bool] {
        let rows = try trackedRows(in: data)
        var result: [String: Bool] = [:]
        for index in stride(from: 0, to: rows.count, by: 2) {
            guard let bundleID = bundleID(from: rows[index]),
                  let value = rows[index + 1] as? [String: Any] else { continue }
            result[bundleID] = value["isAllowed"] as? Bool ?? true
        }
        return result
    }

    /**
     * 修改 trackedApplications 中的目标 App，同时保留其他系统字段与记录。
     *
     * - Parameters:
     *   - data: defaults export 输出的 plist 数据。
     *   - changes: 需要更新的 bundle identifier 与允许状态。
     * - Returns: 更新后的完整偏好 plist。
     * - Throws: 偏好数据格式不受支持或序列化失败时抛出 MenuBarBridgeError。
     */
    private static func updatedDomain(_ data: Data, changes: [String: Bool]) throws -> Data {
        var outer = try outerDictionary(from: data)
        var rows = try trackedRows(in: data)
        var remaining = changes

        for index in stride(from: 0, to: rows.count, by: 2) {
            guard let bundleID = bundleID(from: rows[index]),
                  let allowed = remaining.removeValue(forKey: bundleID),
                  var value = rows[index + 1] as? [String: Any] else { continue }
            value["isAllowed"] = allowed
            rows[index + 1] = value
        }

        for (bundleID, allowed) in remaining.sorted(by: { $0.key < $1.key }) {
            let key: [String: Any] = ["bundle": ["_0": bundleID]]
            rows.append(key)
            rows.append([
                "isAllowed": allowed,
                "location": key,
                "menuItemLocations": [key],
            ] as [String: Any])
        }

        do {
            outer[Self.listKey] = try PropertyListSerialization.data(
                fromPropertyList: rows, format: .binary, options: 0
            )
            return try PropertyListSerialization.data(
                fromPropertyList: outer, format: .binary, options: 0
            )
        } catch {
            throw MenuBarBridgeError.invalidPreferences
        }
    }

    /**
     * 读取 Control Center 外层 plist 和其中的 trackedApplications 二进制 plist。
     *
     * - Parameter data: defaults export 输出的外层 plist。
     * - Returns: 交替存放键和值的菜单栏 App 记录数组。
     * - Throws: 文件不可读、记录缺失或数组结构异常时抛出对应配置错误。
     */
    private static func trackedRows(in data: Data) throws -> [Any] {
        let outer = try outerDictionary(from: data)
        guard let listData = outer[Self.listKey] as? Data,
              let rows = try? PropertyListSerialization.propertyList(from: listData, format: nil) as? [Any],
              rows.count.isMultiple(of: 2) else {
            throw MenuBarBridgeError.invalidPreferences
        }
        return rows
    }

    /**
     * 将 defaults export 的数据解码为外层 plist 字典。
     *
     * - Parameter data: 系统偏好 plist 数据。
     * - Returns: 外层 key-value 字典。
     * - Throws: 数据为空或不是 plist 字典时抛出 noAccess 或 invalidPreferences。
     */
    private static func outerDictionary(from data: Data) throws -> [String: Any] {
        guard let outer = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw MenuBarBridgeError.noAccess
        }
        guard outer["trackedApplications"] != nil else {
            throw MenuBarBridgeError.noAccess
        }
        return outer
    }

    /**
     * 读取系统记录键中的 bundle identifier。
     *
     * - Parameter key: trackedApplications 中的键值。
     * - Returns: 有效 bundle identifier；格式不匹配时返回 nil。
     */
    private static func bundleID(from key: Any) -> String? {
        ((key as? [String: Any])?["bundle"] as? [String: Any])?["_0"] as? String
    }

    /**
     * 通过 defaults 子进程读写偏好域，让 MenuBarAgent 收到系统偏好变更通知。
     *
     * - Parameter arguments: 传给 /usr/bin/defaults 的参数。
     * - Returns: 子进程标准输出。
     * - Throws: 子进程无法启动或返回非零状态时抛出 noAccess。
     */
    private func runDefaults(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw MenuBarBridgeError.noAccess
        }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw MenuBarBridgeError.noAccess }
        return data
    }
}

/**
 * @Author lt_xiaoyi
 * @Description 协调 BarNest 的逐 App 收纳状态，并在退出时恢复进入前的系统状态。
 * @Version 1.0
 */
@MainActor
final class MenuBarVisibilityCoordinator {
    static let shared = MenuBarVisibilityCoordinator()

    private let defaults = UserDefaults.standard
    private let originalStatesKey = "notchtool.macOS27.originalMenuBarStates"
    private var originalStates: [String: Bool]
    private var managedIDs: Set<String>
    private var temporarilyVisible = Set<String>()
    private(set) var restricted = false

    /**
     * 载入上次运行遗留的恢复快照，以便启动时继续恢复系统状态。
     */
    private init() {
        originalStates = defaults.dictionary(forKey: originalStatesKey) as? [String: Bool] ?? [:]
        managedIDs = Set(originalStates.keys)
    }

    /**
     * 判断是否存在尚待恢复的系统开关快照。
     *
     * - Returns: 有未恢复记录时返回 true。
     */
    var hasSavedState: Bool { !originalStates.isEmpty }

    /**
     * 设置当前需要隐藏的第三方 App 集合；退出收纳时逐项恢复原先的允许状态。
     *
     * - Parameters:
     *   - enabled: 是否启用 BarNest 收纳。
     *   - hiddenIDs: 用户在偏好设置中勾选收纳的 App bundle identifier。
     * - Throws: 系统配置读取或写入失败时抛出 MenuBarBridgeError。
     */
    func setRestricted(_ enabled: Bool, hiddenIDs: Set<String>) async throws {
        let desired = enabled
            ? Set(hiddenIDs.filter { !MenuBarBridge.isSystemOwned($0) })
            : []
        let states = try await Task.detached { try MenuBarBridge.shared.allowedStates() }.value

        var nextOriginal = originalStates
        for bundleID in desired where nextOriginal[bundleID] == nil {
            nextOriginal[bundleID] = states[bundleID] ?? true
        }

        var changes: [String: Bool] = [:]
        for bundleID in managedIDs.subtracting(desired) {
            changes[bundleID] = nextOriginal[bundleID] ?? true
        }
        for bundleID in desired {
            changes[bundleID] = temporarilyVisible.contains(bundleID)
                ? true
                : false
        }

        // 先落盘原始状态快照；即使系统写入后 BarNest 崩溃，下次启动仍能恢复图标。
        originalStates = nextOriginal
        defaults.set(nextOriginal, forKey: originalStatesKey)
        try await Task.detached { try MenuBarBridge.shared.setAllowed(changes) }.value

        managedIDs = desired
        originalStates = nextOriginal.filter { desired.contains($0.key) }
        temporarilyVisible.formIntersection(desired)
        restricted = !desired.isEmpty
        defaults.set(originalStates, forKey: originalStatesKey)
    }

    /**
     * 临时显示某个已收纳 App 的菜单栏图标，以便工作台继续打开它自己的原菜单。
     *
     * - Parameters:
     *   - bundleID: 要临时显示的 App。
     *   - visible: true 时临时显示，false 时立即恢复收纳。
     * - Throws: 系统配置写入失败时抛出 MenuBarBridgeError。
     */
    func setTemporarilyVisible(_ bundleID: String, visible: Bool) async throws {
        guard restricted, managedIDs.contains(bundleID) else { return }
        try await Task.detached {
            try MenuBarBridge.shared.setAllowed([bundleID: visible])
        }.value
        if visible {
            temporarilyVisible.insert(bundleID)
        } else {
            temporarilyVisible.remove(bundleID)
        }
    }

    /**
     * 退出时同步恢复被 BarNest 改动过的 App，并清除崩溃恢复快照。
     */
    func restoreSynchronously() {
        guard !originalStates.isEmpty else { return }
        do {
            try MenuBarBridge.shared.setAllowed(originalStates)
            originalStates = [:]
            managedIDs = []
            temporarilyVisible = []
            restricted = false
            defaults.removeObject(forKey: originalStatesKey)
        } catch {
            NSLog("BarNest 退出时恢复菜单栏设置失败：\(error.localizedDescription)")
        }
    }
}
