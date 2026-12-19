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
            let semaphore = DispatchSemaphore(value: 0)
            var switcherCount = -1
            Task.detached {
                let snapshot = await SwitcherWindowEnumerator.enumerate(
                    excludedPIDs: [ProcessInfo.processInfo.processIdentifier],
                    excludedBundleIDs: []
                )
                switcherCount = snapshot.items.count
                semaphore.signal()
            }
            _ = semaphore.wait(timeout: .now() + 5)
            print("Switcher windows (AX): \(switcherCount)")
            let capture = WindowCapture()
            let descriptors = capture.allSpaceWindowDescriptors(targetDisplayID: nil)
            let otherDesktops = descriptors.filter { $0.locationLabel != nil }
            print("Space windows (presented): \(descriptors.count)")
            print("Space windows (other desktops/displays): \(otherDesktops.count)")
            for descriptor in otherDesktops.prefix(8) {
                print("  [\(descriptor.locationLabel ?? "?")] pid=\(descriptor.ownerPID ?? 0) \(descriptor.title)")
            }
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
    private var switcher: SwitcherController!
    private var desktopIndicator: DesktopIndicatorController!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var demoWindow: NSWindow?
    private var languageObserver: NSObjectProtocol?
    private var pauseItem: NSMenuItem!
    private var switcherItem: NSMenuItem!
    private var indicatorItem: NSMenuItem!
    private var settingsItem: NSMenuItem!
    private var aboutItem: NSMenuItem!
    private var updatesItem: NSMenuItem!
    private var quitItem: NSMenuItem!
    private var mainAboutItem: NSMenuItem!
    private var mainSettingsItem: NSMenuItem!
    private var mainQuitItem: NSMenuItem!
    private var mainCloseItem: NSMenuItem!
    private let settingsSelection = SettingsSelection()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = AppIcon.image(size: 512)
        preferences.applyAppearance()
        languageObserver = NotificationCenter.default.addObserver(
            forName: .dockHoverLanguageChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshLocalizedChrome() }
        }
        configureMainMenu()
        configureMenu()
        controller = DockHoverController(preferences: preferences, permissions: permissions)
        controller.openSettings = { [weak self] in self?.showSettings() }
        switcher = SwitcherController(preferences: preferences, permissions: permissions,
                                      catalog: controller.catalog, capture: controller.capture,
                                      thumbnailStore: controller.foregroundCache.thumbnailStore)
        controller.isSwitcherActive = { [weak self] in self?.switcher?.isActive ?? false }
        switcher.onWillBeginSession = { [weak self] in self?.controller?.dismiss(suppress: true) }
        permissions.startObserving()
        controller.start()
        switcher.start()
        desktopIndicator = DesktopIndicatorController(preferences: preferences, catalog: controller.catalog)
        desktopIndicator.start()
        if !permissions.accessibility || !UserDefaults.standard.bool(forKey: "hasOpenedSettings") { showSettings() }
    }

    /// 菜单栏应用没有可见主菜单，但 ⌘Q/⌘W/⌘, 这类键等价必须由 NSApp.mainMenu 分发。
    /// 这里建一套不显示的主菜单，让状态栏菜单里标注的快捷键真正可用。
    private func configureMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appSubmenu = NSMenu()
        mainAboutItem = NSMenuItem(title: DockHoverLanguage.text("About DockHover"), action: #selector(showAbout), keyEquivalent: "")
        mainAboutItem.target = self
        appSubmenu.addItem(mainAboutItem)
        mainSettingsItem = NSMenuItem(title: DockHoverLanguage.text("Settings…"), action: #selector(showSettings), keyEquivalent: ",")
        mainSettingsItem.target = self
        appSubmenu.addItem(mainSettingsItem)
        appSubmenu.addItem(.separator())
        mainQuitItem = NSMenuItem(title: DockHoverLanguage.text("Quit DockHover"), action: #selector(quitApplication), keyEquivalent: "q")
        mainQuitItem.target = self
        appSubmenu.addItem(mainQuitItem)
        appItem.submenu = appSubmenu
        mainMenu.addItem(appItem)

        let fileItem = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        let fileSubmenu = NSMenu()
        mainCloseItem = NSMenuItem(title: DockHoverLanguage.text("Close Window"), action: #selector(closeKeyWindow), keyEquivalent: "w")
        mainCloseItem.target = self
        fileSubmenu.addItem(mainCloseItem)
        fileItem.submenu = fileSubmenu
        mainMenu.addItem(fileItem)

        NSApp.mainMenu = mainMenu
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
        pauseItem = NSMenuItem(title: DockHoverLanguage.text("Enable Dock hover preview"), action: #selector(togglePaused), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)
        switcherItem = NSMenuItem(title: DockHoverLanguage.text("Enable Cmd+Tab window switcher"), action: #selector(toggleSwitcher), keyEquivalent: "")
        switcherItem.target = self
        menu.addItem(switcherItem)
        indicatorItem = NSMenuItem(title: DockHoverLanguage.text("Enable desktop indicator"), action: #selector(toggleDesktopIndicator), keyEquivalent: "")
        indicatorItem.target = self
        menu.addItem(indicatorItem)
        settingsItem = NSMenuItem(title: DockHoverLanguage.text("Settings…"), action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        updatesItem = NSMenuItem(title: DockHoverLanguage.text("Check for Updates…"), action: #selector(UpdateChecker.checkForUpdates(_:)), keyEquivalent: "")
        updatesItem.target = UpdateChecker.shared
        menu.addItem(updatesItem)
        aboutItem = NSMenuItem(title: DockHoverLanguage.text("About DockHover"), action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)
        menu.addItem(.separator())
        quitItem = NSMenuItem(title: DockHoverLanguage.text("Quit DockHover"), action: #selector(quitApplication), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        statusItem.menu = menu
    }

    /// 语言切换后立即刷新菜单栏与已打开窗口的文案，无需重启。
    private func refreshLocalizedChrome() {
        pauseItem.title = DockHoverLanguage.text("Enable Dock hover preview")
        switcherItem.title = DockHoverLanguage.text("Enable Cmd+Tab window switcher")
        indicatorItem.title = DockHoverLanguage.text("Enable desktop indicator")
        settingsItem.title = DockHoverLanguage.text("Settings…")
        aboutItem.title = DockHoverLanguage.text("About DockHover")
        updatesItem.title = DockHoverLanguage.text("Check for Updates…")
        quitItem.title = DockHoverLanguage.text("Quit DockHover")
        mainAboutItem.title = DockHoverLanguage.text("About DockHover")
        mainSettingsItem.title = DockHoverLanguage.text("Settings…")
        mainQuitItem.title = DockHoverLanguage.text("Quit DockHover")
        mainCloseItem.title = DockHoverLanguage.text("Close Window")
        statusItem.button?.toolTip = DockHoverLanguage.text("DockHover · hover to preview, click to switch")
        desktopIndicator?.refreshLocalization()
        settingsWindow?.title = DockHoverLanguage.text("DockHover Settings")
        demoWindow?.title = DockHoverLanguage.text("DockHover Sample · no screen capture")
    }

    func menuWillOpen(_ menu: NSMenu) {
        pauseItem.title = DockHoverLanguage.text("Enable Dock hover preview")
        pauseItem.state = preferences.previewEnabled ? .on : .off
        switcherItem.state = preferences.switcherEnabled ? .on : .off
        indicatorItem.state = preferences.desktopIndicatorEnabled ? .on : .off
        permissions.refresh()
    }

    @objc private func togglePaused() {
        preferences.previewEnabled.toggle()
        controller.dismiss(suppress: true)
    }

    @objc private func toggleSwitcher() {
        preferences.switcherEnabled.toggle()
        if preferences.switcherEnabled && !permissions.accessibility {
            permissions.requestAccessibility()
        }
    }

    @objc private func toggleDesktopIndicator() {
        preferences.desktopIndicatorEnabled.toggle()
    }

    @objc func showSettings() {
        controller?.dismiss(suppress: true)
        permissions.refresh()
        preferences.refreshLoginStatus()
        if settingsWindow == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 780, height: 560), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = DockHoverLanguage.text("DockHover Settings")
            window.identifier = NSUserInterfaceItemIdentifier("DockHoverSettings")
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(preferences: preferences, permissions: permissions, selection: settingsSelection, showDemo: { [weak self] in self?.showDemo() }))
            window.center()
            settingsWindow = window
        }
        UserDefaults.standard.set(true, forKey: "hasOpenedSettings")
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func showAbout() {
        settingsSelection.showAbout()
        showSettings()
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

    @objc private func closeKeyWindow() {
        NSApp.keyWindow?.performClose(nil)
    }

    // 菜单栏应用关掉设置窗口不应退出（退出走 ⌘Q 或状态栏菜单）。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        desktopIndicator?.stop()
        switcher?.stop()
        controller?.stop()
    }
    @objc private func quitApplication() { NSApp.terminate(nil) }
}
