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
    private let catalog = WindowCatalog()
    private let capture = WindowCapture()
    private let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "Preview")
    private var panel: PreviewPanel!
    private var timer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var target: DockTarget?
    private var session = UUID()
    private var hover = HoverIntent()
    private var eventMonitors: [Any] = []
    private var suspended = false
    private var messageExpiresAt: TimeInterval = 0
    var openSettings: (() -> Void)?

    init(preferences: AppPreferences, permissions: PermissionStore) {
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
        // 锁屏通知用于立即清理内存缩略图；不读取锁屏上的窗口内容。
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(willSleep), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(didWake), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuOpened), name: NSMenu.didBeginTrackingNotification, object: nil)
    }

    func stop() {
        timer?.invalidate()
        eventMonitors.forEach(NSEvent.removeMonitor)
        eventMonitors = []
        dismiss()
    }

    private func configurePanel() {
        panel = PreviewPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "DockHover 窗口预览"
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
        guard !suspended, !preferences.isPaused, permissions.accessibility else {
            if target != nil { dismiss() }
            hover.reset()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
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
        model.applicationName = target.application.localizedName ?? "应用"
        model.applicationIcon = target.application.icon
        let availableWidth = target.screenFrame.width - 2 * (PreviewGeometry.margin + PreviewGeometry.inset)
        model.cardWidth = min(preferences.cardWidth, max(120, availableWidth))
        model.pageSize = PreviewGeometry.columns(screenWidth: target.screenFrame.width, cardWidth: model.cardWidth)
        startRefreshing(target.application)
    }

    private func changePage(by delta: Int) {
        guard let target, !model.isOperating, (0..<model.pageCount).contains(model.page + delta) else { return }
        model.page += delta
        positionPanel()
        startRefreshing(target.application)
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
            let windows = try await catalog.windows(for: application, previous: model.windows)
            guard session == currentSession, !Task.isCancelled, !model.isOperating else { return }
            model.windows = windows
            model.page = min(model.page, model.pageCount - 1)
            model.message = nil
            model.requiresScreenPermission = !permissions.screenCapture
            guard !windows.isEmpty else { panel.orderOut(nil); model.thumbnails = [:]; return }
            let axDescriptors = windows.enumerated().map { WindowDescriptor(id: $0.offset, title: $0.element.title, frame: $0.element.frame, windowNumber: $0.element.windowNumber) }
            let locationDescriptors = capture.loadWindowDescriptors(for: application.processIdentifier)
            let spaceStates = WindowMatching.currentSpaceStates(accessibility: axDescriptors, system: locationDescriptors)
            let previousSpaceStates = Dictionary(model.windows.map { ($0.id, $0.isOnCurrentSpace) }, uniquingKeysWith: { _, latest in latest })
            let locatedWindows = windows.enumerated().map { index, window in
                var updated = window
                if !window.isMinimized {
                    updated.isOnCurrentSpace = spaceStates[index] ?? previousSpaceStates[window.id] ?? true
                }
                return updated
            }
            model.windows = locatedWindows
            positionPanel()
            if !panel.isVisible { panel.orderFrontRegardless() }

            guard permissions.screenCapture else {
                model.thumbnails = [:]
                return
            }
            let shareable: [SCWindow]
            do { shareable = try await capture.loadShareableWindows(for: application.processIdentifier) }
            catch {
                guard session == currentSession, !Task.isCancelled else { return }
                capture.logFailure(error, pid: application.processIdentifier)
                markUnavailable()
                permissions.refresh()
                return
            }
            guard session == currentSession, !Task.isCancelled else { return }
            let scDescriptors = shareable.map { window in
                WindowDescriptor(id: Int(window.windowID), title: window.title ?? "", frame: window.frame,
                                  isOnScreen: window.isOnScreen,
                                  isSignificant: window.frame.width >= 60 && window.frame.height >= 40)
            }
            let spaceDescriptors = capture.loadSpaceWindowDescriptors(for: application.processIdentifier)
            let captureDescriptors = Dictionary((scDescriptors + spaceDescriptors).map { ($0.id, $0) },
                                               uniquingKeysWith: { current, _ in current }).values.sorted { $0.id < $1.id }
            let knownNumbers = Set(locatedWindows.compactMap(\.windowNumber))
            let missingWindows = captureDescriptors.filter {
                $0.isSignificant && !knownNumbers.contains(CGWindowID($0.id))
            }
            let allWindows = locatedWindows + missingWindows.map { descriptor in
                AccessibleWindow(id: UUID(), element: nil, title: descriptor.title, frame: descriptor.frame,
                                 windowNumber: CGWindowID(descriptor.id), isMinimized: false,
                                 canClose: false, canMinimize: false, isOnCurrentSpace: descriptor.isOnScreen)
            }
            if missingWindows.count > 0 {
                model.windows = allWindows
                positionPanel()
            }
            let allDescriptors = allWindows.enumerated().map { index, window in
                WindowDescriptor(id: index, title: window.title, frame: window.frame,
                                  windowNumber: window.windowNumber,
                                  isOnScreen: window.isOnCurrentSpace,
                                  isSignificant: true)
            }
            let mapping = WindowMatching.match(accessibility: allDescriptors, capture: captureDescriptors)
            let visible = Set(model.visibleWindows.map(\.id))
            for (index, window) in allWindows.enumerated() where visible.contains(window.id) {
                guard session == currentSession, !Task.isCancelled else { return }
                let previous = model.thumbnails[window.id]
                // 最小化会使窗口流暂停，保留明确标记的历史预览；从未捕获过则展示占位。
                guard !window.isMinimized else {
                    model.thumbnails[window.id] = Thumbnail(image: previous?.image, state: previous?.image == nil ? .minimized : .cached, capturedAt: previous?.capturedAt ?? 0)
                    continue
                }
                guard let windowID = mapping[index], let windowNumber = allWindows[index].windowNumber else {
                    model.thumbnails[window.id] = Thumbnail(image: previous?.image, state: previous?.image == nil ? .unavailable : .cached, capturedAt: previous?.capturedAt ?? 0)
                    continue
                }
                do {
                    let image: CGImage
                    if let source = shareable.first(where: { Int($0.windowID) == windowID }) {
                        image = try await capture.capture(source)
                    } else {
                        image = try await capture.capture(windowID: CGWindowID(windowNumber))
                    }
                    guard session == currentSession, !Task.isCancelled else { return }
                    model.thumbnails[window.id] = Thumbnail(image: image, state: .ready, capturedAt: ProcessInfo.processInfo.systemUptime)
                } catch {
                    guard session == currentSession, !Task.isCancelled else { return }
                    capture.logFailure(error, pid: application.processIdentifier)
                    model.thumbnails[window.id] = Thumbnail(image: previous?.image, state: previous?.image == nil ? .unavailable : .cached, capturedAt: previous?.capturedAt ?? 0)
                }
            }
            model.pruneCache()
        } catch {
            guard session == currentSession, !Task.isCancelled else { return }
            model.message = "暂时无法读取窗口，请检查辅助功能权限。"
            model.thumbnails = [:]
            positionPanel()
            panel.orderFrontRegardless()
            logger.error("window query failed pid=\(application.processIdentifier, privacy: .public)")
        }
    }

    private func markUnavailable() {
        for window in model.visibleWindows {
            let previous = model.thumbnails[window.id]
            model.thumbnails[window.id] = Thumbnail(image: previous?.image, state: previous?.image == nil ? .unavailable : .cached, capturedAt: previous?.capturedAt ?? 0)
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

    @objc private func willSleep() { suspended = true; dismiss(); hover.reset() }
    @objc private func didWake() { suspended = false; permissions.refresh(); hover.reset() }
    @objc private func screenChanged() { dismiss(); hover.reset() }
    @objc private func menuOpened() { dismiss(suppress: true) }
}
