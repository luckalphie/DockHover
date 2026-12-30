import AppKit
import SwiftUI
import LauncherShared
import os

@main
@MainActor
enum DockHoverLauncherApp {
    static func main() {
        let application = NSApplication.shared
        if CommandLine.arguments.dropFirst() == ["--check-localizations"] {
            // 发布包自检入口：验证 .lproj/Localizable.strings 与 TextKey 键集完全一致，且两种语言都能正常解析。
            for language in [InterfaceLanguage.english, .simplifiedChinese] {
                let localizer = Localizer(language: language)
                guard let directory = Localizer.resourceDirectory(for: language),
                      let data = try? Data(contentsOf: directory.appendingPathComponent("Localizable.strings")),
                      let strings = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: String],
                      Set(strings.keys) == Set(TextKey.allCases.map(\.rawValue)),
                      TextKey.allCases.allSatisfy({ strings[$0.rawValue]?.isEmpty == false && localizer.text($0) != $0.rawValue }) else {
                    fputs("DockHover Launcher localization resources are incomplete.\n", stderr)
                    exit(1)
                }
            }
            print("DockHoverLauncher: en and zh-Hans localization resources verified (\(TextKey.allCases.count) keys each).")
            return
        }
        // DockHover 关闭启动器功能时会先写入 enabled=false，再终止本进程。
        // 如果用户点击已固定在 Dock 的图标重新拉起，而功能仍关闭，则直接退出。
        let defaults = LauncherShared.sharedDefaults()
        guard defaults.object(forKey: LauncherShared.enabledKey) as? Bool == true else { return }
        let delegate = LauncherDelegate()
        application.delegate = delegate
        // regular 策略让 DockHover 启动器自动出现在 Dock，用户可固定在任意位置；
        // 同时保留非激活面板 + canJoinAllApplications/stationary，避免台前调度切换应用组。
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { application.run() }
    }
}

final class LauncherWindow: NSPanel {
    var escapePressed: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { escapePressed?() }
}

@MainActor
final class LauncherDelegate: NSObject, NSApplicationDelegate {
    private let model = LauncherModel()
    private let shortcut = GlobalShortcut()
    private var window: LauncherWindow!
    private var eventMonitor: Any?
    private var directoryWatcher: ApplicationDirectoryWatcher?
    private var screenObserver: NSObjectProtocol?
    private var configObserver: NSObjectProtocol?
    private var commandObserver: NSObjectProtocol?
    private var isHiding = false
    private var animationSequence = 0
    private var trackingMenu = false
    /// 展示后短时间忽略失焦收起，等待菜单关闭/系统激活交接稳定。
    private var suppressResignHideUntil = Date.distantPast
    private static let logger = Logger(subsystem: LauncherShared.logSubsystem, category: "launcher")
    private let openSettingsOnLaunch = CommandLine.arguments.contains("--open-settings")
    private var backgroundLaunch: Bool { openSettingsOnLaunch || CommandLine.arguments.contains("--background") }

    private var appDisplayName: String {
        (Bundle.main.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? LauncherShared.helperAppName
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureMenu()
        configureWindow()
        NotificationCenter.default.addObserver(self, selector: #selector(launcherResignedKey), name: NSWindow.didResignKeyNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(menuTrackingBegan), name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuTrackingEnded), name: NSMenu.didEndTrackingNotification, object: nil)
        model.dismissRequested = { [weak self] in self?.hideLauncher() }
        model.languageChanged = { [weak self] in self?.configureMenu() }
        model.shortcutChanged = { [weak self] preset in self?.registerShortcut(preset) }
        model.settingsRequested = { [weak self] in self?.openSettings() }
        shortcut.action = { [weak self] in self?.toggleLauncher() }
        registerShortcut(model.shortcut)
        directoryWatcher = ApplicationDirectoryWatcher { [weak self] in self?.model.scheduleRefresh() }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.window.isVisible else { return }
                if !self.positionWindow() { self.hideLauncher() }
            }
        }
        let center = DistributedNotificationCenter.default()
        configObserver = center.addObserver(forName: .init(LauncherShared.configChangedNotification), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.model.reloadExternalPreferences() }
        }
        commandObserver = center.addObserver(forName: .init(LauncherShared.commandNotification), object: nil, queue: .main) { [weak self] notification in
            let command = notification.userInfo?["command"] as? String
            let identifier = notification.userInfo?["id"] as? String
            DispatchQueue.main.async { self?.handleCommand(command, identifier: identifier) }
        }
        // 本地事件监视器只收到本进程事件；后台窗口收到的定向滚轮/按键也应正常处理。
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
            guard let self, self.window.isVisible, !self.isHiding else { return event }
            if self.model.draggedItemID != nil && event.type == .keyDown { return event }
            if !self.trackingMenu, event.type == .keyDown, self.model.handleKey(event) { return nil }
            if !self.trackingMenu, event.type == .scrollWheel, self.model.handleScroll(event) { return nil }
            return event
        }
        model.refreshApplications()
        model.writeStatus()
        if openSettingsOnLaunch {
            _ = LauncherShared.consumeShowRequest()
            openSettings()
        } else if LauncherShared.consumeShowRequest() {
            Self.logger.info("consumed pending show request on launch")
            showLauncher()
        } else if !backgroundLaunch {
            showLauncher()
        }
    }

    private func configureWindow() {
        window = LauncherWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = appDisplayName
        window.identifier = NSUserInterfaceItemIdentifier("launcher")
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        // 覆盖当前桌面而不创建新的全屏 Space，也允许在其他应用的全屏 Space 中呼出。
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .stationary, .ignoresCycle]
        window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        window.escapePressed = { [weak self] in self?.model.handleEscape() }
        window.contentView = NSHostingView(rootView: LauncherView(model: model))
    }

    @discardableResult
    private func positionWindow() -> Bool {
        let mouse = NSEvent.mouseLocation
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? screens.first else { return false }
        window.setFrame(screen.frame, display: true)
        model.updateWallpaper(for: screen)
        return true
    }

    private func toggleLauncher() {
        if window.isVisible && !isHiding { hideLauncher() }
        else { showLauncher() }
    }

    private func showLauncher() {
        animationSequence += 1
        isHiding = false
        guard positionWindow() else { return }
        model.prepareToShow()
        let sequence = animationSequence
        suppressResignHideUntil = Date().addingTimeInterval(0.6)
        // 从菜单栏命令或设置页唤起时强制激活；macOS 14+ 的协作式 activate() 在后台 IPC 场景可能被拒绝。
        NSApp.activate(ignoringOtherApps: true)
        window.alphaValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 0
        window.makeKeyAndOrderFront(nil)
        // 菜单关闭或系统焦点回退可能稍晚于本次调用；延迟复核并重新抢回焦点，避免窗口被立即隐藏。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.animationSequence == sequence, self.window.isVisible, !self.isHiding else { return }
            if !NSApp.isActive || !self.window.isKeyWindow {
                Self.logger.info("reasserting activation after show")
                NSApp.activate(ignoringOtherApps: true)
                self.window.makeKeyAndOrderFront(nil)
            }
        }
        Self.logger.info("showLauncher activated, appActive=\(NSApp.isActive, privacy: .public)")
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.12 : 0.34
            window.animator().alphaValue = 1
        }
    }

    private func hideLauncher() {
        guard window.isVisible, !isHiding else { return }
        isHiding = true
        animationSequence += 1
        let sequence = animationSequence
        model.prepareToHide()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.12 : 0.34
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.animationSequence == sequence else { return }
                self.window.orderOut(nil)
                self.isHiding = false
            }
        })
    }

    @objc private func launcherResignedKey(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.trackingMenu,
                  self.window.isVisible, !self.window.isKeyWindow, NSApp.keyWindow == nil else { return }
            guard Date() >= self.suppressResignHideUntil else {
                Self.logger.info("ignoring resign during show grace period")
                return
            }
            self.hideLauncher()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 点击 Dock 图标：已经显示时只恢复焦点，不重置搜索词和页码。
        if window.isVisible && !isHiding { window.makeKeyAndOrderFront(nil) }
        else { showLauncher() }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func handleCommand(_ command: String?, identifier: String?) {
        switch command {
        case "show":
            _ = LauncherShared.consumeShowRequest()
            Self.logger.info("received show command")
            showLauncher()
        case "refresh": model.refreshApplications()
        case "resetLayout": model.restoreDefaultOrganization()
        case "restoreHidden": if let identifier { model.restoreApplication(id: identifier) }
        default: break
        }
    }

    /// 齿轮按钮：收起启动器并打开 DockHover 设置窗口的「启动器」分页。
    @objc private func openSettings() {
        hideLauncher()
        if !NSRunningApplication.runningApplications(withBundleIdentifier: LauncherShared.mainBundleIdentifier).isEmpty {
            DistributedNotificationCenter.default().post(name: .init(LauncherShared.openSettingsNotification), object: nil)
            return
        }
        guard let url = LauncherShared.mainAppURL() else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--open-settings"]
        configuration.createsNewApplicationInstance = false
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    private func registerShortcut(_ preset: ShortcutPreset) {
        if !shortcut.register(preset) {
            model.failure = .shortcutUnavailable(preset)
        }
    }

    @objc private func showAbout() {
        animationSequence += 1
        isHiding = false
        model.prepareToHide()
        window.orderOut(nil)
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: appDisplayName])
    }

    @objc private func menuTrackingBegan() { trackingMenu = true }
    @objc private func menuTrackingEnded() { trackingMenu = false }

    private func configureMenu() {
        let menu = NSMenu()
        let applicationMenu = NSMenu()
        let item = NSMenuItem(title: appDisplayName, action: nil, keyEquivalent: "")
        item.submenu = applicationMenu
        menu.addItem(item)
        let about = applicationMenu.addItem(withTitle: model.text(.aboutApplication), action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        let settings = applicationMenu.addItem(withTitle: model.text(.menuSettings), action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        applicationMenu.addItem(.separator())
        let quit = applicationMenu.addItem(withTitle: model.text(.quitApplication), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp

        // 启动器搜索框需要编辑菜单才能响应 ⌘C / ⌘V / ⌘A 等快捷键。
        let edit = NSMenu(title: model.text(.editMenu))
        for (title, action, key) in [(TextKey.undo, "undo:", "z"), (.cut, "cut:", "x"), (.copy, "copy:", "c"), (.paste, "paste:", "v"), (.selectAll, "selectAll:", "a")] {
            edit.addItem(withTitle: model.text(title), action: Selector(action), keyEquivalent: key)
        }
        let editItem = NSMenuItem(title: model.text(.editMenu), action: nil, keyEquivalent: "")
        editItem.submenu = edit
        menu.addItem(editItem)
        NSApp.mainMenu = menu
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let configObserver { DistributedNotificationCenter.default().removeObserver(configObserver) }
        if let commandObserver { DistributedNotificationCenter.default().removeObserver(commandObserver) }
    }
}
