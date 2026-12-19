import AppKit
import SwiftUI

@main
@MainActor
enum DockHoverApp {
    static func main() {
        if CommandLine.arguments.contains("--diagnose") {
            print("DockHover \(AppVersion.display)")
            print("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
            print("Accessibility: \(AXIsProcessTrusted() ? "granted" : "not granted")")
            print("Screen capture: \(CGPreflightScreenCaptureAccess() ? "granted" : "not granted")")
            print("Dock processes: \(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").count)")
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if CommandLine.arguments.count == 3 {
            do {
                let url = URL(fileURLWithPath: CommandLine.arguments[2])
                switch CommandLine.arguments[1] {
                case "--export-icon": try AppIcon.exportIconset(to: url); return
                case "--export-preview": try DemoPreview.export(to: url); return
                default: break
                }
            } catch {
                fputs("DockHover export failed: \(error)\n", stderr)
                exit(1)
            }
        }
        // 保持同一份常驻实例，避免多个预览面板和重复权限请求。
        if let identifier = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init())
            return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let preferences = AppPreferences()
    private let permissions = PermissionStore()
    private var controller: DockHoverController!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var demoWindow: NSWindow?
    private var pauseItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = AppIcon.image(size: 512)
        configureMenu()
        controller = DockHoverController(preferences: preferences, permissions: permissions)
        controller.openSettings = { [weak self] in self?.showSettings() }
        permissions.startObserving()
        controller.start()
        if !permissions.accessibility || !UserDefaults.standard.bool(forKey: "hasOpenedSettings") { showSettings() }
    }

    private func configureMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "DockHover")
            button.image?.isTemplate = true
            button.toolTip = DockHoverLanguage.text("DockHover · hover to preview, click to switch")
        }
        let menu = NSMenu()
        menu.delegate = self
        let title = NSMenuItem(title: "DockHover", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())
        pauseItem = NSMenuItem(title: DockHoverLanguage.text("Pause hover preview"), action: #selector(togglePaused), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)
        let settings = NSMenuItem(title: DockHoverLanguage.text("Settings…"), action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let demo = NSMenuItem(title: DockHoverLanguage.text("Sample preview…"), action: #selector(showDemo), keyEquivalent: "")
        demo.target = self
        menu.addItem(demo)
        let updates = NSMenuItem(title: DockHoverLanguage.text("Check for Updates…"), action: #selector(UpdateChecker.checkForUpdates(_:)), keyEquivalent: "")
        updates.target = UpdateChecker.shared
        menu.addItem(updates)
        menu.addItem(LanguageMenu.shared.makeItem())
        menu.addItem(.separator())
        let quit = NSMenuItem(title: DockHoverLanguage.text("Quit DockHover"), action: #selector(quitApplication), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        pauseItem.title = preferences.isPaused ? DockHoverLanguage.text("Resume hover preview") : DockHoverLanguage.text("Pause hover preview")
        permissions.refresh()
    }

    @objc private func togglePaused() {
        preferences.isPaused.toggle()
        controller.dismiss(suppress: true)
    }

    @objc func showSettings() {
        controller?.dismiss(suppress: true)
        permissions.refresh()
        preferences.refreshLoginStatus()
        if settingsWindow == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 580), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = DockHoverLanguage.text("DockHover Settings")
            window.identifier = NSUserInterfaceItemIdentifier("DockHoverSettings")
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(preferences: preferences, permissions: permissions, showDemo: { [weak self] in self?.showDemo() }))
            window.center()
            settingsWindow = window
        }
        UserDefaults.standard.set(true, forKey: "hasOpenedSettings")
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func showDemo() {
        if demoWindow == nil {
            let model = DemoPreview.model()
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: model.panelSize), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = DockHoverLanguage.text("DockHover Sample · no screen capture")
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PreviewView(model: model))
            window.center()
            demoWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        demoWindow?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) { controller?.stop() }
    @objc private func quitApplication() { NSApp.terminate(nil) }
}
