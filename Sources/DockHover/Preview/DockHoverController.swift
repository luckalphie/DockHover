import AppKit
import Combine
import ScreenCaptureKit
import SwiftUI
import os

/// 系统切换台前调度时窗口列表会短暂抖动，等关闭状态稳定后只恢复一次。
struct StageManagerTransition {
    private(set) var enabled = false
    private var recoveryAt: TimeInterval?

    static func read() -> Bool? {
        var valid = DarwinBoolean(false)
        let value = CFPreferencesGetAppBooleanValue("GloballyEnabled" as CFString, "com.apple.WindowManager" as CFString, &valid)
        return valid.boolValue ? value : nil
    }

    mutating func observe(_ value: Bool?, now: TimeInterval) {
        guard let value, value != enabled else { return }
        enabled = value
        recoveryAt = value ? nil : now + ThumbnailRefreshPolicy.stageSettle
    }

    mutating func takeRecovery(now: TimeInterval) -> Bool {
        guard let recoveryAt, now >= recoveryAt else { return false }
        self.recoveryAt = nil
        return true
    }
}

@MainActor
final class DockHoverController {
    let model = PreviewModel()
    private let preferences: AppPreferences
    let permissions: PermissionStore
    private let dock = DockObserver()
    private let providers: AppProviderRegistry
    let catalog: WindowCatalog
    let capture: WindowCapture
    let foregroundCache: ForegroundPreviewCache
    private lazy var thumbnailKeeper = ThumbnailKeeper(store: foregroundCache.thumbnailStore, capture: capture,
                                                       catalog: catalog) { [weak self] app in
        guard let self else { return false }
        return self.backgroundCacheEnabled && !self.preferences.isExcluded(app.bundleIdentifier)
    }
    private let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "Preview")
    private var panel: OverlayPanel!
    private var timer: Timer?
    private var target: DockTarget?
    private(set) var windowOwner: WindowOwner?
    private var subscriptions = Set<AnyCancellable>()
    private var lastPoint: CGPoint?
    private var lastDockTarget: DockTarget?
    private var nextHitTest: TimeInterval = 0
    private var nextRefresh: TimeInterval = 0
    private lazy var previewObserver = WindowFocusObserver { [weak self] _ in self?.foregroundChanged() }
    var onPrivacyReset: (() -> Void)?
    var recoveryCandidates: (() -> [ThumbnailStore.Request])?
    var onStageManagerRecovery: (() -> Void)?
    private var stageManager = StageManagerTransition()
    private var nextStageCheck: TimeInterval = 0
    var previewSession = PreviewSession()
    var session: UUID { previewSession.id }
    private var hover = HoverIntent()
    private var eventMonitors: [Any] = []
    /// 为显示其它图标预览而合成 Esc 关闭 Dock 菜单后，等菜单真正消失再显示预览。
    private var menuDismissGateUntil: TimeInterval = 0
    /// 合成 Esc 自身也会触发全局键盘监听，在此时刻前忽略这次 Esc，避免误收起未显示的预览。
    private var ignoreSyntheticEscapeUntil: TimeInterval = 0
    private var suspension = SessionSuspension()
    private var suspended: Bool { suspension.isSuspended }
    private var observation = ForegroundObservation()
    private var mouseDownPoint: CGPoint?
    private var messageExpiresAt: TimeInterval = 0
    var openSettings: (() -> Void)?
    var switcherFocus: (() -> (pid_t, WindowKey)?)?
    private func markFocusedPreviewChanged() {
        guard !suspended, target == nil, isSwitcherActive?() != true else { return }
        if let (pid, key) = switcherFocus?() {
            foregroundCache.thumbnailStore.markChanged(key, pid: pid)
        } else if let focus = previewObserver.latest {
            foregroundCache.thumbnailStore.markChanged(focus.key, pid: focus.pid)
        }
    }
    var isSwitcherActive: (() -> Bool)?

    init(preferences: AppPreferences, permissions: PermissionStore, providers: AppProviderRegistry) {
        self.providers = providers
        // Core 不直接操作 NSApp：跨桌面激活时「让本应用成为前台」的能力由预览层注入。
        let catalog = WindowCatalog(ownApplicationActivator: {
            NSApp.activate(ignoringOtherApps: true)
            return true
        })
        let capture = WindowCapture()
        self.catalog = catalog
        self.capture = capture
        self.foregroundCache = ForegroundPreviewCache(catalog: catalog, capture: capture)
        self.preferences = preferences
        self.permissions = permissions
        configurePanel()
        model.focusWindow = { [weak self] window in self?.perform(.focus, window: window) }
        model.closeWindow = { [weak self] window in self?.perform(.close, window: window) }
        model.minimizeWindow = { [weak self] window in self?.perform(.minimize, window: window) }
        model.openSettings = { [weak self] in self?.dismiss(suppress: true); self?.openSettings?() }
        model.changePage = { [weak self] delta in self?.changePage(by: delta) }
        model.orderChanged = { [weak self] in self?.windowOrderChanged() }
    }

    private func checkStageManager() {
        let now = ProcessInfo.processInfo.systemUptime
        stageManager.observe(StageManagerTransition.read(), now: now)
        foregroundCache.thumbnailStore.stageManagerEnabled = stageManager.enabled
        nextStageCheck = now + 2
    }

    private func recoverStageManagerPreviews() {
        checkStageManager()
        guard !stageManager.enabled else { return }
        let targets = foregroundCache.thumbnailStore.recoverAfterStageManager(candidates: recoveryCandidates?() ?? [])
        thumbnailKeeper.recover(targets)
        observation.requestCheck()
        if target != nil {
            // 更新会话 ID，避免取消的刷新任务清除新任务或关闭仍在展示的面板。
            previewSession.reset()
            nextRefresh = 0
        }
        onStageManagerRecovery?()
    }

    func start() {
        checkStageManager()
        preferences.$previewEnabled.combineLatest(preferences.$cacheForegroundPreviews, preferences.$excludedApplications)
            .dropFirst().sink { [weak self] _, _, _ in self?.resetCapture() }.store(in: &subscriptions)
        permissions.$screenCapture.combineLatest(permissions.$accessibility)
            .dropFirst().sink { [weak self] _, _ in self?.resetCapture() }.store(in: &subscriptions)
        preferences.$switcherEnabled.combineLatest(preferences.$switcherShowsThumbnails, preferences.$switcherDisplayMode)
            .dropFirst().sink { [weak self] _, _, _ in self?.resetCapture() }.store(in: &subscriptions)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(foregroundChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(windowsChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        previewObserver.onWindowsChanged = { [weak self] in self?.windowsChanged() }
        previewObserver.onWindowMutation = { [weak self] pid, mutation in
            self?.windowMutation(pid: pid, mutation: mutation)
        }
        timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .keyDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            Task { @MainActor in self?.handleGlobalEvent(event) }
        }) { eventMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if self.isSyntheticEscape(event) { return event }
                self.hover.endMenu()
                if event.keyCode == 53, self.panel.isVisible || self.target != nil {
                    self.dismiss(suppress: true)
                    return nil
                }
            } else if event.type == .rightMouseDown, self.panel.isVisible, !self.panel.frame.contains(NSEvent.mouseLocation) {
                self.rightClick(at: NSEvent.mouseLocation)
            }
            return event
        }) { eventMonitors.append(monitor) }
        SystemLifecycleObservers.register(target: self, willSleep: #selector(willSleep), didWake: #selector(didWake),
                                          screenChanged: #selector(screenChanged), menuOpened: #selector(menuOpened),
                                          menuClosed: #selector(menuClosed))
        // 应用退出清理统一由此处负责：共享缩略图缓存 + AX 已验证缓存。
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(applicationTerminated(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    func stop() {
        timer?.invalidate()
        subscriptions.removeAll()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        resetCapture()
        eventMonitors.forEach(NSEvent.removeMonitor)
        eventMonitors = []
        dismiss()
    }

    private func resetCapture() {
        catalog.navigation.begin()
        previewObserver.stop()
        thumbnailKeeper.reset()
        foregroundCache.setEnabled(false)
        foregroundCache.clear()
        observation = ForegroundObservation()
        mouseDownPoint = nil
        lastPoint = nil
        lastDockTarget = nil
        dismiss()
        hover.reset()
        onPrivacyReset?()
    }

    @objc func foregroundChanged() {
        if backgroundCacheEnabled {
            foregroundCache.suspendObservation()
            observation.schedule(at: ProcessInfo.processInfo.systemUptime, activation: true)
        }
        nextHitTest = 0
    }

    @objc func windowsChanged() {
        nextStageCheck = 0
        nextHitTest = 0
        if target != nil { nextRefresh = min(nextRefresh, ProcessInfo.processInfo.systemUptime + 0.15) }
    }

    /// 窗口创建 / 销毁 / 尺寸变化（按应用）转发给常驻缩略图维护，后台补抓新窗口和变尺寸窗口。
    func windowMutation(pid: pid_t, mutation: WindowFocusObserver.Mutation) {
        thumbnailKeeper.windowMutation(pid: pid, mutation: mutation)
    }

    private func configurePanel() {
        panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = DockHoverLanguage.text("DockHover Window Preview")
        panel.identifier = NSUserInterfaceItemIdentifier("DockHoverPreview")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.acceptsMouseMovedEvents = true
        let host = FirstMouseHostingView(rootView: PreviewView(model: model, providers: providers))
        host.sizingOptions = []
        panel.contentView = host
    }

    private var backgroundCacheEnabled: Bool {
        ThumbnailKeeper.allowsCaching(suspended: suspended, preview: preferences.previewEnabled,
                                      caching: preferences.cacheForegroundPreviews,
                                      accessibility: permissions.accessibility, recording: permissions.screenCapture)
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        // 轻量错误提示到时自动消失，无需等待下一次刷新。
        if model.message != nil, now >= messageExpiresAt { model.message = nil }
        // 复用现有悬停时钟，低频核对开关，不定时抓图。
        if !suspended, now >= nextStageCheck { checkStageManager() }
        if !suspended, !model.isOperating, stageManager.takeRecovery(now: now) {
            recoverStageManagerPreviews()
        }
        let switcherActive = isSwitcherActive?() ?? false
        pauseBackground(target != nil || switcherActive)
        let cacheEnabled = backgroundCacheEnabled
        foregroundCache.setEnabled(cacheEnabled)
        if cacheEnabled, target == nil, !switcherActive, !ThumbnailKeeper.isThrottled, let eventAt = observation.takeIfDue(now: now, busy: foregroundCache.pendingEvent != nil) {
            if !preferences.switcherEnabled {
                if let front = NSWorkspace.shared.frontmostApplication, !preferences.isExcluded(front.bundleIdentifier) {
                    previewObserver.watchOnly(front)
                } else {
                    previewObserver.stop()
                }
            }
            foregroundCache.observe(eventAt: eventAt, activation: observation.activation) { [preferences] in preferences.isExcluded($0) }
        }
        guard !suspended, !switcherActive, preferences.previewEnabled, permissions.accessibility else {
            if target != nil { dismiss() }
            hover.reset()
            return
        }
        if let target, now >= nextRefresh, previewSession.refreshTask == nil {
            startRefreshing(target.application)
        }
        if panel.isVisible, permissions.screenCapture, !model.requiresScreenPermission, previewSession.refreshTask == nil, previewSession.pageTask == nil, !model.isOperating,
           model.visibleWindows.contains(where: { previewSession.schedule.shouldCapture($0.id, minimized: $0.isMinimized, now: now) }) {
            loadVisiblePage()
        }
        let point = NSEvent.mouseLocation
        if hover.suppressedUntilExit {
            // 操作完成后指针离开触发位置超过阈值才解除抑制；
            // 解除后需重新计满 hoverDelay 才会弹出，避免在点击位置原地重弹。
            hover.updateSuppression(at: point, now: now)
        }
        if panel.isVisible, let target,
           panel.frame.contains(point) || PreviewGeometry.inTransit(point, anchor: target.anchor, panel: panel.frame, edge: target.edge) {
            hover.update(candidate: nil, insidePanel: true, now: now)
            return
        }
        if point != lastPoint || now >= nextHitTest {
            lastPoint = point
            nextHitTest = now + (hover.candidate == nil ? 1 : 0.6)
            lastDockTarget = dock.target(at: point, now: now)
        }
        let eligible = lastDockTarget.flatMap { preferences.isExcluded($0.application.bundleIdentifier) ? nil : $0 }
        hover.update(candidate: eligible?.pid, insidePanel: false, now: now)
        if let eligible {
            if eligible.pid == target?.pid {
                if target?.anchor != eligible.anchor || target?.displayID != eligible.displayID {
                    target = eligible
                    if panel.isVisible { positionPanel() }
                    windowsChanged()
                }
            } else if hover.isReady(now: now, delay: panel.isVisible ? 0.1 : preferences.hoverDelay) {
                if hover.menuOpen {
                    // 被右键的图标已由 HoverIntent 拦下；走到这里说明指针在别的图标上，
                    // 先关掉 Dock 右键菜单，下一次 tick 确认菜单消失后再显示预览。
                    dismissMenuForPreview(now: now)
                } else if now >= menuDismissGateUntil {
                    beginPreview(for: eligible)
                }
            }
        } else if target != nil && hover.shouldDismiss(now: now) {
            dismiss()
        }
    }

    private func beginPreview(for target: DockTarget) {
        checkStageManager()
        dismiss()
        self.target = target
        let owner = providers.owner(for: target.application)
        windowOwner = owner
        pauseBackground(true)
        model.applicationName = target.application.localizedName ?? DockHoverLanguage.text("Application")
        model.applicationBundleID = target.application.bundleIdentifier
        model.applicationIcon = target.application.icon
        let availableWidth = target.screenFrame.width - 2 * (PreviewGeometry.margin + PreviewGeometry.inset)
        model.cardWidth = min(preferences.cardWidth, max(120, availableWidth))
        model.pageSize = PreviewGeometry.columns(screenWidth: target.screenFrame.width, cardWidth: model.cardWidth)
        if !preferences.switcherEnabled { previewObserver.watchOnly(owner.application) }
        startRefreshing(target.application)
    }

    /// 拖拽排序后面板宽度不变，但页面内容可能变化，重新定位并刷新可见页。
    private func windowOrderChanged() {
        guard target != nil else { return }
        positionPanel()
        loadVisiblePage()
    }

    private func changePage(by delta: Int) {
        guard target != nil, !model.isOperating, (0..<model.pageCount).contains(model.page + delta) else { return }
        previewSession.pageTask?.cancel()
        previewSession.pageTask = nil
        model.page += delta
        positionPanel()
        loadVisiblePage()
    }

    private func startRefreshing(_ application: NSRunningApplication) {
        guard previewSession.refreshTask == nil, !model.isOperating else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= messageExpiresAt else { return }
        nextRefresh = now + 6
        let currentSession = session
        let owner = providers.owner(for: application)
        previewSession.refreshTask = Task { [weak self] in
            guard let self else { return }
            await refreshWindows(for: owner, session: currentSession)
            if session == currentSession { previewSession.refreshTask = nil }
        }
    }

    private func refreshWindows(for owner: WindowOwner, session currentSession: UUID) async {
        let application = owner.application
        guard session == currentSession, !Task.isCancelled, AXIsProcessTrusted(), !application.isTerminated else {
            if session == currentSession { dismiss(suppress: true) }
            return
        }
        let pid = application.processIdentifier
        let discovery = await catalog.windows(for: application, previous: model.windows)
        guard session == currentSession, !Task.isCancelled, !model.isOperating else { return }
        let locations = capture.loadSpaceWindowDescriptors(for: pid, targetDisplayID: target?.displayID)
            .filter { !discovery.rejected.contains(CGWindowID($0.id)) }
        let byID = Dictionary(locations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var descriptors = byID
        var unavailable = false
        if permissions.screenCapture {
            do {
                let shareable = try await capture.loadShareableWindows(for: pid)
                guard session == currentSession, !Task.isCancelled else { return }
                previewSession.sources.removeAll(keepingCapacity: true)
                for window in shareable where !discovery.rejected.contains(window.windowID) {
                    let id = Int(window.windowID)
                    previewSession.sources[window.windowID] = window
                    let location = byID[id]
                    let title = window.title.flatMap { $0.isEmpty ? nil : $0 } ?? location?.title ?? ""
                    descriptors[id] = WindowDescriptor(id: id, title: title, frame: window.frame, windowNumber: window.windowID,
                                                       ownerPID: pid, isOnScreen: window.isOnScreen,
                                                       isSignificant: window.frame.width >= 60 && window.frame.height >= 40,
                                                       locationLabel: location?.locationLabel, locationDisplayID: location?.locationDisplayID,
                                                       locationSpaceID: location?.locationSpaceID)
                }
            } catch {
                guard session == currentSession, !Task.isCancelled else { return }
                capture.logPreviewResult(for: application, stage: "windowList", result: "unavailable", error: error)
                unavailable = true
                previewSession.sources.removeAll()
                permissions.refresh()
            }
        }
        guard session == currentSession, !Task.isCancelled, !model.isOperating else { return }
        let all = descriptors.values.sorted { $0.id < $1.id }
        let previousStates = Dictionary(model.windows.map { ($0.id, $0.isOnCurrentDesktop) }, uniquingKeysWith: { _, last in last })
        let matched = WindowDiscovery.resolveNumbers(discovery.windows, from: all, previous: model.windows)
        var combined = WindowDiscovery.applyLocations(matched, descriptors: locations, previousDesktopStates: previousStates)
        if permissions.screenCapture {
            let recovered = await catalog.windowsOnOtherDesktops(for: pid, locations: locations, excluding: Set(combined.compactMap(\.windowNumber)))
            guard session == currentSession, !Task.isCancelled else { return }
            combined += recovered
            combined += WindowDiscovery.supplement(from: all, excluding: Set(combined.compactMap(\.windowNumber)),
                                                   allowedPIDs: [pid], previous: model.windows)
        }
        var scoped = combined.filter(owner.includes)
        // 跨桌面窗口来自截屏补窗时没有 AX element；从缓存或远程 token 扫描补回，
        // 之后的激活才能断言目标窗口（带动画切桌的关键）。
        scoped = await catalog.restoreElements(for: scoped, pid: pid)
        let grouped = await catalog.groupedWindows(WindowCatalog.orderedByCreation(scoped), for: application, locations: locations)
        guard session == currentSession, !Task.isCancelled, !model.isOperating else { return }
        // 仅前台 App 的焦点窗口算全局激活窗口；后台 App 在每个 Dock 悬停时都有自己的 AX 焦点窗口，不能都高亮。
        let focused = application.isActive ? await catalog.focusedWindow(for: application)?.0 : nil
        guard session == currentSession, !Task.isCancelled, !model.isOperating, !application.isTerminated else { return }
        model.requiresScreenPermission = !permissions.screenCapture
        model.captureSourceListUnavailable = unavailable
        model.focusedWindowNumber = PreviewModel.globalActiveWindowNumber(applicationIsActive: application.isActive,
                                                                         focused: focused)
        let previousSizes = Dictionary(model.windows.map { ($0.id, $0.frame.size) }, uniquingKeysWith: { _, last in last })
        model.windows = grouped
        model.applySavedOrder()
        model.page = min(model.page, model.pageCount - 1)
        model.message = nil
        let live = Set(grouped.map(\.id))
        previewSession.schedule.retain(Set(grouped.filter { !$0.isMinimized && !ThumbnailStore.sizeChanged(previousSizes[$0.id], $0.frame.size) }.map(\.id)))
        model.thumbnails = model.thumbnails.filter { live.contains($0.key) }
        guard !grouped.isEmpty else { panel.orderOut(nil); return }
        positionPanel()
        loadVisiblePage()
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func positionPanel() {
        guard let target else { return }
        let frame = PreviewGeometry.panelFrame(size: model.panelSize, anchor: target.anchor, edge: target.edge, screen: target.screenFrame)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    private func pauseBackground(_ paused: Bool) {
        let store = foregroundCache.thumbnailStore
        guard paused != store.backgroundPaused else { return }
        store.backgroundPaused = paused
        thumbnailKeeper.pause(paused)
        if paused {
            if let event = foregroundCache.pendingEvent, event.time > 0 {
                observation.schedule(at: event.time, activation: event.activation)
            } else { observation.requestCheck() }
            foregroundCache.suspendObservation()
        }
    }

    func switcherWillBegin() {
        checkStageManager()
        catalog.navigation.begin()
        pauseBackground(true)
        dismiss(suppress: true)
    }

    func dismiss(suppress: Bool = false) {
        if suppress { hover.suppressUntilExit() }
        guard target != nil || panel.isVisible else { return }
        previewSession.reset()
        previewObserver.stop()
        observation.requestCheck()
        target = nil
        windowOwner = nil
        messageExpiresAt = 0
        panel.orderOut(nil)
        model.reset()
    }

    private enum Action { case focus, close, minimize }

    /// 关闭窗口后轮询确认窗口是否真的消失：消失了就从预览列表移除该卡片，
    /// 保留其余卡片；若窗口仍在（如弹出了未保存提示）则保留卡片并报告错误。
    private func closeAndConfirm(window: AccessibleWindow, application: NSRunningApplication,
                                 session actionSession: UUID, intent: UUID) async throws {
        // 进入关闭中状态：卡片立即显示 loading，直到确认窗口消失。
        model.closingWindowIDs.insert(window.id)
        defer { model.closingWindowIDs.remove(window.id) }
        let outcome = try await WindowCardActionRunner.run(.close, window: window, application: application,
                                                           catalog: catalog, intent: intent)
        guard session == actionSession, !Task.isCancelled else { return }
        switch outcome {
        case .closed:
            removeClosedCard(window)
        case .closeTimedOut:
            // 超时窗口仍在：报告失败，保留卡片。
            model.isOperating = false
            model.message = WindowActionError.failed.errorDescription ?? ""
            messageExpiresAt = ProcessInfo.processInfo.systemUptime + 4
            logger.error("close confirmation timeout pid=\(application.processIdentifier, privacy: .public)")
        case .minimized:
            break
        }
    }

    /// 从预览列表移除已关闭的窗口卡片，并重新计算面板尺寸。
    private func removeClosedCard(_ window: AccessibleWindow) {
        guard model.windows.contains(where: { $0.id == window.id }) else { return }
        model.windows.removeAll { $0.id == window.id }
        model.thumbnails.removeValue(forKey: window.id)
        model.page = min(model.page, model.pageCount - 1)
        model.isOperating = false
        if model.windows.isEmpty {
            dismiss(suppress: true)
        } else {
            positionPanel()
            loadVisiblePage()
        }
    }

    /// 结束本次预览交互：在指针当前位置开启悬停抑制并关闭面板。
    private func endPreviewInteraction() {
        hover.suppressAllUntilExit(at: NSEvent.mouseLocation)
        dismiss(suppress: true)
    }

    private func perform(_ action: Action, window: AccessibleWindow) {
        guard !model.isOperating, let application = windowOwner?.application else { return }
        model.isOperating = true
        let intent = catalog.navigation.begin()
        let actionSession = session
        if action == .focus {
            // 面板是 canJoinAllSpaces 的：等 focus 完成再关，切换动画期间面板会跟着旧桌面滑走、
            // 又在新桌面原位出现一下再消失。点击卡片时立即关面板并抑制悬停。
            endPreviewInteraction()
        }
        Task {
            do {
                switch action {
                case .focus:
                    try await catalog.focus(window, application: application, intent: intent)
                case .close:
                    try await closeAndConfirm(window: window, application: application, session: actionSession, intent: intent)
                    return
                case .minimize:
                    _ = try await WindowCardActionRunner.run(.minimize, window: window, application: application,
                                                             catalog: catalog, intent: intent)
                    guard session == actionSession else { return }
                    endPreviewInteraction()
                }
            } catch is CancellationError {
                if action != .focus, session == actionSession {
                    endPreviewInteraction()
                }
            } catch {
                guard session == actionSession else { return }
                model.isOperating = false
                model.message = error.localizedDescription
                messageExpiresAt = ProcessInfo.processInfo.systemUptime + 4
                logger.error("window action failed pid=\(application.processIdentifier, privacy: .public)")
            }
        }
    }

    @objc private func applicationTerminated(_ notification: Notification) {
        if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
            if target?.pid == app.processIdentifier || windowOwner?.application.processIdentifier == app.processIdentifier {
                dismiss()
            }
            lastPoint = nil
            foregroundCache.removeWindows(for: app.processIdentifier)
            Task { await catalog.forgetApplication(app.processIdentifier) }
        }
    }
    @objc private func willSleep(_ notification: Notification) {
        suspension.suspend(notification.name)
        catalog.navigation.begin()
        hover.endMenu()
        resetCapture()
    }

    @objc private func didWake(_ notification: Notification) {
        suspension.resume(notification.name)
        guard !suspended else { return }
        permissions.refresh()
        lastPoint = nil
        hover.endMenu()
        hover.reset()
    }

    @objc private func screenChanged() { lastPoint = nil; hover.endMenu(); dismiss(); hover.reset() }

    /// 系统级菜单开始跟踪（如 Dock 图标右键菜单）。此时预览可能尚未出现，也必须先冻结悬停，
    /// 否则悬停计时结束后浮层会盖到已经打开的菜单上。
    @objc private func menuOpened() {
        hover.beginMenu(owner: nil)
        dismiss()
    }

    @objc private func menuClosed() {
        hover.endMenu()
    }

    /// 全局事件只负责菜单生命周期与面板外点击；右键菜单由系统在 Dock 进程内跟踪，
    /// 不会发 NSMenu 通知，所以用鼠标 / 键盘事件来判断它何时打开、何时关闭。
    private func handleGlobalEvent(_ event: NSEvent) {
        let point = NSEvent.mouseLocation
        switch event.type {
        case .rightMouseDown:
            guard !(panel.isVisible && panel.frame.contains(point)) else { return }
            rightClick(at: point)
        case .leftMouseDown:
            hover.endMenu()
            if panel.isVisible, !panel.frame.contains(point) { dismiss(suppress: true) }
            mouseDownPoint = event.cgEvent?.location ?? point
        case .leftMouseUp:
            defer { mouseDownPoint = nil }
            let end = event.cgEvent?.location ?? point
            guard let start = mouseDownPoint, hypot(end.x - start.x, end.y - start.y) < 4 else { return }
            markFocusedPreviewChanged()
            if backgroundCacheEnabled {
                // 保留已排好的窗口刷新，后续点击由观察器合并。
                observation.schedule(at: ProcessInfo.processInfo.systemUptime)
            }
        case .keyDown:
            guard !isSyntheticEscape(event) else { return }
            // 只标记已有窗口，不读取输入内容，也不因键入直接截图。
            if event.keyCode != 48 && event.keyCode != 53 { markFocusedPreviewChanged() }
            hover.endMenu()
            if event.keyCode == 53 { dismiss(suppress: true) }
        default:
            break
        }
    }

    /// 只有落在 Dock 元素上的右键才会弹出 Dock 自己的菜单：记录被右键的图标（空白处为 nil），
    /// 该图标在菜单打开期间不弹预览；其他图标照常在就绪时先关闭菜单再预览。
    /// 桌面或其它应用里的右键不进入菜单状态，只收起预览（与原来一致）。
    private func rightClick(at point: CGPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        if let target = dock.target(at: point, now: now) {
            hover.beginMenu(owner: target.pid)
            dismiss()
        } else if dock.containsDockElement(at: point) {
            hover.beginMenu(owner: nil)
            dismiss()
        } else {
            dismiss(suppress: true)
        }
    }

    /// 为预览另一个图标而关闭 Dock 右键菜单：Dock 菜单在 Dock 进程内跟踪，跨进程拿不到
    /// NSMenu 通知，只能合成一次 Esc 让它取消；随后留出短暂时间等菜单消失再显示预览。
    private func dismissMenuForPreview(now: TimeInterval) {
        hover.endMenu()
        menuDismissGateUntil = now + 0.08
        ignoreSyntheticEscapeUntil = now + 0.5
        let source = CGEventSource(stateID: .hidSystemState)
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)?.post(tap: .cghidEventTap)
    }

    private func isSyntheticEscape(_ event: NSEvent) -> Bool {
        event.keyCode == 53 && ProcessInfo.processInfo.systemUptime < ignoreSyntheticEscapeUntil
    }
}
