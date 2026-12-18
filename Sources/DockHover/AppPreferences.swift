import AppKit
import Combine
import ServiceManagement

@MainActor
final class AppPreferences: ObservableObject {
    private let defaults: UserDefaults
    @Published var hoverDelay: Double { didSet { defaults.set(hoverDelay, forKey: "hoverDelay") } }
    @Published var cardWidth: Double { didSet { defaults.set(cardWidth, forKey: "cardWidth") } }
    @Published var excludedApplications: String { didSet { defaults.set(excludedApplications, forKey: "excludedApplications") } }
    @Published var cacheForegroundPreviews: Bool { didSet { defaults.set(cacheForegroundPreviews, forKey: "cacheForegroundPreviews") } }
    @Published var isPaused = false
    @Published private(set) var launchAtLogin = false
    @Published private(set) var loginMessage: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let delay = defaults.object(forKey: "hoverDelay") as? Double ?? 0.4
        hoverDelay = delay.isFinite ? min(max(delay, 0.15), 1.2) : 0.4
        let width = defaults.object(forKey: "cardWidth") as? Double ?? 240
        cardWidth = width.isFinite ? min(max(width, 180), 320) : 240
        excludedApplications = defaults.string(forKey: "excludedApplications") ?? ""
        cacheForegroundPreviews = defaults.object(forKey: "cacheForegroundPreviews") as? Bool ?? true
        refreshLoginStatus()
    }

    func isExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return Set(excludedApplications.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }).contains(bundleID)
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

    init() { refresh() }

    func startObserving() {
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        let trusted = AXIsProcessTrusted()
        let capture = CGPreflightScreenCaptureAccess()
        if accessibility != trusted { accessibility = trusted }
        if screenCapture != capture { screenCapture = capture }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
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
