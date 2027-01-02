import AppKit
import Combine
import LauncherShared
import SwiftUI

@main
@MainActor
enum DockHoverApp {
    static func main() {
        if CommandLine.arguments.contains("--diagnose") {
            Diagnostics.report()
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
    private var clipboard: ClipboardController!
    private var quickPaste: ClipboardQuickPasteController!
    private var launcher: LauncherController!
    private var metrics: SystemMetricsController!
    private var launcherSink: AnyCancellable?
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var demoWindow: NSWindow?
    private var languageObserver: NSObjectProtocol?
    private var launcherSettingsObserver: NSObjectProtocol?
    private var openLauncherItem: NSMenuItem!
    private var pauseItem: NSMenuItem!
    private var switcherItem: NSMenuItem!
    private var indicatorItem: NSMenuItem!
    private var clipboardItem: NSMenuItem!
    private var launcherItem: NSMenuItem!
    private var metricsItem: NSMenuItem!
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
        let providers = AppProviderComposition.makeRegistry()
        controller = DockHoverController(preferences: preferences, permissions: permissions, providers: providers)
        controller.openSettings = { [weak self] in self?.showSettings() }
        switcher = SwitcherController(preferences: preferences, permissions: permissions,
                                      catalog: controller.catalog, capture: controller.capture,
                                      thumbnailStore: controller.foregroundCache.thumbnailStore,
                                      providers: providers)
        controller.switcherFocus = { [weak self] in self?.switcher?.focusedPreview }
        controller.isSwitcherActive = { [weak self] in self?.switcher?.isActive ?? false }
        switcher.onWillBeginSession = { [weak self] in self?.controller?.switcherWillBegin() }
        switcher.onFocusChanged = { [weak self] in self?.controller.foregroundChanged() }
        switcher.onWindowsChanged = { [weak self] in self?.controller.windowsChanged() }
        switcher.onWindowMutation = { [weak self] pid, mutation in self?.controller.windowMutation(pid: pid, mutation: mutation) }
        controller.recoveryCandidates = { [weak self] in self?.switcher.recoveryCandidates ?? [] }
        controller.onStageManagerRecovery = { [weak self] in self?.switcher.recoverStageManagerPreviews() }
        controller.onPrivacyReset = { [weak self] in self?.switcher.resetThumbnails() }
        permissions.startObserving()
        controller.start()
        switcher.start()
        desktopIndicator = DesktopIndicatorController(preferences: preferences, catalog: controller.catalog)
        desktopIndicator.start()
        clipboard = ClipboardController(preferences: preferences)
        clipboard.start()
        quickPaste = ClipboardQuickPasteController(preferences: preferences, clipboard: clipboard)
        quickPaste.start()
        launcher = LauncherController()
        launcherSettingsObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init(LauncherShared.openSettingsNotification), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.showLauncherSettings() }
        }
        launcher.syncLanguage(DockHoverLanguage.preference)
        if preferences.launcherEnabled { launcher.setEnabled(true) }
        launcherSink = preferences.$launcherEnabled
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] enabled in
                Task { @MainActor in self?.launcher?.setEnabled(enabled) }
            }
        metrics = SystemMetricsController(preferences: preferences)
        metrics.openSettings = { [weak self] in
            self?.settingsSelection.show(.metrics)
            self?.showSettings()
        }
        metrics.start()
        if !permissions.accessibility { settingsSelection.show(.permissions) }
        if !permissions.accessibility || !UserDefaults.standard.bool(forKey: "hasOpenedSettings") { showSettings() }
        if CommandLine.arguments.contains("--open-settings") { showLauncherSettings() }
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

        // 菜单栏应用没有可见主菜单，但文本框的 ⌘Z / ⌘X / ⌘C / ⌘V / ⌘A 需要由 mainMenu 的编辑菜单分发到响应链。
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let editSubmenu = NSMenu(title: "Edit")
        editSubmenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editSubmenu.addItem(redoItem)
        editSubmenu.addItem(.separator())
        editSubmenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editSubmenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editSubmenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editSubmenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = editSubmenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
    }

    private func configureMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: DockHoverSymbol.menuBar, accessibilityDescription: "DockHover")
            button.image?.isTemplate = true
            button.toolTip = DockHoverLanguage.text("DockHover · hover to preview, click to switch")
        }
        let menu = NSMenu()
        menu.delegate = self
        let title = NSMenuItem(title: "DockHover", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        // 功能开关组。
        pauseItem = NSMenuItem(title: DockHoverLanguage.text("Enable Window Preview (Hover)"), action: #selector(togglePaused), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)
        switcherItem = NSMenuItem(title: DockHoverLanguage.text("Enable Window Switcher (Cmd+Tab)"), action: #selector(toggleSwitcher), keyEquivalent: "")
        switcherItem.target = self
        menu.addItem(switcherItem)
        launcherItem = NSMenuItem(title: DockHoverLanguage.text("Enable Launcher"), action: #selector(toggleLauncher), keyEquivalent: "")
        launcherItem.target = self
        menu.addItem(launcherItem)
        indicatorItem = NSMenuItem(title: DockHoverLanguage.text("Enable Desktop Indicator"), action: #selector(toggleDesktopIndicator), keyEquivalent: "")
        indicatorItem.target = self
        menu.addItem(indicatorItem)
        metricsItem = NSMenuItem(title: DockHoverLanguage.text("Enable System Monitor"), action: #selector(toggleMetrics), keyEquivalent: "")
        metricsItem.target = self
        menu.addItem(metricsItem)
        clipboardItem = NSMenuItem(title: DockHoverLanguage.text("Enable Clipboard History"), action: #selector(toggleClipboard), keyEquivalent: "")
        clipboardItem.target = self
        menu.addItem(clipboardItem)
        menu.addItem(.separator())

        // 操作组：位于功能开关下方；打开启动器仅在启用启动器功能时显示。
        openLauncherItem = NSMenuItem(title: DockHoverLanguage.text("Open Launcher"), action: #selector(openLauncher), keyEquivalent: "")
        openLauncherItem.target = self
        openLauncherItem.image = NSImage(systemSymbolName: "square.grid.3x3", accessibilityDescription: DockHoverLanguage.text("Open Launcher"))
        openLauncherItem.image?.isTemplate = true
        openLauncherItem.isHidden = !preferences.launcherEnabled
        menu.addItem(openLauncherItem)
        settingsItem = NSMenuItem(title: DockHoverLanguage.text("Settings…"), action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: DockHoverLanguage.text("Settings…"))
        settingsItem.image?.isTemplate = true
        menu.addItem(settingsItem)

        // 信息与更新项紧跟操作组，不插入分隔线。
        updatesItem = NSMenuItem(title: DockHoverLanguage.text("Check for Updates…"), action: #selector(UpdateChecker.checkForUpdates(_:)), keyEquivalent: "")
        updatesItem.target = UpdateChecker.shared
        menu.addItem(updatesItem)
        aboutItem = NSMenuItem(title: DockHoverLanguage.text("About DockHover"), action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)
        menu.addItem(.separator())

        // 退出。
        quitItem = NSMenuItem(title: DockHoverLanguage.text("Quit DockHover"), action: #selector(quitImmediately), keyEquivalent: "")
        quitItem.target = self
        menu.addItem(quitItem)
        statusItem.menu = menu
    }

    /// 语言切换后立即刷新菜单栏与已打开窗口的文案，无需重启。
    private func refreshLocalizedChrome() {
        openLauncherItem.title = DockHoverLanguage.text("Open Launcher")
        pauseItem.title = DockHoverLanguage.text("Enable Window Preview (Hover)")
        switcherItem.title = DockHoverLanguage.text("Enable Window Switcher (Cmd+Tab)")
        indicatorItem.title = DockHoverLanguage.text("Enable Desktop Indicator")
        clipboardItem.title = DockHoverLanguage.text("Enable Clipboard History")
        launcherItem.title = DockHoverLanguage.text("Enable Launcher")
        metricsItem.title = DockHoverLanguage.text("Enable System Monitor")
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
        metrics?.refreshLocalization()
        clipboard?.refreshLocalization()
        launcher?.syncLanguage(DockHoverLanguage.preference)
        settingsWindow?.title = DockHoverLanguage.text("DockHover Settings")
        demoWindow?.title = DockHoverLanguage.text("DockHover Sample · no screen capture")
    }

    func menuWillOpen(_ menu: NSMenu) {
        openLauncherItem.isHidden = !preferences.launcherEnabled
        pauseItem.title = DockHoverLanguage.text("Enable Window Preview (Hover)")
        pauseItem.state = preferences.previewEnabled ? .on : .off
        switcherItem.state = preferences.switcherEnabled ? .on : .off
        indicatorItem.state = preferences.desktopIndicatorEnabled ? .on : .off
        clipboardItem.state = preferences.clipboardHistoryEnabled ? .on : .off
        launcherItem.state = preferences.launcherEnabled ? .on : .off
        metricsItem.state = preferences.metricsEnabled ? .on : .off
        permissions.refresh()
    }

    @objc private func openLauncher() {
        // 先让状态栏菜单结束跟踪，避免菜单关闭时的焦点回退把刚唤起的启动器当作失焦收起。
        DispatchQueue.main.async { [weak self] in self?.launcher?.openLauncher() }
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

    @objc private func toggleClipboard() {
        preferences.clipboardHistoryEnabled.toggle()
    }

    @objc private func toggleLauncher() {
        preferences.launcherEnabled.toggle()
    }

    @objc private func toggleMetrics() {
        preferences.metricsEnabled.toggle()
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
            let context = SettingsContext(preferences: preferences, permissions: permissions, selection: settingsSelection, clipboard: clipboard, launcher: launcher, showDemo: { [weak self] in self?.showDemo() })
            window.contentView = NSHostingView(rootView: SettingsView(context: context))
            window.center()
            settingsWindow = window
        }
        UserDefaults.standard.set(true, forKey: "hasOpenedSettings")
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func showAbout() {
        settingsSelection.show(.about)
        showSettings()
    }

    private func showLauncherSettings() {
        settingsSelection.show(.launcher)
        showSettings()
    }

    @objc private func showDemo() {
        if demoWindow == nil {
            let model = DemoPreview.model()
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: model.panelSize), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = DockHoverLanguage.text("DockHover Sample · no screen capture")
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PreviewView(model: model, providers: DemoPreview.providers))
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
        permissions.stopObserving()
        if let launcherSettingsObserver { DistributedNotificationCenter.default().removeObserver(launcherSettingsObserver) }
        // 无论功能开关状态如何都清理可能残留的辅助进程，避免 DockHover 退出后孤立运行。
        launcher?.terminate()
        launcher?.stop()
        quickPaste?.stop()
        clipboard?.stop()
        desktopIndicator?.stop()
        metrics?.stop()
        switcher?.stop()
        controller?.stop()
    }
    @objc private func quitApplication() {
        // 避免确认框未关闭时重复按 ⌘Q 叠出多个模态弹窗。
        guard !isConfirmingQuit else { return }
        // 先收起 DockHover 自己的悬浮预览层，并抬高弹窗层级到 statusBar 之上，确保弹窗不被浮层遮挡。
        controller?.dismiss(suppress: true)
        clipboard?.cancelImagePreview()
        let alert = Self.makeQuitConfirmationAlert()
        alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        isConfirmingQuit = true
        // 菜单栏应用（LSUIElement）需先激活自己，否则确认框可能落在其他 App 窗口后面无法点击。
        NSApp.activate()
        alert.window.initialFirstResponder = alert.buttons[0]
        alert.window.makeFirstResponder(alert.buttons[0])
        let response = alert.runModal()
        isConfirmingQuit = false
        guard response == .alertFirstButtonReturn else { return }
        NSApp.terminate(nil)
    }

    @objc private func quitImmediately() {
        NSApp.terminate(nil)
    }

    private var isConfirmingQuit = false

    /// ⌘Q 退出确认框（纯构建，便于单测；仅拦截用户主动 ⌘Q，状态栏菜单「退出 DockHover」直接退出，不影响 Sparkle 升级或系统关机）。
    static func makeQuitConfirmationAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = DockHoverLanguage.text("Quit DockHover?")
        alert.informativeText = DockHoverLanguage.text("This will close DockHover and all pinned image windows.")
        alert.addButton(withTitle: DockHoverLanguage.text("Quit"))
        alert.addButton(withTitle: DockHoverLanguage.text("Cancel"))
        // 明确指定回车确认退出、Esc 取消，并把初始键盘焦点放在「退出」按钮上（回车或空格均可直接退出）。
        alert.buttons[0].keyEquivalent = "\r"
        alert.buttons[1].keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = alert.buttons[0]
        alert.window.layoutIfNeeded()
        alert.window.makeFirstResponder(alert.buttons[0])
        return alert
    }
}
