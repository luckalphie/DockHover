import AppKit
import ApplicationServices

/// 移植自 WindowSwitcher v1.1.0：每个应用一个 AXObserver，主线程串行接收焦点通知，
/// 后台只负责补读。pending token 保证同一进程内较新的焦点才使旧查询失效。
@MainActor
final class WindowFocusObserver {
    var onWindowsChanged: (() -> Void)?
    private var refreshTask: DispatchWorkItem?
    private var observers: [pid_t: AXObserver] = [:]
    private var workspaceTokens: [NSObjectProtocol] = []
    private var pendingReads: [pid_t: UUID] = [:]
    private let readQueue = DispatchQueue(label: "DockHover.focusReads", qos: .userInitiated, attributes: .concurrent)
    private let onFocus: (WindowKey) -> Void

    private let frontPID: () -> pid_t?
    private let readFocus: (pid_t) -> WindowKey?

    init(frontPID: @escaping () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier },
         readFocus: @escaping (pid_t) -> WindowKey? = WindowFocusObserver.focusedWindow,
         onFocus: @escaping (WindowKey) -> Void) {
        self.frontPID = frontPID
        self.readFocus = readFocus
        self.onFocus = onFocus
    }

    func start() {
        for app in NSWorkspace.shared.runningApplications { observe(app) }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
            workspaceTokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    self.invalidateReads()
                    for app in NSWorkspace.shared.runningApplications { self.observe(app) }
                    self.onWindowsChanged?()
                }
            })
        }
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                Task { @MainActor in self?.observe(app); self?.onWindowsChanged?() }
            }
        })
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                Task { @MainActor in self?.remove(app.processIdentifier); self?.onWindowsChanged?() }
            }
        })
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                Task { @MainActor in
                    self?.onWindowsChanged?()
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return }
                    self?.observe(app)
                    self?.scheduleRead(app.processIdentifier)
                }
            }
        })
    }

    /// 同一进程内较新的焦点才会使旧查询失效。后台应用的通知不会抢占前台查询。
    func scheduleRead(_ pid: pid_t) {
        guard frontPID() == pid else { return }
        let token = UUID()
        pendingReads[pid] = token
        readQueue.async { [weak self, readFocus] in
            let key = readFocus(pid)
            Task { @MainActor [weak self] in
                guard let self, self.pendingReads[pid] == token else { return }
                self.pendingReads[pid] = nil
                if let key, self.frontPID() == pid { self.onFocus(key) }
            }
        }
    }

    func invalidateReads() { pendingReads.removeAll() }

    nonisolated static func focusedWindow(_ pid: pid_t) -> WindowKey? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        if let number = AccessibilityService.windowNumber(element) { return .windowNumber(number) }
        return .accessibility(element)
    }

    private func observe(_ app: NSRunningApplication, attempt: Int = 0) {
        let pid = app.processIdentifier
        guard !app.isTerminated, app.activationPolicy == .regular,
              pid != ProcessInfo.processInfo.processIdentifier, observers[pid] == nil else { return }
        var observer: AXObserver?
        defer {
            if observers[pid] == nil && attempt < 3 {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000)
                    self?.observe(app, attempt: attempt + 1)
                }
            }
        }
        let callback: AXObserverCallback = { _, element, name, context in
            guard let context else { return }
            let owner = Unmanaged<WindowFocusObserver>.fromOpaque(context).takeUnretainedValue()
            let name = name as String
            if name != (kAXFocusedWindowChangedNotification as String) && name != (kAXMainWindowChangedNotification as String) {
                owner.scheduleRefresh()
                return
            }
            var pid: pid_t = 0
            guard AXUIElementGetPid(element, &pid) == .success else { return }
            Task { @MainActor in
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                if name == (kAXFocusedWindowChangedNotification as String) {
                    if CFEqual(element, AXUIElementCreateApplication(pid)) {
                        owner.scheduleRead(pid)
                    } else {
                        owner.pendingReads[pid] = nil
                        let key: WindowKey = AccessibilityService.windowNumber(element).map { .windowNumber($0) } ?? .accessibility(element)
                        owner.onFocus(key)
                    }
                } else {
                    owner.scheduleRead(pid)
                }
            }
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.1)
        let context = Unmanaged.passUnretained(self).toOpaque()
        var subscribed = false
        for name in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification] {
            let result = AXObserverAddNotification(observer, element, name as CFString, context)
            subscribed = subscribed || result == .success || result == .notificationAlreadyRegistered
        }
        guard subscribed else { return }
        for name in [kAXWindowCreatedNotification, kAXUIElementDestroyedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification] {
            _ = AXObserverAddNotification(observer, element, name as CFString, context)
        }
        observers[pid] = observer
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    /// 拖动和缩放会连续触发通知，合并为一次后台扫描。
    private func scheduleRefresh() {
        refreshTask?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.onWindowsChanged?() }
        }
        refreshTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func remove(_ pid: pid_t) {
        pendingReads[pid] = nil
        if let observer = observers.removeValue(forKey: pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }

    deinit {
        for token in workspaceTokens { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        // deinit 非隔离上下文，直接解绑 RunLoop source，不调用 @MainActor 方法。
        for observer in observers.values {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }
}
