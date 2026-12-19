import AppKit
import Carbon.HIToolbox
import Combine
import ScreenCaptureKit
import SwiftUI
import os

/// 移植自 WindowSwitcher v1.1.0：每次切换独立确认，普通 AX 通知不能取消回读，
/// 只有新的切换或确认后的焦点可以结束请求。焦点事件驱动，不靠定时轮询猜测结果。
@MainActor
final class WindowActivationCoordinator {
    private let catalog: WindowCatalog
    private let onConfirmed: (WindowKey) -> Void
    private(set) var target: WindowKey?
    private var sourcePID: pid_t?
    private var targetPID: pid_t?
    private var generation = 0

    init(catalog: WindowCatalog, onConfirmed: @escaping (WindowKey) -> Void) {
        self.catalog = catalog
        self.onConfirmed = onConfirmed
    }

    func activate(_ item: SwitcherWindow) {
        let source = NSWorkspace.shared.frontmostApplication?.processIdentifier
        begin(item.key, pid: item.pid, source: source)
        Task { @MainActor [weak self] in
            guard !item.application.isTerminated else { return }
            _ = try? await self?.catalog.focus(item.window, application: item.application)
        }
        verify(generation, attempt: 0)
    }

    func begin(_ id: WindowKey, pid: pid_t?, source: pid_t?) {
        generation += 1
        target = id
        targetPID = pid
        sourcePID = source
    }

    /// 切换期间目标应用可能先返回旧窗口，来源应用也可能暂时仍在前台。
    /// 焦点事件只来自前台应用，observedPID 即该焦点所属进程。
    func observe(_ id: WindowKey, observedPID: pid_t? = nil, finalRead: Bool = false) {
        let observed = observedPID ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let target, target != id, !finalRead,
           targetPID.map({ $0 == observed }) == true || sourcePID.map({ $0 == observed }) == true {
            return
        }
        cancel()
        onConfirmed(id)
    }

    func cancel() {
        generation += 1
        target = nil
        targetPID = nil
        sourcePID = nil
    }

    private func verify(_ request: Int, attempt: Int) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            // 与 v1.1.0 一致：attempt 0 立即检查，其余固定间隔 0.1s，共 4 次。
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard request == self.generation else { return }
            let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            // 焦点读取放到后台，避免 AX 超时阻塞主线程。
            let result = await Task.detached(priority: .userInitiated) {
                frontPID.flatMap(WindowFocusObserver.focusedWindow)
            }.value
            guard request == self.generation else { return }
            if let result, frontPID == NSWorkspace.shared.frontmostApplication?.processIdentifier {
                self.observe(result, observedPID: frontPID, finalRead: attempt == 3)
            }
            guard self.target != nil else { return }
            if attempt < 3 {
                self.verify(request, attempt: attempt + 1)
            } else {
                self.cancel()
            }
        }
    }
}

@MainActor
final class SwitcherController {
    private let preferences: AppPreferences
    private let permissions: PermissionStore
    private let catalog: WindowCatalog
    private let capture: WindowCapture
    private let thumbnailStore: ThumbnailStore
    private let model = SwitcherModel()
    private let monitor = SwitcherHotkeyMonitor()
    private lazy var activator: WindowActivationCoordinator = WindowActivationCoordinator(catalog: catalog) { [weak self] key in
        self?.history.record(key)
    }
    private lazy var focusObserver: WindowFocusObserver = WindowFocusObserver { [weak self] key in
        self?.activator.observe(key)
    }
    private let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "Switcher")

    private var history = WindowHistory<WindowKey>()
    private var state = SwitcherState()
    private var panel: OverlayPanel!
    private var itemsByKey: [WindowKey: SwitcherWindow] = [:]
    private var orderedItems: [SwitcherWindow] = []
    private var selectedIndex = 0
    private var overlayTimer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var thumbnailTask: Task<Void, Never>?
    private var lastThumbnailKeys: [WindowKey] = []
    private var session = UUID()
    private var lastRefreshAt: TimeInterval = 0
    private var pageSize = 6
    private var sessionScreen: NSScreen?
    private var desktopFilter: DesktopWindowFilter?
    private var screenSharingBypass = false
    private var suspended = false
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
         catalog: WindowCatalog, capture: WindowCapture, thumbnailStore: ThumbnailStore) {
        self.preferences = preferences
        self.permissions = permissions
        self.catalog = catalog
        self.capture = capture
        self.thumbnailStore = thumbnailStore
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
            .combineLatest(preferences.$switcherShowsOtherDesktops, preferences.$excludedApplications)
            .dropFirst()
            .sink { [weak self] _, _, _ in
                Task { @MainActor in self?.scheduleRefresh(after: 0.05) }
            }
            .store(in: &cancellables)
        focusObserver.onWindowsChanged = { [weak self] in self?.scheduleRefresh(after: 0.08) }
        focusObserver.start()
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            focusObserver.scheduleRead(pid)
        }
        installObservers()
    }

    func stop() {
        monitor.uninstall()
        overlayTimer?.invalidate()
        overlayTimer = nil
        refreshTask?.cancel()
        refreshTask = nil
        thumbnailTask?.cancel()
        thumbnailTask = nil
        lastThumbnailKeys = []
        panel.orderOut(nil)
        cancellables.removeAll()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Monitoring

    private func updateMonitoring(enabled: Bool, trusted: Bool) {
        if enabled && trusted && !suspended {
            if !monitor.isInstalled {
                if monitor.install() {
                    logger.notice("switcher hotkey installed")
                } else {
                    logger.error("switcher hotkey tap unavailable")
                }
            }
            scheduleRefresh(after: 0.05)
        } else {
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

    @objc private func systemWillSuspend() {
        suspended = true
        cancelSessionFromSystem()
    }

    @objc private func systemDidWake() {
        suspended = false
        permissions.refresh()
        updateMonitoring(enabled: preferences.switcherEnabled, trusted: permissions.accessibility)
    }

    @objc private func screenChanged() {
        cancelSessionFromSystem()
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
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excluded = WindowFilter.excludedBundleIDs(from: preferences.excludedApplications)
        var snapshot = await SwitcherWindowEnumerator.enumerate(
            excludedPIDs: [ownPID],
            excludedBundleIDs: excluded
        )
        guard !Task.isCancelled else { return }
        let displayID = currentScreen()?.dockDisplayID
        desktopFilter = capture.desktopFilter(for: displayID,
                                              showsOtherDisplays: preferences.switcherShowsOtherDisplays,
                                              showsOtherDesktops: preferences.switcherShowsOtherDesktops)
        // AX 只返回当前桌面窗口。放开任一范围开关时，用 SkyLight 的 Space 描述补回
        // 其他桌面/显示器的窗口，让开关真正有候选可选；筛选规则仍由 desktopFilter 统一执行。
        if preferences.switcherShowsOtherDisplays || preferences.switcherShowsOtherDesktops {
            let descriptors = capture.allSpaceWindowDescriptors(targetDisplayID: displayID)
            let existing = Set(snapshot.items.compactMap(\.window.windowNumber))
            let extra = SwitcherWindowEnumerator.supplement(
                from: descriptors, excluding: existing,
                excludedPIDs: [ownPID], excludedBundleIDs: excluded
            )
            // SkyLight 补窗没有 AX element。若该窗口此前被 AX 枚举过（缓存命中），
            // 恢复 element 让激活走 AXRaise 路径，与预览跨桌面激活行为一致。
            var restored: [SwitcherWindow] = []
            for item in extra {
                let window = await catalog.restoreElement(for: item.window, pid: item.pid)
                restored.append(SwitcherWindow(key: item.key, window: window, application: item.application,
                                               appName: item.appName, icon: item.icon, title: item.title))
            }
            snapshot = SwitcherSnapshot(items: snapshot.items + restored)
        }
        // 窗口关闭后清掉对应截图，避免残留占用内存。
        thumbnailStore.removeClosedWindows()
        apply(snapshot)
    }

    private func apply(_ snapshot: SwitcherSnapshot) {
        let now = ProcessInfo.processInfo.systemUptime
        lastRefreshAt = now
        let items = snapshot.items.map(adjustDesktopState)
        let newByKey = Dictionary(items.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        itemsByKey = newByKey
        history.reconcile(items.map(\.key), at: now)
        let ordered = history.snapshot(visible: visibleKeys(), pending: activator.target).compactMap { newByKey[$0] }
        guard state.sessionActive else {
            orderedItems = ordered
            return
        }
        let selectedKey = orderedItems.indices.contains(selectedIndex) ? orderedItems[selectedIndex].key : nil
        orderedItems = ordered
        guard !ordered.isEmpty else {
            cancelSession()
            return
        }
        if let selectedKey, let index = ordered.firstIndex(where: { $0.key == selectedKey }) {
            selectedIndex = index
        } else {
            selectedIndex = min(max(0, selectedIndex), ordered.count - 1)
        }
        model.items = ordered
        model.selectedIndex = selectedIndex
        if state.overlayVisible {
            positionPanel()
            loadThumbnailsForVisiblePage()
        }
    }

    /// 切换器只展示当前桌面（当前显示器的当前 Space）的窗口；
    /// 窗口准入规则与预览一致，差别只在范围。
    private func visibleKeys() -> Set<WindowKey> {
        guard let filter = desktopFilter else { return Set(itemsByKey.keys) }
        return Set(itemsByKey.values.filter { filter.includes($0.window.windowNumber) }.map(\.key))
    }

    /// 给候选补上跨桌面标记，让激活统一走 WindowCatalog.focus 的跨 Space 路径。
    private func adjustDesktopState(_ item: SwitcherWindow) -> SwitcherWindow {
        guard let filter = desktopFilter, let number = item.window.windowNumber, filter.known.contains(number) else { return item }
        var window = item.window
        window.isOnCurrentDesktop = filter.isOnCurrentDesktop(number)
        return SwitcherWindow(key: item.key, window: window, application: item.application,
                              appName: item.appName, icon: item.icon, title: item.title)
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
            if !state.commandHeld { _ = state.handle(.commandDown) }
            return false
        }
        if screenSharingBypass {
            screenSharingBypass = false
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
        // 与 v1.1.0 一致：只在第一次 Tab 判断当前焦点窗口是否全屏，全屏时放行给系统。
        if screenSharingBypass { return false }
        if !state.sessionActive, ScreenSharingGuard.isFullscreen() {
            screenSharingBypass = true
            return false
        }
        let reverse = flags.contains(.maskShift)
        switch state.handle(.tabDown(reverse: reverse)) {
        case .beginSession:
            // 与 v1.1.0 一致：第一次 Tab 先读当前焦点并交给协调器确认，再冻结候选顺序。
            let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let current = pid.flatMap(WindowFocusObserver.focusedWindow)
            if let current { activator.observe(current, observedPID: pid) }
            guard !orderedItems.isEmpty else {
                state.end()
                scheduleRefresh(after: 0)
                return false
            }
            beginSession(reverse: reverse, current: current)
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
        session = UUID()
        // 第一次 Tab 才冻结候选顺序；用 pending 预排本次目标，不写入历史。
        orderedItems = history.snapshot(visible: visibleKeys(), pending: activator.target).compactMap { itemsByKey[$0] }
        if orderedItems.isEmpty { orderedItems = Array(itemsByKey.values) }
        selectedIndex = initialSelection(reverse: reverse, current: current)
        sessionScreen = currentScreen()
        if let screen = sessionScreen {
            // 缩略图网格：按屏幕可用宽高同时决定每行列数与可见行数，
            // 一页容量 = 列 × 行；空间不足时行数退化为 1，仍保留原单行行为。
            let grid = model.grid(for: screen.visibleFrame)
            pageSize = grid.pageSize
            model.columns = grid.columns
        }
        model.reset()
        // 先用跨会话缓存预填，面板一出现就有画面；过期条目由 loadThumbnails 后台刷新。
        model.thumbnails = thumbnailStore.seed(for: orderedItems.map { ($0.key, $0.pid) })
        lastThumbnailKeys = []
        model.pageSize = pageSize
        model.displayMode = preferences.switcherDisplayMode
        model.maxListHeight = max(160, (sessionScreen?.visibleFrame.height ?? 600) - 80)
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

    private func initialSelection(reverse: Bool, current: WindowKey?) -> Int {
        let ids = orderedItems.map(\.key)
        return WindowHistory.initialIndex(ids, current: activator.target ?? current ?? history.current, reverse: reverse)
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
        showOverlay()
    }

    private func showOverlay() {
        guard state.sessionActive, state.overlayVisible, !orderedItems.isEmpty else { return }
        model.items = orderedItems
        model.selectedIndex = selectedIndex
        model.displayMode = preferences.switcherDisplayMode
        model.maxListHeight = max(160, (sessionScreen?.visibleFrame.height ?? 600) - 80)
        model.showsThumbnails = preferences.switcherDisplayMode == .preview &&
            preferences.switcherShowsThumbnails && permissions.screenCapture
        positionPanel()
        panel.orderFrontRegardless()
        loadThumbnailsForVisiblePage()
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

    /// 会话期间用方向键移动选中：列表只上下移动，缩略图网格按行列移动。
    private func handleArrowKey(_ keyCode: Int64) -> Bool {
        guard let delta = SwitcherNavigation.delta(for: keyCode, columns: model.columns,
                                                  isList: model.displayMode == .list) else { return false }
        moveSelection(by: delta)
        return true
    }

    private func moveSelection(by delta: Int) {
        guard delta != 0, !orderedItems.isEmpty else { return }
        let target = SwitcherNavigation.movedIndex(from: selectedIndex, delta: delta, count: orderedItems.count)
        guard target != selectedIndex else { return }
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
        session = UUID()
        thumbnailTask?.cancel()
        thumbnailTask = nil
        panel?.orderOut(nil)
        let target: SwitcherWindow? = activate && orderedItems.indices.contains(selectedIndex) ? orderedItems[selectedIndex] : nil
        model.reset()
        lastThumbnailKeys = []
        if let target {
            focusObserver.invalidateReads()
            activator.activate(target)
        }
    }

    private func cancelSession() {
        state.end()
        overlayTimer?.invalidate()
        overlayTimer = nil
        stopSecureKeyPolling()
        session = UUID()
        thumbnailTask?.cancel()
        thumbnailTask = nil
        panel?.orderOut(nil)
        model.reset()
        lastThumbnailKeys = []
        activator.cancel()
        selectedIndex = 0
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
        let host = FirstMouseHostingView(rootView: SwitcherView(model: model, onSelect: { [weak self] index in
            self?.selectFromMouse(index)
        }))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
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

    // MARK: - Thumbnails

    private func loadThumbnailsForVisiblePage() {
        guard preferences.switcherDisplayMode == .preview,
              preferences.switcherShowsThumbnails, permissions.screenCapture else { return }
        let visible = model.visibleItems
        guard !visible.isEmpty else { return }
        let keys = visible.map(\.key)
        // 同一页的选中移动或重复刷新不重新调度，避免打断正在进行的截图。
        guard keys != lastThumbnailKeys else { return }
        lastThumbnailKeys = keys
        thumbnailTask?.cancel()
        thumbnailTask = nil

        let now = ProcessInfo.processInfo.systemUptime
        var pending: [SwitcherWindow] = []
        for item in visible {
            // 共享缓存（含预览侧写入）TTL 内直接复用，不重新截图。
            if let entry = thumbnailStore.entry(for: item.key, pid: item.pid) {
                model.thumbnails[item.key] = Thumbnail(image: entry.image, state: .cached)
                if thumbnailStore.isFresh(entry, now: now) { continue }
                // 过期缓存先显示旧图，同时在后台刷新。
                pending.append(item)
                continue
            }
            pending.append(item)
        }
        guard !pending.isEmpty else { return }
        let currentSession = session
        thumbnailTask = Task { [weak self] in
            guard let self else { return }
            var shareableByPID: [pid_t: [SCWindow]] = [:]
            for item in pending {
                guard !Task.isCancelled, self.session == currentSession, self.state.sessionActive else { return }
                let application = item.application
                guard !application.isTerminated else { continue }
                if shareableByPID[item.pid] == nil {
                    shareableByPID[item.pid] = (try? await self.capture.loadShareableWindows(for: item.pid)) ?? []
                }
                let windowNumber = Int(item.window.windowNumber ?? 0)
                let source = shareableByPID[item.pid]?.first { Int($0.windowID) == windowNumber }
                let cached = self.thumbnailStore.thumbnail(for: item.key, pid: item.pid)
                let thumbnail = await self.capture.capturePreview(item.window, source: source, cached: cached,
                                                                  catalog: self.catalog, application: application)
                guard !Task.isCancelled, self.session == currentSession, self.state.sessionActive else { return }
                if thumbnail.state == .permissionRequired {
                    self.permissions.refresh()
                    self.model.showsThumbnails = false
                    return
                }
                // 写入共享缓存，预览侧下次 hover 同一窗口可直接复用。
                if let image = thumbnail.image {
                    self.thumbnailStore.store(image: image, key: item.key, pid: item.pid,
                                              at: ProcessInfo.processInfo.systemUptime)
                }
                self.model.thumbnails[item.key] = thumbnail
            }
        }
    }
}
