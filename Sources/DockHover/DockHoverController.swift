import AppKit
import ScreenCaptureKit
import SwiftUI
import os

private final class PreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class PreviewHostingView: NSHostingView<PreviewView> {
    // 预览面板不激活 DockHover，首次点击应直接交给窗口卡片。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class DockHoverController {
    let model = PreviewModel()
    private let preferences: AppPreferences
    private let permissions: PermissionStore
    private let dock = DockObserver()
    private let catalog: WindowCatalog
    private let capture = WindowCapture()
    private let foregroundCache: ForegroundPreviewCache
    private let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "Preview")
    private var panel: PreviewPanel!
    private var timer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var target: DockTarget?
    private var session = UUID()
    private var hover = HoverIntent()
    private var eventMonitors: [Any] = []
    private var suspended = false
    private var nextObservationAt: TimeInterval = 0
    private var messageExpiresAt: TimeInterval = 0
    var openSettings: (() -> Void)?

    init(preferences: AppPreferences, permissions: PermissionStore) {
        let catalog = WindowCatalog()
        self.catalog = catalog
        self.foregroundCache = ForegroundPreviewCache(catalog: catalog)
        self.preferences = preferences
        self.permissions = permissions
        configurePanel()
        model.focusWindow = { [weak self] window in self?.perform(.focus, window: window) }
        model.closeWindow = { [weak self] window in self?.perform(.close, window: window) }
        model.minimizeWindow = { [weak self] window in self?.perform(.minimize, window: window) }
        model.openSettings = { [weak self] in self?.dismiss(suppress: true); self?.openSettings?() }
        model.changePage = { [weak self] delta in self?.changePage(by: delta) }
    }

    func start() {
        timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .keyDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            Task { @MainActor in
                guard let self, self.panel.isVisible else { return }
                if event.type == .keyDown {
                    if event.keyCode == 53 { self.dismiss(suppress: true) }
                } else if !self.panel.frame.contains(NSEvent.mouseLocation) {
                    self.dismiss(suppress: true)
                }
            }
        }) { eventMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if let self, self.panel.isVisible, event.type == .keyDown, event.keyCode == 53 {
                self.dismiss(suppress: true)
                return nil
            }
            return event
        }) { eventMonitors.append(monitor) }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(applicationTerminated(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        // 锁屏通知用于立即清理内存缩略图；不读取锁屏上的窗口内容。
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(willSleep), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(didWake), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuOpened), name: NSMenu.didBeginTrackingNotification, object: nil)
    }

    func stop() {
        timer?.invalidate()
        foregroundCache.setEnabled(false)
        eventMonitors.forEach(NSEvent.removeMonitor)
        eventMonitors = []
        dismiss()
    }

    private func configurePanel() {
        panel = PreviewPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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
        let host = PreviewHostingView(rootView: PreviewView(model: model))
        host.sizingOptions = []
        panel.contentView = host
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let cacheEnabled = !suspended && !preferences.isPaused && preferences.cacheForegroundPreviews &&
            permissions.accessibility && permissions.screenCapture
        foregroundCache.setEnabled(cacheEnabled)
        if cacheEnabled && target == nil && now >= nextObservationAt {
            nextObservationAt = now + 1
            foregroundCache.observe { [preferences] in preferences.isExcluded($0) }
        }
        guard !suspended, !preferences.isPaused, permissions.accessibility else {
            if target != nil { dismiss() }
            hover.reset()
            return
        }
        let point = NSEvent.mouseLocation
        if panel.isVisible, let target,
           panel.frame.contains(point) || PreviewGeometry.inTransit(point, anchor: target.anchor, panel: panel.frame, edge: target.edge) {
            hover.update(candidate: nil, insidePanel: true, now: now)
            return
        }
        let newTarget = dock.target(at: point, now: now)
        let eligible = newTarget.flatMap { preferences.isExcluded($0.application.bundleIdentifier) ? nil : $0 }
        hover.update(candidate: eligible?.pid, insidePanel: false, now: now)
        if let eligible {
            if eligible.pid == target?.pid {
                target = eligible
                if panel.isVisible { positionPanel() }
            } else if hover.isReady(now: now, delay: panel.isVisible ? 0.1 : preferences.hoverDelay) {
                beginPreview(for: eligible)
            }
        } else if target != nil && hover.shouldDismiss(now: now) {
            dismiss()
        }
    }

    private func beginPreview(for target: DockTarget) {
        dismiss()
        self.target = target
        foregroundCache.suspendObservation()
        model.applicationName = target.application.localizedName ?? DockHoverLanguage.text("Application")
        model.applicationIcon = target.application.icon
        let availableWidth = target.screenFrame.width - 2 * (PreviewGeometry.margin + PreviewGeometry.inset)
        model.cardWidth = min(preferences.cardWidth, max(120, availableWidth))
        model.pageSize = PreviewGeometry.columns(screenWidth: target.screenFrame.width, cardWidth: model.cardWidth)
        startRefreshing(target.application)
    }

    private func changePage(by delta: Int) {
        guard target != nil, !model.isOperating, (0..<model.pageCount).contains(model.page + delta) else { return }
        model.page += delta
        positionPanel()
    }

    private func startRefreshing(_ application: NSRunningApplication) {
        refreshTask?.cancel()
        let currentSession = session
        refreshTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled && self.session == currentSession {
                await self.refreshWindows(for: application, session: currentSession)
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
            }
        }
    }

    private func refreshWindows(for application: NSRunningApplication, session currentSession: UUID) async {
        guard session == currentSession, !Task.isCancelled, AXIsProcessTrusted(), !application.isTerminated else {
            if session == currentSession { dismiss(suppress: true) }
            return
        }
        guard !model.isOperating, ProcessInfo.processInfo.systemUptime >= messageExpiresAt else { return }
        do {
            let axWindows = await catalog.windows(for: application, previous: model.windows)
            guard session == currentSession, !Task.isCancelled, !model.isOperating else { return }

            let locationDescriptors = capture.loadSpaceWindowDescriptors(for: application.processIdentifier,
                                                                         targetDisplayID: target?.displayID)
            let locationByID = Dictionary(locationDescriptors.map { ($0.id, $0) }, uniquingKeysWith: { current, _ in current })
            let previousDesktopStates = Dictionary(model.windows.map { ($0.id, $0.isOnCurrentDesktop) },
                                                   uniquingKeysWith: { _, latest in latest })
            let locatedWindows = axWindows.map { window in
                var updated = window
                if let number = window.windowNumber, let location = locationByID[Int(number)] {
                    updated.locationLabel = location.locationLabel
                    updated.locationDisplayID = location.locationDisplayID
                    updated.locationSpaceID = location.locationSpaceID
                    updated.isOnCurrentDesktop = location.locationLabel == nil
                } else {
                    updated.isOnCurrentDesktop = previousDesktopStates[window.id] ?? true
                }
                return updated
            }
            model.requiresScreenPermission = !permissions.screenCapture

            guard permissions.screenCapture else {
                let grouped = await catalog.groupedWindows(locatedWindows, for: application, locations: locationDescriptors)
                guard session == currentSession, !Task.isCancelled else { return }
                model.windows = grouped
                model.page = min(model.page, model.pageCount - 1)
                model.message = nil
                guard !grouped.isEmpty else { panel.orderOut(nil); model.thumbnails = [:]; return }
                positionPanel()
                if !panel.isVisible { panel.orderFrontRegardless() }
                model.thumbnails = [:]
                return
            }

            let shareable: [SCWindow]
            do { shareable = try await capture.loadShareableWindows(for: application.processIdentifier) }
            catch {
                guard session == currentSession, !Task.isCancelled else { return }
                capture.logPreviewResult(for: application, stage: "windowList", result: "unavailable", error: error)
                permissions.refresh()
                let grouped = await catalog.groupedWindows(locatedWindows, for: application, locations: locationDescriptors)
                guard session == currentSession, !Task.isCancelled else { return }
                model.windows = grouped
                model.page = min(model.page, model.pageCount - 1)
                model.message = nil
                model.requiresScreenPermission = !permissions.screenCapture
                model.captureSourceListUnavailable = true
                if model.requiresScreenPermission { model.thumbnails = [:] }
                if grouped.isEmpty {
                    panel.orderOut(nil)
                } else {
                    positionPanel()
                    panel.orderFrontRegardless()
                }
                return
            }
            guard session == currentSession, !Task.isCancelled else { return }

            let scDescriptors = shareable.map { window in
                let location = locationByID[Int(window.windowID)]
                return WindowDescriptor(id: Int(window.windowID), title: window.title ?? "", frame: window.frame,
                                        isOnScreen: window.isOnScreen,
                                        isSignificant: window.frame.width >= 60 && window.frame.height >= 40,
                                        locationLabel: location?.locationLabel,
                                        locationDisplayID: location?.locationDisplayID,
                                        locationSpaceID: location?.locationSpaceID)
            }
            let captureDescriptors = Dictionary((scDescriptors + locationDescriptors).map { ($0.id, $0) },
                                               uniquingKeysWith: { current, _ in current }).values.sorted { $0.id < $1.id }
            // 系统截图表面不能直接生成卡片，只补回此前由 AX 确认的跨桌面窗口。
            let recovered = await catalog.windowsOnOtherDesktops(for: application.processIdentifier, locations: locationDescriptors,
                                                                 excluding: Set(locatedWindows.compactMap(\.windowNumber)))
            guard session == currentSession, !Task.isCancelled, !model.isOperating else { return }
            let knownNumbers = Set((locatedWindows + recovered).compactMap(\.windowNumber))
            let fallback = fallbackWindows(from: captureDescriptors, excluding: knownNumbers, previous: model.windows)
            if !fallback.isEmpty {
                logger.notice("preview fallback app=\(application.bundleIdentifier ?? "unknown", privacy: .public) pid=\(application.processIdentifier, privacy: .public) windows=\(fallback.count, privacy: .public)")
            }
            let combined = WindowCatalog.orderedByCreation(locatedWindows + recovered + fallback)
            let allWindows = await catalog.groupedWindows(combined, for: application, locations: locationDescriptors)
            guard session == currentSession, !Task.isCancelled, !model.isOperating else { return }
            let allDescriptors = allWindows.enumerated().map { index, window in
                WindowDescriptor(id: index, title: window.title, frame: window.frame,
                                  windowNumber: window.windowNumber,
                                  isOnScreen: window.isOnCurrentDesktop,
                                  isSignificant: true)
            }
            let mapping = WindowMatching.match(accessibility: allDescriptors, capture: captureDescriptors)
            let captureByID = Dictionary(captureDescriptors.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let resolvedWindows = allWindows.enumerated().map { index, window in
                var resolved = window
                if let matched = mapping[index] {
                    resolved.windowNumber = CGWindowID(matched)
                    if let location = locationByID[matched] {
                        resolved.locationLabel = location.locationLabel
                        resolved.locationDisplayID = location.locationDisplayID
                        resolved.locationSpaceID = location.locationSpaceID
                        resolved.isOnCurrentDesktop = location.locationLabel == nil
                    } else if let captured = captureByID[matched] {
                        resolved.locationLabel = captured.locationLabel
                        resolved.locationDisplayID = captured.locationDisplayID
                        resolved.locationSpaceID = captured.locationSpaceID
                        resolved.isOnCurrentDesktop = captured.locationLabel == nil
                    }
                }
                return resolved
            }
            model.windows = resolvedWindows
            model.page = min(model.page, model.pageCount - 1)
            model.message = nil
            model.captureSourceListUnavailable = false
            guard !resolvedWindows.isEmpty else { panel.orderOut(nil); return }
            positionPanel()
            if !panel.isVisible { panel.orderFrontRegardless() }

            let visible = Set(model.visibleWindows.map(\.id))
            let page = model.page
            for (index, window) in resolvedWindows.enumerated() where visible.contains(window.id) {
                guard session == currentSession, !Task.isCancelled else { return }
                guard page == model.page, permissions.screenCapture, !model.isOperating else { return }
                // 本次悬停保存首次截图结果。翻页时让正在进行的截图结束，避免返回时重复捕获。
                guard model.thumbnails[window.id] == nil, !window.isMinimized else { continue }
                guard let windowID = mapping[index], let windowNumber = resolvedWindows[index].windowNumber else {
                    capture.logPreviewResult(for: application, window: window, stage: "windowMatch", result: "unavailable")
                    model.thumbnails[window.id] = Thumbnail(image: nil, state: .unavailable)
                    continue
                }
                let source = shareable.first { Int($0.windowID) == windowID }
                let cached = foregroundCache.thumbnail(pid: application.processIdentifier, windowID: windowNumber)
                let thumbnail = await capture.capturePreview(window, source: source, cached: cached,
                                                             catalog: catalog, application: application)
                guard session == currentSession, !Task.isCancelled else { return }
                if thumbnail.state == .permissionRequired { permissions.refresh() }
                if !permissions.screenCapture {
                    model.requiresScreenPermission = true
                    model.thumbnails = [:]
                    return
                }
                if thumbnail.state == .ready {
                    foregroundCache.store(thumbnail, pid: application.processIdentifier, windowID: windowNumber)
                }
                model.thumbnails[window.id] = thumbnail
            }
        }
    }

    /// 非活动应用在台前调度中可能不返回 AX 窗口，使用已确认的截图表面补卡片。
    private func fallbackWindows(from descriptors: [WindowDescriptor], excluding numbers: Set<CGWindowID>,
                                 previous: [AccessibleWindow]) -> [AccessibleWindow] {
        descriptors.compactMap { descriptor in
            let number = CGWindowID(descriptor.id)
            let title = descriptor.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard descriptor.isSignificant, number != 0, !numbers.contains(number),
                  descriptor.frame.width > 80, descriptor.frame.height > 50,
                  !title.isEmpty, title.lowercased() != "undefined",
                  descriptor.locationLabel != nil || descriptor.isOnScreen else { return nil }
            let id = previous.first { $0.windowNumber == number }?.id ?? UUID()
            return AccessibleWindow(id: id, element: nil, title: title, frame: descriptor.frame,
                                    windowNumber: number, isMinimized: false, canClose: false, canMinimize: false,
                                    isOnCurrentDesktop: descriptor.locationLabel == nil,
                                    locationLabel: descriptor.locationLabel,
                                    locationDisplayID: descriptor.locationDisplayID,
                                    locationSpaceID: descriptor.locationSpaceID)
        }
    }

    private func positionPanel() {
        guard let target else { return }
        let frame = PreviewGeometry.panelFrame(size: model.panelSize, anchor: target.anchor, edge: target.edge, screen: target.screenFrame)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    func dismiss(suppress: Bool = false) {
        if suppress { hover.suppressUntilExit() }
        guard target != nil || panel.isVisible else { return }
        session = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        target = nil
        messageExpiresAt = 0
        panel.orderOut(nil)
        model.reset()
    }

    private enum Action { case focus, close, minimize }
    private func perform(_ action: Action, window: AccessibleWindow) {
        guard !model.isOperating, let application = target?.application else { return }
        model.isOperating = true
        let actionSession = session
        Task {
            do {
                switch action {
                case .focus: try await catalog.focus(window, application: application)
                case .close: try await catalog.close(window, application: application)
                case .minimize: try await catalog.toggleMinimized(window, application: application)
                }
                guard session == actionSession else { return }
                dismiss(suppress: true)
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
            foregroundCache.removeWindows(for: app.processIdentifier)
            Task { await catalog.forgetApplication(app.processIdentifier) }
        }
    }
    @objc private func willSleep() { suspended = true; foregroundCache.setEnabled(false); dismiss(); hover.reset() }
    @objc private func didWake() { suspended = false; permissions.refresh(); hover.reset() }
    @objc private func screenChanged() { dismiss(); hover.reset() }
    @objc private func menuOpened() { dismiss(suppress: true) }
}
