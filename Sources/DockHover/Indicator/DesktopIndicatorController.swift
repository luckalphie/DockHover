import AppKit
import Combine

/// 菜单项携带的桌面目标信息，供点击时调用 SkyLight 切换。
private final class DesktopSpaceTarget: NSObject {
    let displayID: String
    let spaceID: UInt64
    init(displayID: String, spaceID: UInt64) {
        self.displayID = displayID
        self.spaceID = spaceID
    }
}

/// 桌面指示器：菜单栏项显示鼠标所在显示器的桌面编号并列出各桌面；
/// macOS 的状态栏项由系统统一镜像，无法按显示器拆分，因此菜单栏项全局只有一个。
/// 右下角角标则按显示器分别创建，每个显示器显示自己的当前桌面编号。
@MainActor
final class DesktopIndicatorController: NSObject, NSMenuDelegate {
    private struct CornerBadge {
        let panel: OverlayPanel
        let imageView: NSImageView
    }

    private let preferences: AppPreferences
    private let catalog: WindowCatalog
    private let badgeRenderer = DesktopBadgeRenderer()
    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private var preferenceSink: AnyCancellable?
    private var menuBarPreferenceSink: AnyCancellable?
    private var cornerPreferenceSink: AnyCancellable?
    private var cornerBadges: [String: CornerBadge] = [:]
    private var notificationTokens: [NSObjectProtocol] = []
    private var dockPreferenceToken: NSObjectProtocol?
    private var timer: Timer?
    private var selectionTask: Task<Void, Never>?
    private var nextTopologyRead: TimeInterval = 0
    private var isEnabled = false
    /// 每个显示器最近一次普通桌面编号，用于全屏 App 激活时保持不变。
    private var lastNumbers: [String: Int] = [:]
    private var snapshots: [DisplaySpaceSnapshot] = []
    private var displayedDisplayID: String?
    private var displayedNumber: Int?
    private var appearanceObservation: NSKeyValueObservation?
    /// 系统是否开启「根据最近使用情况自动重新排列空间」，开启时菜单与悬停提示引导用户关闭。
    private var autoRearrangesSpaces = false

    init(preferences: AppPreferences, catalog: WindowCatalog) {
        self.preferences = preferences
        self.catalog = catalog
    }

    func start() {
        preferenceSink = preferences.$desktopIndicatorEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                Task { @MainActor in self?.setEnabled(enabled) }
            }
        menuBarPreferenceSink = preferences.$desktopIndicatorMenuBar
            .removeDuplicates()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.isEnabled else { return }
                    self.updateStatusItem(number: self.displayedNumber)
                }
            }
        cornerPreferenceSink = preferences.$desktopIndicatorCornerBadge
            .removeDuplicates()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.isEnabled else { return }
                    self.updateCornerBadges()
                }
            }
    }

    func stop() {
        setEnabled(false)
        preferenceSink?.cancel()
        preferenceSink = nil
        menuBarPreferenceSink?.cancel()
        menuBarPreferenceSink = nil
        cornerPreferenceSink?.cancel()
        cornerPreferenceSink = nil
    }

    func refreshLocalization() {
        guard isEnabled else { return }
        updateStatusItem(number: displayedNumber)
        updateCornerBadges()
    }

    private func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            installStatusItem()
            installObservers()
            installAppearanceObserver()
            startTimer()
            refresh()
        } else {
            selectionTask?.cancel()
            selectionTask = nil
            stopTimer()
            removeObservers()
            removeStatusItem()
            removeCornerPanels()
            badgeRenderer.invalidate()
            snapshots = []
            lastNumbers = [:]
            displayedDisplayID = nil
            displayedNumber = nil
            autoRearrangesSpaces = false
        }
    }

    // MARK: - Status item

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        statusItem = item
        self.menu = menu
    }

    private func removeStatusItem() {
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        if let statusItem {
            statusItem.menu = nil
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
        menu = nil
    }

    private func updateStatusItem(number: Int?) {
        guard let statusItem, let button = statusItem.button else { return }
        guard preferences.desktopIndicatorMenuBar, let number else {
            statusItem.isVisible = false
            return
        }
        statusItem.isVisible = true
        button.image = badgeRenderer.menuBarImage(for: number)
        if !button.title.isEmpty { button.title = "" }
        let description = DockHoverLanguage.format("Desktop %d", Int32(number))
        let toolTipText = autoRearrangesSpaces
            ? description + "\n" + DockHoverLanguage.text("Desktop order may change: “Rearrange Spaces based on most recent use” is on")
            : description
        if button.toolTip != toolTipText { button.toolTip = toolTipText }
        button.setAccessibilityLabel(description)
    }

    // MARK: - Corner badge

    /// 某个显示器右下角的固定编号角标。它只是展示层：不抢焦点、不响应点击，也不加入窗口切换循环。
    private func installCornerBadge(for displayID: String) -> CornerBadge {
        if let existing = cornerBadges[displayID] { return existing }
        let panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.title = DockHoverLanguage.text("Desktop Indicator")
        panel.identifier = NSUserInterfaceItemIdentifier("DockHoverDesktopCornerBadge.\(displayID)")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        // 放在桌面背景层级，盖在所有普通窗口和桌面图标之下，而不是浮在它们上面。
        panel.isFloatingPanel = false
        panel.isReleasedWhenClosed = false
        panel.level = DesktopIndicatorGeometry.cornerWindowLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.isMovable = false
        panel.acceptsMouseMovedEvents = false

        let imageView = NSImageView(frame: .zero)
        imageView.imageFrameStyle = .none
        imageView.imageAlignment = .alignCenter
        imageView.imageScaling = .scaleNone
        imageView.isEditable = false
        imageView.autoresizingMask = [.width, .height]
        panel.contentView = imageView

        let badge = CornerBadge(panel: panel, imageView: imageView)
        cornerBadges[displayID] = badge
        return badge
    }

    private func removeCornerPanels() {
        for badge in cornerBadges.values { badge.panel.orderOut(nil) }
        cornerBadges.removeAll()
    }

    /// 每个显示器各自维护一个角标，不再只显示鼠标所在显示器的那一个。
    private func updateCornerBadges() {
        let dockAutoHides = DesktopIndicatorVisibility.dockAutoHides
        let screens = NSScreen.screens.compactMap { screen -> (displayID: String, screen: NSScreen)? in
            guard let displayID = DisplaySpaces.displayID(for: screen) else { return nil }
            return (displayID, screen)
        }
        let liveIDs = Set(screens.map(\.displayID))
        let staleIDs = cornerBadges.keys.filter { !liveIDs.contains($0) }
        for displayID in staleIDs {
            cornerBadges.removeValue(forKey: displayID)?.panel.orderOut(nil)
        }
        guard isEnabled, preferences.desktopIndicatorCornerBadge else {
            for badge in cornerBadges.values { badge.panel.orderOut(nil) }
            return
        }
        for (displayID, screen) in screens {
            let currentNumber = currentDesktopNumber(for: displayID)
            guard DesktopIndicatorVisibility.showsCornerBadge(isDesktopSpace: currentNumber != nil,
                                                              dockAutoHides: dockAutoHides),
                  let number = currentNumber else {
                cornerBadges[displayID]?.panel.orderOut(nil)
                continue
            }
            let badge = installCornerBadge(for: displayID)
            updateCornerBadge(badge, number: number, screen: screen)
        }
    }

    private func updateCornerBadge(_ badge: CornerBadge, number: Int, screen: NSScreen) {
        let image = badgeRenderer.cornerImage(for: number)
        badge.imageView.image = image
        let frame = DesktopIndicatorGeometry.cornerFrame(badgeSize: image.size, visibleFrame: screen.visibleFrame,
                                                         screenFrame: screen.frame)
        if badge.panel.frame != frame { badge.panel.setFrame(frame, display: true) }
        badge.imageView.frame = NSRect(origin: .zero, size: frame.size)
        badge.imageView.setAccessibilityLabel(DockHoverLanguage.format("Desktop %d", Int32(number)))
        if !badge.panel.isVisible { badge.panel.orderFrontRegardless() }
    }

    private func resolvedDesktopNumber(for displayID: String) -> Int? {
        guard let snapshot = snapshots.first(where: { $0.displayID == displayID }) else { return nil }
        return DesktopNumbering.resolvedNumber(spaces: snapshot.spaces, currentSpaceID: snapshot.currentSpaceID,
                                               lastKnown: lastNumbers[displayID])
    }

    /// 角标只跟随普通桌面；进入全屏 App 的 Space 时返回 nil，避免沿用上一个桌面编号。
    private func currentDesktopNumber(for displayID: String) -> Int? {
        guard let snapshot = snapshots.first(where: { $0.displayID == displayID }) else { return nil }
        return DesktopNumbering.desktopNumber(spaces: snapshot.spaces, currentSpaceID: snapshot.currentSpaceID)
    }

    // MARK: - Observation

    private func installObservers() {
        guard notificationTokens.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let workspaceNames: [Notification.Name] = [
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ]
        for name in workspaceNames {
            notificationTokens.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        let defaultNames: [Notification.Name] = [
            NSApplication.didChangeScreenParametersNotification,
        ]
        for name in defaultNames {
            notificationTokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.selectionTask?.cancel()
                    self?.refresh()
                }
            })
        }
        // Dock 的「自动隐藏」等偏好变更会走分布式通知；刷新后角标可立即跟随显示或隐藏。
        dockPreferenceToken = DistributedNotificationCenter.default().addObserver(
            forName: .init("com.apple.dock.prefchanged"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    private func removeObservers() {
        for token in notificationTokens {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
            NotificationCenter.default.removeObserver(token)
        }
        notificationTokens.removeAll()
        if let dockPreferenceToken {
            DistributedNotificationCenter.default().removeObserver(dockPreferenceToken)
        }
        dockPreferenceToken = nil
    }

    private func installAppearanceObserver() {
        guard appearanceObservation == nil else { return }
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.badgeRenderer.invalidate()
                self.prewarmBadgeImages()
                self.updateStatusItem(number: self.displayedNumber)
                self.updateCornerBadges()
            }
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        // 兜底：Mission Control 中重排/增删桌面、鼠标跨显示器时未必触发通知，低频刷新。
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isEnabled else { return }
                if ProcessInfo.processInfo.systemUptime >= self.nextTopologyRead { self.refresh() }
                else if self.activeDisplayID(in: self.snapshots) != self.displayedDisplayID { self.updateDisplay() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Refresh

    private func refresh() {
        guard isEnabled else { return }
        let latest = DisplaySpaces.snapshots()
        nextTopologyRead = ProcessInfo.processInfo.systemUptime + 8
        snapshots = latest
        let rearrangesNow = DesktopOrderPreference.autoRearranges
        if rearrangesNow != autoRearrangesSpaces {
            autoRearrangesSpaces = rearrangesNow
            updateStatusItem(number: displayedNumber)
        }
        let liveIDs = Set(latest.map(\.displayID))
        lastNumbers = lastNumbers.filter { liveIDs.contains($0.key) }
        for snapshot in latest {
            if let number = DesktopNumbering.desktopNumber(spaces: snapshot.spaces, currentSpaceID: snapshot.currentSpaceID) {
                lastNumbers[snapshot.displayID] = number
            }
        }
        prewarmBadgeImages()
        updateDisplay()
    }

    /// 缓存的编号图像只跟数字和应用外观有关；桌面数量变化或外观变化后重新预热。
    private func prewarmBadgeImages() {
        let maxDesktopCount = max(snapshots.map { $0.spaces.filter(\.isDesktop).count }.max() ?? 0,
                                  lastNumbers.values.max() ?? 0)
        badgeRenderer.prewarm(maxDesktopCount: maxDesktopCount)
    }

    private func updateDisplay() {
        let displayID = activeDisplayID(in: snapshots)
        let number = displayID.flatMap { resolvedDesktopNumber(for: $0) }
        let menuBarNeedsImage = preferences.desktopIndicatorMenuBar && statusItem?.button?.image == nil
        let displayChanged = displayedDisplayID != displayID || displayedNumber != number || menuBarNeedsImage
        displayedDisplayID = displayID
        displayedNumber = number
        if displayChanged { updateStatusItem(number: number) }
        updateCornerBadges()
    }

    private func activeDisplayID(in snapshots: [DisplaySpaceSnapshot]) -> String? {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.main ?? NSScreen.screens.first
        if let id = screen.flatMap(DisplaySpaces.displayID(for:)),
           snapshots.contains(where: { $0.displayID == id }) {
            return id
        }
        if let ordered = DisplaySpaces.orderedDisplayIDs().first(where: { id in
            snapshots.contains(where: { $0.displayID == id })
        }) {
            return ordered
        }
        return snapshots.first?.displayID
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        menu.removeAllItems()
        guard let displayID = displayedDisplayID,
              let snapshot = snapshots.first(where: { $0.displayID == displayID }) else {
            addPlaceholder(to: menu, text: DockHoverLanguage.text("No desktops available"))
            return
        }
        let excluded = WindowFilter.excludedBundleIDs(from: preferences.excludedApplications)
        var addedAny = false
        for entry in DesktopIndicatorMenu.entries(for: snapshot) {
            switch entry {
            case let .desktop(number, spaceID):
                addedAny = true
                let apps = eligibleApps(onSpace: spaceID, excludedBundleIDs: excluded)
                let item = makeSpaceItem(spaceID: spaceID, displayID: displayID,
                                         currentSpaceID: snapshot.currentSpaceID, hasApps: !apps.isEmpty)
                item.attributedTitle = menuTitle(number: number, icon: compositeIcon(for: apps))
                item.toolTip = DockHoverLanguage.format("Desktop %d", Int32(number))
                menu.addItem(item)
            case let .fullScreen(spaceID):
                // 全屏 App 不参与桌面编号：只列出有可显示应用的 Space，用应用图标 + 名称标识。
                let apps = eligibleApps(onSpace: spaceID, excludedBundleIDs: excluded)
                guard !apps.isEmpty else { continue }
                addedAny = true
                let name = apps.first?.localizedName.flatMap { $0.isEmpty ? nil : $0 }
                    ?? DockHoverLanguage.text("Full Screen")
                let item = makeSpaceItem(spaceID: spaceID, displayID: displayID,
                                         currentSpaceID: snapshot.currentSpaceID, hasApps: !apps.isEmpty)
                item.attributedTitle = menuTitle(number: nil, icon: compositeIcon(for: apps), name: name)
                item.toolTip = name
                menu.addItem(item)
            }
        }
        if !addedAny {
            addPlaceholder(to: menu, text: DockHoverLanguage.text("No desktops available"))
        }
        if autoRearrangesSpaces {
            menu.addItem(.separator())
            menu.addItem(makeDesktopOrderHintItem())
            menu.addItem(makeMissionControlSettingsItem())
        }
    }

    /// 系统开启自动重排时的提示行：只读、橙色小字，说明桌面顺序为何会变化。
    private func makeDesktopOrderHintItem() -> NSMenuItem {
        let text = DockHoverLanguage.text("“Rearrange Spaces based on most recent use” is on")
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.systemOrange,
        ])
        return item
    }

    private func makeMissionControlSettingsItem() -> NSMenuItem {
        let item = NSMenuItem(title: DockHoverLanguage.text("Open Mission Control Settings…"),
                              action: #selector(openMissionControlSettings), keyEquivalent: "")
        item.target = self
        item.isEnabled = true
        return item
    }

    @objc private func openMissionControlSettings() {
        DesktopOrderPreference.openSystemSettings()
    }

    private func makeSpaceItem(spaceID: UInt64, displayID: String, currentSpaceID: UInt64?, hasApps: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: #selector(selectDesktop(_:)), keyEquivalent: "")
        item.target = self
        item.isEnabled = hasApps || currentSpaceID == spaceID
        item.state = currentSpaceID == spaceID ? .on : .off
        item.representedObject = DesktopSpaceTarget(displayID: displayID, spaceID: spaceID)
        return item
    }

    /// 与切换器共用同一套应用筛选：只保留普通前台 App、排除 DockHover 自身与用户在设置里排除的应用，
    /// 同一 App 的多个进程只显示一次。
    private func eligibleApps(onSpace spaceID: UInt64, excludedBundleIDs: Set<String>) -> [NSRunningApplication] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var seen = Set<String>()
        return DisplaySpaces.appPIDs(onSpace: spaceID).compactMap { pid in
            guard let app = NSRunningApplication(processIdentifier: pid),
                  WindowFilter.isEligibleApplication(app, excludedPIDs: [ownPID], excludedBundleIDs: excludedBundleIDs) else {
                return nil
            }
            let key = app.bundleIdentifier ?? app.bundleURL?.path ?? "pid:\(pid)"
            guard seen.insert(key).inserted else { return nil }
            return app
        }
    }

    @objc private func selectDesktop(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? DesktopSpaceTarget else { return }
        selectionTask?.cancel()
        let intent = catalog.navigation.begin()
        selectionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            guard let self, self.isEnabled, self.catalog.navigation.isCurrent(intent) else { return }
            await self.navigate(to: target, intent: intent)
        }
    }

    private func navigate(to target: DesktopSpaceTarget, intent: UUID) async {
        guard let source = currentSpace(for: target), source != target.spaceID else { return }
        let activePIDs = Set(DisplaySpaces.appPIDs(onSpace: source))
        let windows = DisplaySpaces.spaceWindows(onSpace: target.spaceID)
        let preferred = windows.first { !activePIDs.contains($0.pid) } ?? windows.first
        if let window = preferred, await catalog.revealSpace(spaceID: target.spaceID, displayID: target.displayID,
                                                             window: window, intent: intent) {
            // `revealSpace` 已通过统一 focus 流程确认桌面切换成功；这里只做最终状态检查。
            guard isEnabled, catalog.navigation.isCurrent(intent), currentSpace(for: target) == source else { return }
        }
        guard isEnabled, catalog.navigation.isCurrent(intent), currentSpace(for: target) == source else { return }
        DisplaySpaces.activateSpace(target.spaceID, onDisplay: target.displayID)
    }

    private func currentSpace(for target: DesktopSpaceTarget) -> UInt64? {
        guard let display = DisplaySpaces.snapshots().first(where: { $0.displayID == target.displayID }),
              display.spaces.contains(where: { $0.id == target.spaceID }) else { return nil }
        return display.currentSpaceID
    }
}
