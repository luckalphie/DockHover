import AppKit
import Combine
import ServiceManagement

/// Cmd+Tab 切换器的展示方式：默认紧凑文字列表，可切换为缩略图预览。
enum SwitcherDisplayMode: String {
    case list
    case preview
}

/// 应用外观：跟随系统、固定浅色、固定深色。
enum AppAppearance: String {
    case system
    case light
    case dark
}

@MainActor
final class AppPreferences: ObservableObject {
    private let defaults: UserDefaults
    @Published var hoverDelay: Double { didSet { defaults.set(hoverDelay, forKey: "hoverDelay") } }
    @Published var cardWidth: Double { didSet { defaults.set(cardWidth, forKey: "cardWidth") } }
    @Published var cacheForegroundPreviews: Bool { didSet { defaults.set(cacheForegroundPreviews, forKey: "cacheForegroundPreviews") } }
    @Published var previewEnabled: Bool { didSet { defaults.set(previewEnabled, forKey: "previewEnabled") } }
    @Published var switcherEnabled: Bool { didSet { defaults.set(switcherEnabled, forKey: "switcherEnabled") } }
    @Published var desktopIndicatorEnabled: Bool { didSet { defaults.set(desktopIndicatorEnabled, forKey: "desktopIndicatorEnabled") } }
    @Published var desktopIndicatorMenuBar: Bool { didSet { defaults.set(desktopIndicatorMenuBar, forKey: "desktopIndicatorMenuBar") } }
    @Published var desktopIndicatorCornerBadge: Bool { didSet { defaults.set(desktopIndicatorCornerBadge, forKey: "desktopIndicatorCornerBadge") } }
    @Published var clipboardHistoryEnabled: Bool { didSet { defaults.set(clipboardHistoryEnabled, forKey: "clipboardHistoryEnabled") } }
    @Published var clipboardQuickPasteEnabled: Bool { didSet { defaults.set(clipboardQuickPasteEnabled, forKey: "clipboardQuickPasteEnabled") } }
    @Published var launcherEnabled: Bool { didSet { defaults.set(launcherEnabled, forKey: "launcherEnabled") } }
    @Published var metricsEnabled: Bool { didSet { defaults.set(metricsEnabled, forKey: "metricsEnabled") } }
    @Published var metricsShowCPU: Bool { didSet { defaults.set(metricsShowCPU, forKey: "metricsShowCPU") } }
    @Published var metricsShowMemory: Bool { didSet { defaults.set(metricsShowMemory, forKey: "metricsShowMemory") } }
    @Published var metricsShowSensor: Bool { didSet { defaults.set(metricsShowSensor, forKey: "metricsShowSensor") } }
    @Published var metricsShowFan: Bool { didSet { defaults.set(metricsShowFan, forKey: "metricsShowFan") } }
    @Published var metricsShowNetwork: Bool { didSet { defaults.set(metricsShowNetwork, forKey: "metricsShowNetwork") } }
    @Published var metricsMemoryDisplay: MetricsMemoryDisplay {
        didSet { defaults.set(metricsMemoryDisplay.rawValue, forKey: "metricsMemoryDisplay") }
    }
    @Published var switcherDisplayMode: SwitcherDisplayMode {
        didSet { defaults.set(switcherDisplayMode.rawValue, forKey: "switcherDisplayMode") }
    }
    @Published var switcherShowsThumbnails: Bool { didSet { defaults.set(switcherShowsThumbnails, forKey: "switcherShowsThumbnails") } }
    @Published var switcherShowsOtherDisplays: Bool { didSet { defaults.set(switcherShowsOtherDisplays, forKey: "switcherShowsOtherDisplays") } }
    @Published var switcherShowsOtherDesktops: Bool { didSet { defaults.set(switcherShowsOtherDesktops, forKey: "switcherShowsOtherDesktops") } }
    @Published var switcherExcludedApplications: String { didSet { defaults.set(switcherExcludedApplications, forKey: "switcherExcludedApplications") } }
    @Published var appearance: AppAppearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: "appearance")
            Self.applyAppearance(appearance)
        }
    }
    @Published private(set) var launchAtLogin = false
    @Published private(set) var loginMessage: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let delay = defaults.object(forKey: "hoverDelay") as? Double ?? 0.4
        hoverDelay = delay.isFinite ? min(max(delay, 0.15), 1.2) : 0.4
        let width = defaults.object(forKey: "cardWidth") as? Double ?? 240
        cardWidth = width.isFinite ? min(max(width, 180), 320) : 240
        cacheForegroundPreviews = defaults.object(forKey: "cacheForegroundPreviews") as? Bool ?? true
        previewEnabled = defaults.object(forKey: "previewEnabled") as? Bool ?? true
        switcherEnabled = defaults.object(forKey: "switcherEnabled") as? Bool ?? false
        desktopIndicatorEnabled = defaults.object(forKey: "desktopIndicatorEnabled") as? Bool ?? false
        desktopIndicatorMenuBar = defaults.object(forKey: "desktopIndicatorMenuBar") as? Bool ?? true
        desktopIndicatorCornerBadge = defaults.object(forKey: "desktopIndicatorCornerBadge") as? Bool ?? false
        clipboardHistoryEnabled = defaults.object(forKey: "clipboardHistoryEnabled") as? Bool ?? false
        clipboardQuickPasteEnabled = defaults.object(forKey: "clipboardQuickPasteEnabled") as? Bool ?? true
        launcherEnabled = defaults.object(forKey: "launcherEnabled") as? Bool ?? false
        metricsEnabled = defaults.object(forKey: "metricsEnabled") as? Bool ?? false
        metricsShowCPU = defaults.object(forKey: "metricsShowCPU") as? Bool ?? true
        metricsShowMemory = defaults.object(forKey: "metricsShowMemory") as? Bool ?? true
        metricsShowSensor = defaults.object(forKey: "metricsShowSensor") as? Bool ?? true
        metricsShowFan = defaults.object(forKey: "metricsShowFan") as? Bool ?? true
        metricsShowNetwork = defaults.object(forKey: "metricsShowNetwork") as? Bool ?? true
        metricsMemoryDisplay = MetricsMemoryDisplay(rawValue: defaults.string(forKey: "metricsMemoryDisplay") ?? "") ?? .percent
        switcherDisplayMode = SwitcherDisplayMode(rawValue: defaults.string(forKey: "switcherDisplayMode") ?? "") ?? .preview
        switcherShowsThumbnails = defaults.object(forKey: "switcherShowsThumbnails") as? Bool ?? true
        switcherShowsOtherDisplays = defaults.object(forKey: "switcherShowsOtherDisplays") as? Bool ?? false
        switcherShowsOtherDesktops = defaults.object(forKey: "switcherShowsOtherDesktops") as? Bool ?? false
        switcherExcludedApplications = defaults.string(forKey: "switcherExcludedApplications") ?? WindowFilter.defaultSwitcherExcludedApplications
        appearance = AppAppearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        refreshLoginStatus()
    }

    static func applyAppearance(_ mode: AppAppearance) {
        // 测试环境下 NSApp 可能未启动，用 shared 保证安全。
        let app = NSApplication.shared
        switch mode {
        case .system: app.appearance = nil
        case .light: app.appearance = NSAppearance(named: .aqua)
        case .dark: app.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func applyAppearance() { Self.applyAppearance(appearance) }

    func isSwitcherExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return WindowFilter.excludedBundleIDs(from: switcherExcludedApplications).contains(bundleID)
    }

    func refreshLoginStatus() {
        launchAtLogin = SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            refreshLoginStatus()
            loginMessage = SMAppService.mainApp.status == .requiresApproval ? DockHoverLanguage.text("Allow DockHover in System Settings > Login Items.") : nil
        } catch {
            refreshLoginStatus()
            loginMessage = DockHoverLanguage.text("Unable to update login items. Check System Settings > General > Login Items.")
        }
    }
}

@MainActor
final class PermissionStore: ObservableObject {
    @Published private(set) var accessibility = false
    @Published private(set) var screenCapture = false
    private var timer: Timer?
    private var observing = false

    init() { refresh() }

    func startObserving() {
        observing = true
        refresh()
    }

    func stopObserving() {
        observing = false
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        let trusted = AXIsProcessTrusted()
        let capture = CGPreflightScreenCaptureAccess()
        if accessibility != trusted { accessibility = trusted }
        if screenCapture != capture { screenCapture = capture }
        // 两项权限都已授予后不会再自行变化；停掉常驻轮询，等菜单/设置页主动刷新时再按需恢复。
        guard observing else { return }
        if accessibility && screenCapture {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
    }

    func requestAccessibility() {
        // SDK 将此常量导入为可变 C 全局变量。使用相同的 AX 选项键，避免跨隔离域读取。
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openPrivacyPane("Privacy_Accessibility")
    }

    func requestScreenCapture() {
        if !CGRequestScreenCaptureAccess() { openPrivacyPane("Privacy_ScreenCapture") }
        refresh()
    }

    private func openPrivacyPane(_ anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }
}
