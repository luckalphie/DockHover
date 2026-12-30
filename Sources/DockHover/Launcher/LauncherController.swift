import AppKit
import Combine
import LauncherShared
import os

struct LauncherCommandQueue {
    struct Command: Equatable {
        let name: String
        let identifier: String?
    }

    private var pending: [Command] = []

    mutating func enqueue(_ name: String, identifier: String? = nil) {
        if name == "refresh", pending.last?.name == name { return }
        pending.append(Command(name: name, identifier: identifier))
    }

    mutating func drain() -> [Command] {
        defer { pending.removeAll() }
        return pending
    }
}

/// DockHover 与独立启动器辅助 App 之间的桥接：启停、共享配置、命令与状态。
@MainActor
final class LauncherController: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var status: LauncherStatus?
    @Published private(set) var lastError: String?
    @Published var gridDisplayMode: LauncherDisplayMode {
        didSet {
            guard oldValue != gridDisplayMode else { return }
            defaults.set(gridDisplayMode.rawValue, forKey: LauncherShared.gridDisplayModeKey)
            notifyConfigChanged()
        }
    }
    @Published var shortcut: LauncherShortcutPreset {
        didSet {
            guard oldValue != shortcut else { return }
            defaults.set(shortcut.rawValue, forKey: LauncherShared.shortcutKey)
            notifyConfigChanged()
        }
    }

    private static let missingComponentMessage = "Launcher component is missing. Reinstall DockHover."
    private static let logger = Logger(subsystem: LauncherShared.logSubsystem, category: "bridge")

    private let defaults: UserDefaults
    private var statusObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    /// 辅助 App 尚未运行时的待投递命令；启动完成后立即补发。
    private var pending = LauncherCommandQueue()
    private var launchID: UUID?

    init(defaults: UserDefaults = LauncherShared.sharedDefaults()) {
        self.defaults = defaults
        gridDisplayMode = LauncherDisplayMode(rawValue: defaults.string(forKey: LauncherShared.gridDisplayModeKey) ?? "")
            ?? .fallback
        shortcut = LauncherShortcutPreset(rawValue: defaults.string(forKey: LauncherShared.shortcutKey) ?? "")
            ?? .fallback
        status = LauncherStatus.load()
        isRunning = !Self.runningHelperApplications().isEmpty
        statusObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init(LauncherShared.statusChangedNotification), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.status = LauncherStatus.load() }
        }
        terminateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            Task { @MainActor in
                guard let self, bundleID == LauncherShared.helperBundleIdentifier else { return }
                self.isRunning = false
            }
        }
    }

    func stop() {
        cancelLaunch()
        if let statusObserver { DistributedNotificationCenter.default().removeObserver(statusObserver) }
        if let terminateObserver { NSWorkspace.shared.notificationCenter.removeObserver(terminateObserver) }
        statusObserver = nil
        terminateObserver = nil
    }

    var helperAppURL: URL? { LauncherShared.helperAppURL() }

    private static func runningHelperApplications() -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: LauncherShared.helperBundleIdentifier)
    }

    // MARK: - Lifecycle

    /// 由功能开关调用：开启时写入共享启用标记并在后台拉起辅助 App；关闭时先写标记再终止。
    func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: LauncherShared.enabledKey)
        defaults.synchronize()
        if enabled {
            launchBackground()
        } else {
            terminate()
        }
    }

    /// 后台启动辅助 App：Dock 图标会出现，但不主动弹出启动器窗口。
    func launchBackground() {
        if !Self.runningHelperApplications().isEmpty {
            isRunning = true
            return
        }
        launchHelper(arguments: ["--background"], activates: false)
    }

    /// 打开启动器：先写入共享打开请求兜底启动竞态，已运行时发送显示命令，未运行时前台拉起。
    func openLauncher() {
        LauncherShared.requestShow()
        let running = !Self.runningHelperApplications().isEmpty
        Self.logger.info("openLauncher requested, helperRunning=\(running, privacy: .public)")
        if running {
            isRunning = true
            postCommandAssumingRunning("show")
            return
        }
        launchHelper(arguments: [], activates: true)
    }

    private func cancelLaunch() {
        launchID = nil
        pending = LauncherCommandQueue()
    }

    func terminate() {
        cancelLaunch()
        for app in Self.runningHelperApplications() {
            app.terminate()
        }
        isRunning = false
    }

    private func launchHelper(arguments: [String], activates: Bool) {
        guard launchID == nil else { return }
        guard let url = helperAppURL else {
            cancelLaunch()
            lastError = DockHoverLanguage.text(Self.missingComponentMessage)
            return
        }
        lastError = nil
        let request = UUID()
        launchID = request
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.activates = activates
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] app, error in
            Task { @MainActor in
                guard let self, self.launchID == request else { return }
                self.launchID = nil
                guard error == nil, let app, !app.isTerminated else {
                    self.lastError = error?.localizedDescription ?? DockHoverLanguage.text(Self.missingComponentMessage)
                    self.isRunning = false
                    self.pending = LauncherCommandQueue()
                    return
                }
                self.isRunning = true
                for command in self.pending.drain() {
                    self.postCommandAssumingRunning(command.name, identifier: command.identifier)
                }
            }
        }
    }

    // MARK: - Config & language

    /// 同步 DockHover 的界面语言到共享偏好，辅助 App 会即时切换。
    func syncLanguage(_ preference: String) {
        let mapped = LauncherLanguage.mapped(fromDockHoverPreference: preference).rawValue
        guard defaults.string(forKey: LauncherShared.languageKey) != mapped else { return }
        defaults.set(mapped, forKey: LauncherShared.languageKey)
        notifyConfigChanged()
    }

    private func notifyConfigChanged() {
        defaults.synchronize()
        DistributedNotificationCenter.default().post(name: .init(LauncherShared.configChangedNotification), object: nil)
    }

    // MARK: - Commands & status

    func refreshStatus() {
        status = LauncherStatus.load()
        isRunning = !Self.runningHelperApplications().isEmpty
    }

    func refreshApplications() { postCommand("refresh") }

    func resetLayout() { postCommand("resetLayout") }

    func restoreHiddenApplication(id: String) {
        postCommand("restoreHidden", identifier: id)
    }

    private func postCommand(_ command: String, identifier: String? = nil) {
        if launchID != nil || Self.runningHelperApplications().isEmpty {
            pending.enqueue(command, identifier: identifier)
            if launchID == nil { launchHelper(arguments: ["--background"], activates: false) }
            return
        }
        postCommandAssumingRunning(command, identifier: identifier)
    }

    private func postCommandAssumingRunning(_ command: String, identifier: String? = nil) {
        var info: [String: String] = ["command": command]
        if let identifier { info["id"] = identifier }
        Self.logger.info("post command=\(command, privacy: .public)")
        DistributedNotificationCenter.default().post(
            name: .init(LauncherShared.commandNotification), object: nil, userInfo: info
        )
    }
}
