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

/// 菜单栏桌面指示器：一个状态栏项显示当前显示器桌面编号，点击后列出各桌面及运行应用图标。
/// macOS 只允许一个状态栏项在各显示器菜单栏镜像/跟随显示，因此每个显示器独立计算编号，
/// 图标显示鼠标所在显示器的桌面编号。
@MainActor
final class DesktopIndicatorController: NSObject, NSMenuDelegate {
    private let preferences: AppPreferences
    private let catalog: WindowCatalog
    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private var preferenceSink: AnyCancellable?
    private var notificationTokens: [NSObjectProtocol] = []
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
    }

    func stop() {
        setEnabled(false)
        preferenceSink?.cancel()
        preferenceSink = nil
    }

    func refreshLocalization() {
        guard isEnabled, let number = displayedNumber else { return }
        updateStatusItem(number: number)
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
            snapshots = []
            lastNumbers = [:]
            displayedDisplayID = nil
            displayedNumber = nil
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
        guard let number else {
            statusItem.isVisible = false
            return
        }
        statusItem.isVisible = true
        button.image = badgeImage(for: number)
        if !button.title.isEmpty { button.title = "" }
        let description = DockHoverLanguage.format("Desktop %d", Int32(number))
        if button.toolTip != description { button.toolTip = description }
        button.setAccessibilityLabel(description)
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
    }

    private func removeObservers() {
        for token in notificationTokens {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
            NotificationCenter.default.removeObserver(token)
        }
        notificationTokens.removeAll()
    }

    private func installAppearanceObserver() {
        guard appearanceObservation == nil else { return }
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, let number = self.displayedNumber else { return }
                self.updateStatusItem(number: number)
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
        let liveIDs = Set(latest.map(\.displayID))
        lastNumbers = lastNumbers.filter { liveIDs.contains($0.key) }
        for snapshot in latest {
            if let number = DesktopNumbering.desktopNumber(spaces: snapshot.spaces, currentSpaceID: snapshot.currentSpaceID) {
                lastNumbers[snapshot.displayID] = number
            }
        }
        updateDisplay()
    }

    private func updateDisplay() {
        let displayID = activeDisplayID(in: snapshots)
        let number = snapshots.first(where: { $0.displayID == displayID }).flatMap {
            DesktopNumbering.resolvedNumber(spaces: $0.spaces, currentSpaceID: $0.currentSpaceID, lastKnown: lastNumbers[$0.displayID])
        }
        guard displayedDisplayID != displayID || displayedNumber != number || statusItem?.button?.image == nil else { return }
        displayedDisplayID = displayID
        displayedNumber = number
        updateStatusItem(number: number)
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
        var desktopNumber = 0
        for space in snapshot.spaces where space.isDesktop {
            desktopNumber += 1
            let item = NSMenuItem(title: "", action: #selector(selectDesktop(_:)), keyEquivalent: "")
            item.target = self
            item.isEnabled = true
            item.state = desktopNumber == displayedNumber ? .on : .off
            item.attributedTitle = menuTitle(number: desktopNumber,
                                             icon: compositeIcon(for: DisplaySpaces.appPIDs(onSpace: space.id)))
            item.representedObject = DesktopSpaceTarget(displayID: displayID, spaceID: space.id)
            item.toolTip = DockHoverLanguage.format("Desktop %d", Int32(desktopNumber))
            menu.addItem(item)
        }
        if desktopNumber == 0 {
            addPlaceholder(to: menu, text: DockHoverLanguage.text("No desktops available"))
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
        let sourcePID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let activePIDs = Set(DisplaySpaces.appPIDs(onSpace: source))
        let windows = DisplaySpaces.spaceWindows(onSpace: target.spaceID)
        let preferred = windows.first { !activePIDs.contains($0.pid) } ?? windows.first
        if let window = preferred, await catalog.revealSpace(spaceID: target.spaceID, window: window, intent: intent) {
            for _ in 0..<10 {
                do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                guard isEnabled, catalog.navigation.isCurrent(intent), currentSpace(for: target) == source else { return }
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
                if front != nil && front != sourcePID && front != window.pid { return }
            }
        }
        guard isEnabled, catalog.navigation.isCurrent(intent), currentSpace(for: target) == source else { return }
        DisplaySpaces.activateSpace(target.spaceID, onDisplay: target.displayID)
    }

    private func currentSpace(for target: DesktopSpaceTarget) -> UInt64? {
        guard let display = DisplaySpaces.snapshots().first(where: { $0.displayID == target.displayID }),
              display.spaces.contains(where: { $0.id == target.spaceID && $0.isDesktop }) else { return nil }
        return display.currentSpaceID
    }
}
