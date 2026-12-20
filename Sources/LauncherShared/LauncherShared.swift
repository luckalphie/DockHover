import Foundation

/// DockHover 主程序与独立启动器辅助 App 之间的共享契约：
/// 偏好 suite、布局/状态文件路径、进程间通知名称与辅助 App 位置。
public enum LauncherShared {
    /// 两个进程共享的 UserDefaults suite（非沙盒应用可直接按 suite 名读写同一 plist）。
    public static let sharedDefaultsSuite = "com.luckalphie.dockhover.launcher"
    public static let mainBundleIdentifier = "com.luckalphie.dockhover"
    public static let helperBundleIdentifier = "com.luckalphie.dockhover.launcher"
    public static let helperAppName = "DockHover Launcher"
    /// 辅助 App 相对 DockHover.app 的路径。
    public static let helperRelativePath = "Contents/Library/Launcher/DockHover Launcher.app"

    public static let enabledKey = "enabled"
    public static let shortcutKey = "shortcut"
    public static let gridDisplayModeKey = "gridDisplayMode"
    public static let languageKey = "interfaceLanguage"

    /// DockHover 修改启动器配置后发送，辅助 App 收到后重新读取共享偏好。
    public static let configChangedNotification = "com.luckalphie.dockhover.launcher.configChanged"
    /// DockHover 向辅助 App 发送控制命令（刷新应用、恢复默认排列、恢复隐藏应用、显示启动器）。
    public static let commandNotification = "com.luckalphie.dockhover.launcher.command"
    /// 辅助 App 更新状态文件后发送，DockHover 设置页据此刷新。
    public static let statusChangedNotification = "com.luckalphie.dockhover.launcher.statusChanged"
    /// 辅助 App 点击设置入口后发送，DockHover 打开设置窗口的「启动器」分页。
    public static let openSettingsNotification = "com.luckalphie.dockhover.launcher.openSettings"

    public static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("DockHover", isDirectory: true)
    }

    public static var layoutURL: URL {
        supportDirectory.appendingPathComponent("launcher-layout.json")
    }

    /// 旧 LaunchTablet 的布局文件；首次使用时作为迁移来源。
    public static var legacyLayoutURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LaunchTablet", isDirectory: true).appendingPathComponent("layout.json")
    }

    public static var statusURL: URL {
        supportDirectory.appendingPathComponent("launcher-status.json")
    }

    /// 系统统一日志 subsystem，便于用 log show / Console 过滤主程序与启动器生命周期。
    public static let logSubsystem = "com.luckalphie.dockhover.launcher"
    /// 打开启动器请求的临时文件；用于覆盖辅助 App 启动尚未注册通知监听时的竞态。
    public static var showRequestURL: URL {
        supportDirectory.appendingPathComponent("launcher-show-request")
    }
    private static let showRequestMaxAge: TimeInterval = 15

    /// 写入一次打开请求（时间戳），在 post 通知前调用；辅助 App 启动完成后或收到通知时消费。
    public static func requestShow(at url: URL = showRequestURL, now: Date = Date()) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try String(now.timeIntervalSince1970).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            // 写请求失败时仍可依赖 DistributedNotification；不阻断唤起流程。
        }
    }

    /// 消费打开请求；超过有效期（例如上次启动失败遗留）视为无效并清理。
    public static func consumeShowRequest(at url: URL = showRequestURL, now: Date = Date()) -> Bool {
        defer { try? FileManager.default.removeItem(at: url) }
        guard let contents = try? String(contentsOf: url, encoding: .utf8),
              let timestamp = TimeInterval(contents.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        let age = now.timeIntervalSince1970 - timestamp
        return age >= -1 && age <= showRequestMaxAge
    }

    public static func sharedDefaults() -> UserDefaults {
        UserDefaults(suiteName: sharedDefaultsSuite) ?? .standard
    }

    /// 查找随 DockHover.app 打包的启动器辅助 App。
    public static func helperAppURL(mainBundle: Bundle = .main) -> URL? {
        let candidate = mainBundle.bundleURL.appendingPathComponent(helperRelativePath)
        if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        return nil
    }

    /// 从辅助 App 位置反推宿主 DockHover.app（…/DockHover.app/Contents/Library/Launcher/DockHover Launcher.app）。
    public static func mainAppURL(helperBundle: Bundle = .main) -> URL? {
        var url = helperBundle.bundleURL
        for _ in 0..<4 { url = url.deletingLastPathComponent() }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

/// 主程序设置页与启动器辅助 App 共用的配置枚举，避免两侧各自维护一份字符串列表。
public enum LauncherDisplayMode: String, CaseIterable, Identifiable, Sendable {
    case fullScreen
    case macBook14
    case macBook16
    case display24
    case display27

    public var id: String { rawValue }
    public static let fallback: LauncherDisplayMode = .macBook14
}

public enum LauncherShortcutPreset: String, CaseIterable, Identifiable, Sendable {
    case controlOptionSpace
    case commandShiftSpace
    case optionSpace
    case disabled

    public var id: String { rawValue }
    public static let fallback: LauncherShortcutPreset = .controlOptionSpace
}

public enum LauncherLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    public var id: String { rawValue }

    /// DockHover 主程序使用 `zh-CN`，启动器侧使用 `zh-Hans`。
    public static func mapped(fromDockHoverPreference preference: String) -> LauncherLanguage {
        switch preference {
        case "zh-CN": return .simplifiedChinese
        case "en": return .english
        default: return .system
        }
    }
}

public struct LauncherHiddenApp: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// 辅助 App 写入、DockHover 设置页读取的运行状态摘要。
public struct LauncherStatus: Codable, Equatable, Sendable {
    public var hiddenApplications: [LauncherHiddenApp]
    public var isManuallyArranged: Bool
    public var isLoading: Bool
    public var catalogWarning: String?

    public init(hiddenApplications: [LauncherHiddenApp] = [], isManuallyArranged: Bool = false,
                isLoading: Bool = false, catalogWarning: String? = nil) {
        self.hiddenApplications = hiddenApplications
        self.isManuallyArranged = isManuallyArranged
        self.isLoading = isLoading
        self.catalogWarning = catalogWarning
    }

    public static func load() -> LauncherStatus? {
        guard let data = try? Data(contentsOf: LauncherShared.statusURL) else { return nil }
        return try? JSONDecoder().decode(LauncherStatus.self, from: data)
    }

    public func save() {
        do {
            try FileManager.default.createDirectory(at: LauncherShared.supportDirectory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(self)
            try data.write(to: LauncherShared.statusURL, options: .atomic)
        } catch {
            // 状态摘要写入失败不影响启动器运行。
        }
    }
}
