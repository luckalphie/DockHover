import AppKit
import ApplicationServices

/// 移植自 WindowSwitcher v1.1.0：每个应用一个 AXObserver，主线程串行接收焦点通知，
/// 后台只负责补读。pending token 保证同一进程内较新的焦点才使旧查询失效。
@MainActor
final class WindowFocusObserver {
    var onWindowsChanged: (() -> Void)?
    var onWindowMutation: ((pid_t, WindowMutation) -> Void)?
    var onActivation: ((pid_t, WindowKey) -> Void)?
    private var refreshTask: DispatchWorkItem?
    private var observers: [pid_t: AXObserver] = [:]
    private var workspaceTokens: [NSObjectProtocol] = []
    private var pendingReads: [pid_t: UUID] = [:]
    private let readQueue = DispatchQueue(label: "DockHover.focusReads", qos: .userInitiated, attributes: .concurrent)
    /// 串行队列异步读取窗口号，既避免主线程 AX 回调阻塞，又保持同一应用的窗口事件顺序。
    private let mutationQueue = DispatchQueue(label: "DockHover.focusMutations", qos: .userInitiated)
    private struct SendableAXElement: @unchecked Sendable { let value: AXUIElement }
    private struct PendingResize {
        let element: SendableAXElement
        let dispatch: @Sendable (CGWindowID?) -> Void
    }
    private var pendingResizes: [pid_t: [PendingResize]] = [:]
    private var resizeFlush: Task<Void, Never>?
    private let onFocus: (WindowKey) -> Void

    private(set) var latest: (pid: pid_t, key: WindowKey, fullscreen: Bool?)?
    private var running = false
    private var watchedPID: pid_t?
    private var resizeTask: Task<Void, Never>?
    private var registrations: [pid_t: Task<Void, Never>] = [:]
    private var retries: [pid_t: Task<Void, Never>] = [:]

    init(onFocus: @escaping (WindowKey) -> Void) {
        self.onFocus = onFocus
    }

    func stop() {
        running = false
        resizeFlush?.cancel()
        resizeFlush = nil
        pendingResizes.removeAll()
        watchedPID = nil
        resizeTask?.cancel()
        resizeTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        invalidateReads()
        latest = nil
        for task in registrations.values { task.cancel() }
        registrations.removeAll()
        for task in retries.values { task.cancel() }
        retries.removeAll()
        for pid in Array(observers.keys) { remove(pid) }
        for token in workspaceTokens { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        workspaceTokens.removeAll()
    }

    func watchOnly(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        if watchedPID == pid, observers[pid] != nil || registrations[pid] != nil || retries[pid] != nil { return }
        stop()
        watchedPID = pid
        running = true
        observe(app)
    }

    func start() {
        guard !running else { return }
        running = true
        if let front = NSWorkspace.shared.frontmostApplication { scheduleRead(front.processIdentifier) }
        observeWindowApplications()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
            workspaceTokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    guard self.running else { return }
                    self.invalidateReads()
                    self.latest = nil
                    if let app = NSWorkspace.shared.frontmostApplication { self.scheduleRead(app.processIdentifier) }
                    self.observeWindowApplications()
                    self.onWindowsChanged?()
                }
            })
        }
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                Task { @MainActor in
                    guard let self, self.running else { return }
                    self.observe(app)
                    self.onWindowsChanged?()
                }
            }
        })
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                Task { @MainActor in
                    guard let self, self.running else { return }
                    self.remove(app.processIdentifier)
                    self.onWindowsChanged?()
                }
            }
        })
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                Task { @MainActor in
                    guard let self, self.running else { return }
                    self.onWindowsChanged?()
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return }
                    self.observe(app)
                    self.scheduleRead(app.processIdentifier)
                }
            }
        })
    }

    /// 同一进程内较新的焦点才会使旧查询失效。后台应用的通知不会抢占前台查询。
    func scheduleRead(_ pid: pid_t, activation: Bool = true) {
        guard running, let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier == pid else { return }
        let remote = ScreenSharingGuard.isRemote(front.bundleIdentifier)
        let token = UUID()
        pendingReads[pid] = token
        // 同一前台进程读焦点期间保留上次结果，避免快速呼出时丢失起点。
        if latest?.pid != pid { latest = nil }
        readQueue.async { [weak self] in
            let result = Self.readFocus(pid, remote: remote)
            Task { @MainActor [weak self] in
                guard let self, self.running, self.pendingReads[pid] == token else { return }
                self.pendingReads[pid] = nil
                guard let result, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                self.latest = (pid, result.key, result.fullscreen)
                if activation { self.onActivation?(pid, result.key) }
                self.onFocus(result.key)
            }
        }
    }

    func invalidateReads() { pendingReads.removeAll() }

    func discardFocusUnless(_ key: WindowKey) {
        if latest?.key != key {
            invalidateReads()
            latest = nil
        }
    }

    nonisolated static func readFocus(_ pid: pid_t, remote: Bool = false) -> (key: WindowKey, fullscreen: Bool?)? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let value = AccessibilityService.value(app, kAXFocusedWindowAttribute as CFString),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.08)
        if AccessibilityService.string(element, kAXRoleAttribute as CFString) == kAXWindowRole {
            let key = AccessibilityService.windowNumber(element).map(WindowKey.windowNumber) ?? .accessibility(element)
            return (key, remote ? ScreenSharingGuard.fullscreen(of: element) : nil)
        }
        return frontWindowNumber(pid).map { (.windowNumber($0), nil) }
    }

    nonisolated static func frontWindowNumber(_ pid: pid_t) -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] else { return nil }
        let top = list.first {
            ($0[kCGWindowOwnerPID] as? NSNumber)?.int32Value == pid && ($0[kCGWindowLayer] as? NSNumber)?.intValue == 0
        }
        return (top?[kCGWindowNumber] as? NSNumber)?.uint32Value
    }

    private func observe(_ app: NSRunningApplication, attempt: Int = 0) {
        let pid = app.processIdentifier
        let supportsWindows = app.activationPolicy == .regular || app.activationPolicy == .accessory
        guard running, !app.isTerminated, supportsWindows, observers[pid] == nil else { return }
        guard registrations[pid] == nil else { return }
        retries.removeValue(forKey: pid)?.cancel()
        registrations[pid] = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let observer = await self.subscribe(pid: pid)
            guard !Task.isCancelled, self.running else { return }
            self.registrations[pid] = nil
            guard !app.isTerminated else { return }
            if let observer {
                self.observers[pid] = observer
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            } else if attempt < 3 {
                self.retries[pid] = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(attempt + 1)) } catch { return }
                    self?.observe(app, attempt: attempt + 1)
                }
            }
        }
    }

    private func observeWindowApplications() {
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            observe(app)
        }
        if let front = NSWorkspace.shared.frontmostApplication, front.activationPolicy == .accessory {
            observe(front)
        }
    }

    nonisolated private func subscribe(pid: pid_t) async -> sending AXObserver? {
        var observer: AXObserver?
        let callback: AXObserverCallback = { observer, element, name, context in
            guard let context else { return }
            let owner = Unmanaged<WindowFocusObserver>.fromOpaque(context).takeUnretainedValue()
            let name = name as String
            var pid: pid_t = 0
            guard AXUIElementGetPid(element, &pid) == .success else { return }
            let source = ObjectIdentifier(observer)
            let targetPID = pid
            let changed = name == kAXWindowResizedNotification || name == kAXWindowCreatedNotification || name == kAXWindowDeminiaturizedNotification
            let elementRef = SendableAXElement(value: element)
            let dispatch: @Sendable (CGWindowID?) -> Void = { number in
                DispatchQueue.main.async {
                    guard owner.running, let current = owner.observers[targetPID], ObjectIdentifier(current) == source else { return }
                    if name == kAXFocusedWindowChangedNotification || name == kAXMainWindowChangedNotification {
                        owner.scheduleRead(targetPID)
                    } else if name == kAXWindowResizedNotification {
                        owner.onWindowMutation?(targetPID, .changed(number))
                        owner.scheduleResize()
                    } else if name != kAXWindowMovedNotification || owner.resizeTask == nil {
                        switch name {
                        case kAXWindowDeminiaturizedNotification: owner.onWindowMutation?(targetPID, .restored(number))
                        case kAXWindowCreatedNotification: owner.onWindowMutation?(targetPID, .changed(number))
                        case kAXWindowMovedNotification: owner.onWindowMutation?(targetPID, .moved)
                        default: owner.onWindowMutation?(targetPID, .closed)
                        }
                        owner.scheduleRefresh()
                    }
                }
            }
            if name == kAXFocusedWindowChangedNotification || name == kAXMainWindowChangedNotification {
                dispatch(nil)
                return
            }
            DispatchQueue.main.async {
                guard owner.running, let current = owner.observers[targetPID], ObjectIdentifier(current) == source else { return }
                if name == kAXWindowMovedNotification, owner.pendingResizes[targetPID]?.contains(where: {
                    CFEqual($0.element.value, elementRef.value)
                }) == true { return }
                if name == kAXWindowResizedNotification {
                    owner.enqueueResize(pid: targetPID, element: elementRef, dispatch: dispatch)
                } else {
                    // 创建、销毁等事件不能越过同进程中已经收到的缩放通知。
                    owner.flushResizes(pid: targetPID)
                    owner.enqueueMutation(element: changed ? elementRef : nil, dispatch: dispatch)
                }
            }
        }
        guard !Task.isCancelled, AXObserverCreate(pid, callback, &observer) == .success, let observer else { return nil }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.1)
        let context = Unmanaged.passUnretained(self).toOpaque()
        var subscribed = false
        for name in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification] {
            let result = AXObserverAddNotification(observer, element, name as CFString, context)
            subscribed = subscribed || result == .success || result == .notificationAlreadyRegistered
        }
        guard subscribed, !Task.isCancelled else { return nil }
        for name in [kAXWindowCreatedNotification, kAXUIElementDestroyedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification, kAXWindowDeminiaturizedNotification] {
            _ = AXObserverAddNotification(observer, element, name as CFString, context)
        }
        return observer
    }

    private func enqueueResize(pid: pid_t, element: SendableAXElement, dispatch: @escaping @Sendable (CGWindowID?) -> Void) {
        guard pendingResizes[pid]?.contains(where: { CFEqual($0.element.value, element.value) }) != true else { return }
        pendingResizes[pid, default: []].append(PendingResize(element: element, dispatch: dispatch))
        guard resizeFlush == nil else { return }
        resizeFlush = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            guard let self else { return }
            resizeFlush = nil
            for pid in Array(pendingResizes.keys) { flushResizes(pid: pid) }
        }
    }

    private func flushResizes(pid: pid_t) {
        for resize in pendingResizes.removeValue(forKey: pid) ?? [] {
            enqueueMutation(element: resize.element, dispatch: resize.dispatch)
        }
    }

    private func enqueueMutation(element: SendableAXElement?, dispatch: @escaping @Sendable (CGWindowID?) -> Void) {
        mutationQueue.async {
            guard let element else { dispatch(nil); return }
            AXUIElementSetMessagingTimeout(element.value, 0.05)
            dispatch(AccessibilityService.windowNumber(element.value))
        }
    }

    /// 拖动和缩放会连续触发通知，合并为一次后台扫描。
    private func scheduleResize() {
        refreshTask?.cancel()
        resizeTask?.cancel()
        resizeTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self, running else { return }
            resizeTask = nil
            onWindowsChanged?()
        }
    }

    private func scheduleRefresh() {
        refreshTask?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.running else { return }
                if let front = NSWorkspace.shared.frontmostApplication, ScreenSharingGuard.isRemote(front.bundleIdentifier) {
                    self.scheduleRead(front.processIdentifier)
                }
                self.onWindowsChanged?()
            }
        }
        refreshTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func remove(_ pid: pid_t) {
        pendingResizes[pid] = nil
        pendingReads[pid] = nil
        registrations.removeValue(forKey: pid)?.cancel()
        retries.removeValue(forKey: pid)?.cancel()
        if latest?.pid == pid { latest = nil }
        if let observer = observers.removeValue(forKey: pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }

    isolated deinit { stop() }
}
