import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI
import os

@MainActor
final class SwitcherController {
    private let preferences: AppPreferences
    private let permissions: PermissionStore
    private let catalog: WindowCatalog
    private let capture: WindowCapture
    private let thumbnailStore: ThumbnailStore
    private let providers: AppProviderRegistry
    private let model = SwitcherModel()
    private let monitor = SwitcherHotkeyMonitor()
    private lazy var activator: WindowActivationCoordinator = WindowActivationCoordinator(catalog: catalog) { [weak self] key in
        guard let self else { return }
        self.focusObserver.discardFocusUnless(key)
        self.candidates.history.record(key)
    }
    private lazy var focusObserver: WindowFocusObserver = WindowFocusObserver { [weak self] key in
        self?.activator.observe(key)
    }
    private let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "Switcher")

    private var candidates = SwitcherCandidates()
    var focusedPreview: (pid_t, WindowKey)? {
        focusObserver.latest.map { ($0.pid, $0.key) }
    }
    var onFocusChanged: (() -> Void)?
    var onWindowsChanged: (() -> Void)?
    var onWindowMutation: ((pid_t, WindowMutation) -> Void)?
    private var state = SwitcherState()
    private var panel: OverlayPanel!
    private var orderedItems: [SwitcherWindow] = []
    private var selectedIndex = 0
    private var overlayTimer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var actionTask: Task<Void, Never>?
    private var needsCandidateSync = false
    private lazy var thumbnails = SwitcherThumbnails(store: thumbnailStore, model: model, capture: capture, catalog: catalog, permissions: permissions, preferences: preferences)
    private var lastRefreshAt: TimeInterval = 0
    private var pageSize = 6
    private var sessionScreen: NSScreen?
    private var screenSharingBypass = false
    private var suspension = SessionSuspension()
    private var suspended: Bool { suspension.isSuspended }
    /// 安全输入下系统过滤 CGEventTap 的 keyDown：会话期间轮询按键状态读取方向键 / Esc。
    private var secureKeyTimer: Timer?
    private var secureKeyWasDown: [Int64: Bool] = [:]
    private var secureKeyRepeatAt: [Int64: TimeInterval] = [:]
    private static let securePolledKeys: [Int64] = [
        SwitcherNavigation.leftKey, SwitcherNavigation.rightKey,
        SwitcherNavigation.upKey, SwitcherNavigation.downKey, 53,
    ]
    private var cancellables = Set<AnyCancellable>()

    var onWillBeginSession: (() -> Void)?
    var isActive: Bool { state.sessionActive || panel?.isVisible == true }

    init(preferences: AppPreferences, permissions: PermissionStore,
         catalog: WindowCatalog, capture: WindowCapture, thumbnailStore: ThumbnailStore,
         providers: AppProviderRegistry) {
        self.preferences = preferences
        self.permissions = permissions
        self.catalog = catalog
        self.capture = capture
        self.thumbnailStore = thumbnailStore
        self.providers = providers
        configurePanel()
    }

    func start() {
        monitor.onEvent = { [weak self] type, event in
            self?.handle(type: type, event: event) ?? false
        }
        monitor.onTapDisabled = { [weak self] in
            self?.cancelSessionFromSystem()
        }
        monitor.onClick = { [weak self] in
            // 点击时只让旧确认失效；实际切换顺序交给系统的窗口焦点。
            self?.activator.cancel()
            self?.focusObserver.invalidateReads()
        }
        preferences.$switcherEnabled
            .combineLatest(permissions.$accessibility)
            .sink { [weak self] enabled, trusted in
                Task { @MainActor in
                    self?.updateMonitoring(enabled: enabled, trusted: trusted)
                }
            }
            .store(in: &cancellables)
        preferences.$switcherShowsOtherDisplays
            .combineLatest(preferences.$switcherShowsOtherDesktops,
                           preferences.$switcherExcludedApplications)
            .dropFirst()
            .sink { [weak self] _, _, _ in
                self?.cancelSessionFromSystem()
                self?.candidates = SwitcherCandidates()
                Task { @MainActor in self?.scheduleRefresh(after: 0.05) }
            }
            .store(in: &cancellables)
        focusObserver.onWindowsChanged = { [weak self] in
            self?.onWindowsChanged?()
            self?.scheduleRefresh(after: 0.08)
        }
        focusObserver.onActivation = { [weak self] pid, key in
            self?.thumbnailStore.markChanged(key, pid: pid, event: .activation)
            self?.onFocusChanged?()
        }
        focusObserver.onWindowMutation = { [weak self] pid, mutation in
            guard let self else { return }
            Task { await self.catalog.invalidateWindowSnapshot(for: pid) }
            self.onWindowMutation?(pid, mutation)
        }
        permissions.$screenCapture.combineLatest(preferences.$switcherShowsThumbnails, preferences.$switcherDisplayMode)
            .dropFirst()
            .sink { [weak self] _, _, _ in self?.cancelSessionFromSystem() }
            .store(in: &cancellables)
        installObservers()
    }

    var recoveryCandidates: [ThumbnailStore.Request] {
        guard preferences.switcherEnabled else { return [] }
        return candidates.items.values.compactMap { item in
            guard !item.window.isMinimized, !item.application.isTerminated,
                  !preferences.isSwitcherExcluded(item.application.bundleIdentifier) else { return nil }
            return ThumbnailStore.Request(key: item.key, pid: item.pid)
        }
    }

    func recoverStageManagerPreviews() {
        guard state.sessionActive, state.overlayVisible, model.showsThumbnails else { return }
        thumbnails.cancel()
        loadThumbnailsForVisiblePage()
        scheduleRefresh()
    }

    func resetThumbnails() {
        thumbnails.cancel()
        if model.showsThumbnails { cancelSessionFromSystem() }
    }

    func stop() {
        suspension.suspend(NSWorkspace.willSleepNotification)
        updateMonitoring(enabled: false, trusted: false)
        cancelSession()
        cancellables.removeAll()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Monitoring

    private func updateMonitoring(enabled: Bool, trusted: Bool) {
        if enabled && trusted && !suspended {
            focusObserver.start()
            if !monitor.isInstalled {
                if monitor.install() {
                    logger.notice("switcher hotkey installed")
                } else {
                    logger.error("switcher hotkey tap unavailable")
                }
            }
            scheduleRefresh(after: 0.05)
        } else {
            focusObserver.stop()
            activator.cancel()
            refreshTask?.cancel()
            candidates = SwitcherCandidates()
            screenSharingBypass = false
            if monitor.isInstalled { monitor.uninstall() }
            cancelSessionFromSystem()
        }
    }

    private func installObservers() {
        // 激活 / 启动由 WindowFocusObserver 监听；系统状态通知与预览共用注册。
        // 应用退出后的缓存清理由 DockHoverController 统一负责，这里不再重复监听。
        SystemLifecycleObservers.register(target: self, willSleep: #selector(systemWillSuspend),
                                          didWake: #selector(systemDidWake),
                                          screenChanged: #selector(screenChanged),
                                          menuOpened: #selector(menuOpened))
    }

    @objc private func systemWillSuspend(_ notification: Notification) {
        suspension.suspend(notification.name)
        updateMonitoring(enabled: false, trusted: false)
    }

    @objc private func systemDidWake(_ notification: Notification) {
        suspension.resume(notification.name)
        guard !suspended else { return }
        permissions.refresh()
        updateMonitoring(enabled: preferences.switcherEnabled, trusted: permissions.accessibility)
    }

    @objc private func screenChanged() {
        cancelSessionFromSystem()
        scheduleRefresh()
    }

    @objc private func menuOpened() {
        cancelSessionFromSystem()
    }

    // MARK: - Cache

    private func scheduleRefresh(after delay: TimeInterval = 0) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard let self, !Task.isCancelled else { return }
            await self.refreshCache()
        }
    }

    private func refreshCache() async {
        guard preferences.switcherEnabled, permissions.accessibility, !suspended else { return }
        guard let (desktops, items) = await SwitcherCandidates.load(preferences: preferences, capture: capture, catalog: catalog),
              !Task.isCancelled, preferences.switcherEnabled, permissions.accessibility, !suspended else { return }
        thumbnailStore.scheduleWindowCheck()
        lastRefreshAt = ProcessInfo.processInfo.systemUptime
        candidates.update(items, desktops: desktops)
        guard state.sessionActive else { return }
        if model.isOperating {
            needsCandidateSync = true
            return
        }
        reconcileSessionCandidates()
    }

    private func reconcileSessionCandidates() {
        // 空会话刷新后按最新候选回填或保持空卡片，不取消会话。
        guard !orderedItems.isEmpty else {
            refillEmptySession()
            return
        }
        let live = Set(orderedItems.compactMap { item in
            candidates.items[item.key]?.pid == item.pid ? item.key : nil
        })
        guard let remaining = WindowHistory.survivingSelection(orderedItems.map(\.key), selected: selectedIndex, live: live) else {
            cancelSession()
            return
        }
        var changed = remaining.ids.count != orderedItems.count
        for index in orderedItems.indices {
            let item = orderedItems[index]
            guard live.contains(item.key), let updated = candidates.items[item.key]?.window,
                  updated.isMinimized != item.window.isMinimized || ThumbnailStore.sizeChanged(item.window.frame.size, updated.frame.size) else { continue }
            var window = updated
            window.isOnCurrentDesktop = item.window.isOnCurrentDesktop
            window.locationLabel = item.window.locationLabel
            window.locationDisplayID = item.window.locationDisplayID
            window.locationSpaceID = item.window.locationSpaceID
            orderedItems[index].window = window
            changed = true
        }
        guard changed else { return }
        orderedItems.removeAll { !live.contains($0.key) }
        selectedIndex = remaining.index
        model.items = orderedItems
        model.selectedIndex = selectedIndex
        if state.overlayVisible {
            positionPanel()
            loadThumbnailsForVisiblePage()
        }
    }

    // MARK: - Hotkey events

    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .flagsChanged:
            return handleCommand(held: event.flags.contains(.maskCommand))
        case .keyDown:
            // 安全输入下系统会过滤真实 keyDown；模拟/异常事件也忽略，统一交给按键状态轮询。
            if IsSecureEventInputEnabled() { return false }
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if keyCode == 53 { return handleEscape() }
            if keyCode == 48 { return handleTabKey(event) }
            if state.sessionActive { return handleArrowKey(keyCode) }
            return false
        default:
            return false
        }
    }

    private func handleCommand(held: Bool) -> Bool {
        if held {
            if !state.commandHeld {
                _ = state.handle(.commandDown)
                if let front = NSWorkspace.shared.frontmostApplication, focusObserver.latest?.pid != front.processIdentifier {
                    focusObserver.scheduleRead(front.processIdentifier, activation: false)
                }
            }
            return false
        }
        if screenSharingBypass {
            screenSharingBypass = false
            state.end()
            return false
        }
        let outcome = state.handle(.commandUp)
        if outcome == .activate {
            finish(activate: true)
            return true
        }
        return false
    }

    private func handleTabKey(_ event: CGEvent) -> Bool {
        let flags = event.flags
        guard flags.contains(.maskCommand),
              !flags.contains(.maskAlternate),
              !flags.contains(.maskControl) else { return false }
        guard !screenSharingBypass else { return false }
        let front = NSWorkspace.shared.frontmostApplication
        let focus = focusObserver.latest.flatMap { $0.pid == front?.processIdentifier ? $0 : nil }
        if !state.sessionActive, ScreenSharingGuard.shouldBypass(bundleID: front?.bundleIdentifier, fullscreen: focus?.fullscreen) {
            screenSharingBypass = true
            if let front { focusObserver.scheduleRead(front.processIdentifier, activation: false) }
            return false
        }
        let reverse = flags.contains(.maskShift)
        switch state.handle(.tabDown(reverse: reverse)) {
        case .beginSession:
            refreshTask?.cancel()
            rebuildSessionCandidates()
            beginSession(reverse: reverse, current: focus?.key)
            return true
        case .cycle:
            cycleSelection(reverse: reverse)
            return true
        default:
            return false
        }
    }

    private func handleEscape() -> Bool {
        guard state.sessionActive else { return false }
        if state.handle(.escape) == .cancel {
            cancelSession()
            return true
        }
        return false
    }

    // MARK: - Session

    private func beginSession(reverse: Bool, current: WindowKey?) {
        onWillBeginSession?()
        selectedIndex = initialSelection(reverse: reverse, current: current)
        if let screen = sessionScreen {
            // 缩略图网格：按屏幕可用区域重算容量与比例，排布算法见 SwitcherGridLayout。
            model.layout = model.layout.fitting(visibleFrame: screen.visibleFrame)
            pageSize = model.layout.pageSize
        }
        model.reset()
        model.pageSize = pageSize
        model.displayMode = preferences.switcherDisplayMode
        model.maxListHeight = max(160, (sessionScreen?.visibleFrame.height ?? 600) - 80)
        model.thumbnailsDisabled = !preferences.switcherShowsThumbnails
        model.showsThumbnails = preferences.switcherDisplayMode == .preview &&
            preferences.switcherShowsThumbnails && permissions.screenCapture
        model.items = orderedItems
        model.selectedIndex = selectedIndex
        scheduleOverlayTimer()
        startSecureKeyPollingIfNeeded()
        if ProcessInfo.processInfo.systemUptime - lastRefreshAt > 0.8 {
            scheduleRefresh(after: 0)
        }
    }

    /// 按当前桌面快照重建会话候选；是否为空由调用方按 `orderedItems` 判断。
    private func rebuildSessionCandidates() {
        candidates.refreshForSession(preferences: preferences, capture: capture)
        sessionScreen = currentScreen()
        orderedItems = orderedCandidates()
    }

    /// 按当前偏好、屏幕与待激活目标，把最新候选排成有序列表。
    private func orderedCandidates() -> [SwitcherWindow] {
        candidates.ordered(displayID: sessionScreen?.dockDisplayID,
                           otherDisplays: preferences.switcherShowsOtherDisplays,
                           otherDesktops: preferences.switcherShowsOtherDesktops,
                           pending: activator.target)
    }

    /// 空会话（显示空卡片）刷新后：出现候选就填入面板并刷新位置与缩略图，仍为空则保持空卡片。
    private func refillEmptySession() {
        orderedItems = orderedCandidates()
        selectedIndex = 0
        model.items = orderedItems
        model.selectedIndex = selectedIndex
        guard state.overlayVisible, !orderedItems.isEmpty else { return }
        positionPanel()
        loadThumbnailsForVisiblePage()
    }

    /// 浮层显示前与当前桌面做最后一次对齐；显示后不再因桌面变化替换列表。
    private func syncSessionToCurrentDesktop() {
        guard state.sessionActive, !model.isOperating else { return }
        refreshTask?.cancel()
        let previous = orderedItems.map(\.key)
        rebuildSessionCandidates()
        guard !orderedItems.isEmpty, orderedItems.map(\.key) != previous else { return }
        let live = Set(orderedItems.map(\.key))
        selectedIndex = WindowHistory.survivingSelection(previous, selected: selectedIndex, live: live)?.index ?? 0
        model.items = orderedItems
        model.selectedIndex = selectedIndex
        if state.overlayVisible {
            positionPanel()
            loadThumbnailsForVisiblePage()
        }
    }

    private func initialSelection(reverse: Bool, current: WindowKey?) -> Int {
        let ids = orderedItems.map(\.key)
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let resolved = WindowHistory.switchingCurrent(ids, pending: activator.target, focused: current,
                                                      history: candidates.history.current) { key in
            orderedItems.first(where: { $0.key == key })?.pid == front && front != nil
        }
        let index = WindowHistory.initialIndex(ids, current: resolved, reverse: reverse)
        logger.debug("switcher-start candidates=\(ids.count, privacy: .public) focusKnown=\(current != nil, privacy: .public) pending=\(self.activator.target != nil, privacy: .public) selectedIndex=\(index, privacy: .public)")
        return index
    }

    private func scheduleOverlayTimer() {
        overlayTimer?.invalidate()
        let timer = Timer(timeInterval: 0.18, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.overlayDelayElapsed() }
        }
        RunLoop.main.add(timer, forMode: .common)
        overlayTimer = timer
    }

    private func overlayDelayElapsed() {
        guard state.handle(.overlayDelayElapsed) == .showOverlay else { return }
        // 浮层出现前按最新桌面重算一次，避免用户先看到旧桌面列表再突然跳变。
        syncSessionToCurrentDesktop()
        showOverlay()
    }

    private func showOverlay() {
        guard state.sessionActive, state.overlayVisible else { return }
        model.items = orderedItems
        model.selectedIndex = selectedIndex
        model.displayMode = preferences.switcherDisplayMode
        model.maxListHeight = max(160, (sessionScreen?.visibleFrame.height ?? 600) - 80)
        model.thumbnailsDisabled = !preferences.switcherShowsThumbnails
        model.showsThumbnails = preferences.switcherDisplayMode == .preview &&
            preferences.switcherShowsThumbnails && permissions.screenCapture
        positionPanel()
        loadThumbnailsForVisiblePage()
        panel.orderFrontRegardless()
    }

    private func cycleSelection(reverse: Bool) {
        guard !orderedItems.isEmpty else { return }
        let count = orderedItems.count
        selectedIndex = reverse ? (selectedIndex - 1 + count) % count : (selectedIndex + 1) % count
        model.selectedIndex = selectedIndex
        if state.overlayVisible {
            positionPanel()
            loadThumbnailsForVisiblePage()
        }
    }

    /// 会话期间用方向键移动选中：列表只上下移动，缩略图网格左右线性移动、上下按均衡行结构移动。
    private func handleArrowKey(_ keyCode: Int64) -> Bool {
        if model.displayMode == .list {
            guard let delta = SwitcherNavigation.delta(for: keyCode, columns: model.layout.columns, isList: true) else { return false }
            moveSelection(by: delta)
            return true
        }
        guard let direction = SwitcherNavigation.gridDirection(for: keyCode) else { return false }
        if let target = SwitcherNavigation.gridTarget(from: selectedIndex, direction: direction, rows: model.gridRows) {
            select(target)
        }
        return true
    }

    private func moveSelection(by delta: Int) {
        guard delta != 0, !orderedItems.isEmpty else { return }
        select(SwitcherNavigation.movedIndex(from: selectedIndex, delta: delta, count: orderedItems.count))
    }

    private func select(_ target: Int) {
        guard orderedItems.indices.contains(target), target != selectedIndex else { return }
        selectedIndex = target
        model.selectedIndex = selectedIndex
        if state.overlayVisible {
            positionPanel()
            loadThumbnailsForVisiblePage()
        }
    }

    private func finish(activate: Bool) {
        overlayTimer?.invalidate()
        overlayTimer = nil
        stopSecureKeyPolling()
        thumbnails.cancel()
        actionTask?.cancel()
        actionTask = nil
        needsCandidateSync = false
        panel?.orderOut(nil)
        let target: SwitcherWindow? = activate && orderedItems.indices.contains(selectedIndex) ? orderedItems[selectedIndex] : nil
        model.reset()
        orderedItems = []
        sessionScreen = nil
        selectedIndex = 0
        if let target {
            focusObserver.invalidateReads()
            activator.activate(target)
        }
    }

    private func cancelSession() {
        state.end()
        finish(activate: false)
        activator.cancel()
    }

    // MARK: - Secure input key polling

    /// 安全输入（密码框聚焦）下系统过滤 CGEventTap 的 keyDown，但按键状态仍可查询。
    /// 切换器显示期间按 20ms 轮询方向键 / Esc，实现与普通输入一致的方向键导航与取消。
    private func startSecureKeyPollingIfNeeded() {
        guard IsSecureEventInputEnabled(), secureKeyTimer == nil else { return }
        secureKeyWasDown.removeAll()
        secureKeyRepeatAt.removeAll()
        let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollSecureKeys() }
        }
        RunLoop.main.add(timer, forMode: .common)
        secureKeyTimer = timer
    }

    private func stopSecureKeyPolling() {
        secureKeyTimer?.invalidate()
        secureKeyTimer = nil
        secureKeyWasDown.removeAll()
        secureKeyRepeatAt.removeAll()
    }

    private func pollSecureKeys() {
        guard state.sessionActive else { stopSecureKeyPolling(); return }
        // 安全输入关闭后 CGEventTap 恢复接收 keyDown，轮询退出避免一次按键处理两次。
        guard IsSecureEventInputEnabled() else { stopSecureKeyPolling(); return }
        let now = ProcessInfo.processInfo.systemUptime
        for key in Self.securePolledKeys {
            guard state.sessionActive else { break }
            let down = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(key))
            let wasDown = secureKeyWasDown[key] ?? false
            if down {
                if !wasDown {
                    secureKeyWasDown[key] = true
                    secureKeyRepeatAt[key] = now + 0.32
                    handlePolledKey(key)
                } else if let next = secureKeyRepeatAt[key], now >= next {
                    secureKeyRepeatAt[key] = now + 0.11
                    handlePolledKey(key)
                }
            } else {
                secureKeyWasDown[key] = false
                secureKeyRepeatAt[key] = nil
            }
        }
    }

    private func handlePolledKey(_ key: Int64) {
        if key == 53 {
            _ = handleEscape()
        } else {
            _ = handleArrowKey(key)
        }
    }

    private func cancelSessionFromSystem() {
        guard state.sessionActive || panel?.isVisible == true else { return }
        cancelSession()
    }

    // MARK: - Card actions

    /// 缩略图卡片的最小化 / 关闭按钮：动作完成后再更新列表，关闭时轮询确认窗口确实消失。
    private func perform(_ action: WindowCardActionRunner.Action, item: SwitcherWindow) {
        guard state.sessionActive, !model.isOperating else { return }
        model.isOperating = true
        actionTask?.cancel()
        let intent = catalog.navigation.begin()
        actionTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled, state.sessionActive {
                    model.isOperating = false
                    model.closingWindowIDs.remove(item.id)
                    if needsCandidateSync {
                        needsCandidateSync = false
                        reconcileSessionCandidates()
                    }
                }
            }
            if action == .close { model.closingWindowIDs.insert(item.id) }
            do {
                let outcome = try await WindowCardActionRunner.run(action, window: item.window, application: item.application,
                                                                   catalog: catalog, intent: intent)
                guard !Task.isCancelled, state.sessionActive else { return }
                switch outcome {
                case .minimized(let wasMinimized):
                    // 恢复最小化窗口后面板里不该继续留着它，直接结束本次切换器会话。
                    if wasMinimized {
                        cancelSession()
                    } else {
                        removeItem(item)
                    }
                case .closed:
                    removeItem(item)
                case .closeTimedOut:
                    logger.error("close confirmation timeout pid=\(item.pid, privacy: .public)")
                }
            } catch is CancellationError {
                return
            } catch {
                logger.error("window action failed pid=\(item.pid, privacy: .public)")
            }
        }
    }

    /// 动作完成后从切换器列表移除条目；列表为空时直接结束本次切换器会话。
    private func removeItem(_ item: SwitcherWindow) {
        guard let index = orderedItems.firstIndex(where: { $0.id == item.id }) else { return }
        orderedItems.remove(at: index)
        model.items = orderedItems
        guard !orderedItems.isEmpty else {
            cancelSession()
            return
        }
        selectedIndex = min(selectedIndex, orderedItems.count - 1)
        model.selectedIndex = selectedIndex
        positionPanel()
        loadThumbnailsForVisiblePage()
    }

    private func selectFromMouse(_ index: Int) {
        guard state.sessionActive, orderedItems.indices.contains(index) else { return }
        selectedIndex = index
        model.selectedIndex = index
        state.end()
        finish(activate: true)
    }

    // MARK: - Panel

    private func configurePanel() {
        let panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = DockHoverLanguage.text("DockHover Window Switcher")
        panel.identifier = NSUserInterfaceItemIdentifier("DockHoverSwitcher")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let host = FirstMouseHostingView(rootView: SwitcherView(model: model, providers: providers, onSelect: { [weak self] index in
            self?.selectFromMouse(index)
        }))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        model.minimizeWindow = { [weak self] item in self?.perform(.minimize, item: item) }
        model.closeWindow = { [weak self] item in self?.perform(.close, item: item) }
    }

    private func currentScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func positionPanel() {
        guard let screen = sessionScreen ?? currentScreen() else { return }
        let size = model.panelSize
        let visible = screen.visibleFrame
        let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                           width: size.width, height: size.height)
        panel.setFrame(frame, display: true)
    }

    private func loadThumbnailsForVisiblePage() {
        thumbnails.loadVisiblePage()
    }
}
