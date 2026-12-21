import AppKit
import ApplicationServices
import Darwin
import os

private typealias SetFrontProcessWindowFunction = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> CGError
private typealias PostEventRecordFunction = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> CGError
private let setFrontProcessWindowFunction: SetFrontProcessWindowFunction? = {
    guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
          let symbol = dlsym(skyLight, "_SLPSSetFrontProcessWithOptions") else { return nil }
    return unsafeBitCast(symbol, to: SetFrontProcessWindowFunction.self)
}()
private let postEventRecordFunction: PostEventRecordFunction? = {
    guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
          let symbol = dlsym(skyLight, "SLPSPostEventRecordTo") else { return nil }
    return unsafeBitCast(symbol, to: PostEventRecordFunction.self)
}()

private func setFrontProcessWindow(_ processSerialNumber: UnsafeMutablePointer<ProcessSerialNumber>, _ windowID: CGWindowID, _ mode: UInt32) -> CGError? {
    setFrontProcessWindowFunction?(processSerialNumber, windowID, mode)
}

/// 通过窗口内容外的合成 mouse down/up 让目标成为 key window，不点击窗口内部。
private func makeKeyWindow(_ processSerialNumber: inout ProcessSerialNumber, windowID: CGWindowID) {
    guard let postEventRecord = postEventRecordFunction else { return }
    var windowID = windowID
    var point = CGPoint(x: 300_000, y: 300_000)
    // 缓冲区比记录声明的 0xF8 更大，兼容系统读取尾部字段。
    var bytes = [UInt8](repeating: 0, count: 0x100)
    bytes[0x04] = 0xF8
    bytes[0x3A] = 0x10
    bytes[0xC4] = 0x01
    memcpy(&bytes[0x10], &point, MemoryLayout<CGPoint>.size)
    memcpy(&bytes[0x20], &point, MemoryLayout<CGPoint>.size)
    memcpy(&bytes[0x3C], &windowID, MemoryLayout<CGWindowID>.size)
    bytes.withUnsafeMutableBufferPointer { buffer in
        guard let baseAddress = buffer.baseAddress else { return }
        baseAddress[0x08] = 0x01
        _ = postEventRecord(&processSerialNumber, baseAddress)
        baseAddress[0x08] = 0x02
        baseAddress[0xC4] = 0x00
        _ = postEventRecord(&processSerialNumber, baseAddress)
    }
}

@_silgen_name("GetProcessForPID")
@discardableResult
private func dockHoverProcessSerialNumber(for pid: pid_t, _ processSerialNumber: UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus

enum WindowActionError: LocalizedError {
    case disappeared, unsupported, failed
    var errorDescription: String? {
        switch self {
        case .disappeared: return DockHoverLanguage.text("Window disappeared. Hover again to refresh.")
        case .unsupported: return DockHoverLanguage.text("This app does not support this window action.")
        case .failed: return DockHoverLanguage.text("Window action failed. Check Accessibility permission or try again.")
        }
    }
}

final class NavigationIntent: Sendable {
    private let latest = OSAllocatedUnfairLock(initialState: UUID())

    @discardableResult
    func begin() -> UUID {
        latest.withLock { value in
            value = UUID()
            return value
        }
    }

    func isCurrent(_ token: UUID) -> Bool {
        !Task.isCancelled && latest.withLock { $0 == token }
    }

    static func mayRetry(source: pid_t?, target: pid_t, front: pid_t?, initialSpace: UInt64?,
                         targetSpace: UInt64?, currentSpace: UInt64?) -> Bool {
        guard let front, front == source || front == target else { return false }
        guard let targetSpace else { return true }
        return currentSpace != nil && (currentSpace == initialSpace || currentSpace == targetSpace)
    }
}

extension WindowCatalog {
    private func validate(_ window: AccessibleWindow, application: NSRunningApplication) throws {
        guard AXIsProcessTrusted() else { throw WindowActionError.failed }
        guard !application.isTerminated else { throw WindowActionError.disappeared }
        guard let element = window.element else {
            guard window.windowNumber != nil else { throw WindowActionError.disappeared }
            return
        }
        let app = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard AccessibilityService.elements(app, kAXWindowsAttribute as CFString).contains(where: { CFEqual($0, element) }) else { throw WindowActionError.disappeared }
    }

    func focus(_ window: AccessibleWindow, application: NSRunningApplication, intent: UUID) async throws {
        guard navigation.isCurrent(intent) else { throw CancellationError() }
        let source = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let pid = application.processIdentifier
        let initialSpace = currentSpace(for: window)
        let start = ProcessInfo.processInfo.systemUptime
        try submitFocus(window, application: application)
        // 系统切换桌面的动画通常需要三四百毫秒；等 800ms 再走直接切换的回退，
        // 避免动画尚未完成就被 activateSpace 打断（那样会变成瞬间切换）。
        for attempt in 0..<12 {
            try await Task.sleep(for: .milliseconds(80))
            guard navigation.isCurrent(intent), !application.isTerminated, AXIsProcessTrusted() else { throw CancellationError() }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let space = currentSpace(for: window)
            if front == pid, window.locationSpaceID == nil || space == window.locationSpaceID,
               confirmsFocus(window, pid: pid),
               NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                return
            }
            guard NavigationIntent.mayRetry(source: source, target: pid, front: front, initialSpace: initialSpace,
                                            targetSpace: window.locationSpaceID, currentSpace: space) else { throw CancellationError() }
            if attempt == 9 {
                guard navigation.isCurrent(intent), !hasNewInput(since: start),
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == front else { throw CancellationError() }
                if let target = window.locationSpaceID, target != space, let display = window.locationDisplayID {
                    guard let number = window.windowNumber, DisplaySpaces.windowIDs(onSpace: target).contains(number),
                          DisplaySpaces.snapshots().contains(where: { $0.displayID == display && $0.spaces.contains(where: { $0.id == target && $0.isDesktop }) }) else {
                        throw CancellationError()
                    }
                    await MainActor.run {
                        if self.navigation.isCurrent(intent) { DisplaySpaces.activateSpace(target, onDisplay: display) }
                    }
                    try await Task.sleep(for: .milliseconds(80))
                }
                guard navigation.isCurrent(intent), !hasNewInput(since: start) else { throw CancellationError() }
                try submitFocus(window, application: application)
            }
        }
        throw WindowActionError.failed
    }

    private func hasNewInput(since start: TimeInterval) -> Bool {
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        return [CGEventType.leftMouseDown, .rightMouseDown, .keyDown].contains {
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < elapsed
        }
    }

    private func confirmsFocus(_ window: AccessibleWindow, pid: pid_t) -> Bool {
        let focused = WindowFocusObserver.readFocus(pid)?.key
        if let focused, focused == window.switchKey { return true }
        if case .windowNumber = focused { return false }
        if case .accessibility(let element) = focused, let target = window.element {
            return CFEqual(element, target)
        }
        guard let number = window.windowNumber else { return false }
        return WindowFocusObserver.frontWindowNumber(pid) == number
    }

    private func currentSpace(for window: AccessibleWindow) -> UInt64? {
        guard let id = window.locationDisplayID else { return nil }
        return DisplaySpaces.snapshots().first { $0.displayID == id }?.currentSpaceID
    }

    private func submitFocus(_ window: AccessibleWindow, application: NSRunningApplication) throws {
        try Task.checkCancellation()
        guard AXIsProcessTrusted() else { throw WindowActionError.failed }
        guard !application.isTerminated else { throw WindowActionError.disappeared }
        if window.isOnCurrentDesktop { try validate(window, application: application) }
        if let element = window.element, window.isMinimized {
            guard AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success else {
                throw WindowActionError.failed
            }
        }
        var submitted = false
        if let number = window.windowNumber, !window.isOnCurrentDesktop || window.element == nil {
            var raw = UnsafeRawPointer(bitPattern: UInt(number))
            let numbers = CFArrayCreate(nil, &raw, 1, nil)
            let descriptions = CGWindowListCreateDescriptionFromArray(numbers) as? [[CFString: Any]]
            guard (descriptions?.first?[kCGWindowOwnerPID] as? NSNumber)?.int32Value == application.processIdentifier else {
                throw WindowActionError.disappeared
            }
            var serial = ProcessSerialNumber()
            if dockHoverProcessSerialNumber(for: application.processIdentifier, &serial) == noErr,
               setFrontProcessWindow(&serial, number, 0x200) == .success {
                makeKeyWindow(&serial, windowID: number)
                submitted = true
            }
        }
        if !application.isActive || (!window.isOnCurrentDesktop && window.element == nil) {
            let activated = application.activate(options: window.isOnCurrentDesktop ? [] : [.activateAllWindows])
            submitted = submitted || activated
        }
        if let element = window.element {
            let raised = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
            let main = AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            let focused = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            submitted = submitted || raised == .success || main == .success || focused == .success
        }
        guard submitted else { throw WindowActionError.failed }
    }

    /// 通过激活目标桌面上的一个窗口，借助「把窗口带到前台」流程让系统带原生动画切换到该桌面。
    /// 仅使用项目已在切换器跨桌面路径验证过的私有 API，返回是否成功提交激活。
    func revealSpace(spaceID: UInt64, window: DisplaySpaces.SpaceWindow, intent: UUID) -> Bool {
        guard navigation.isCurrent(intent), AXIsProcessTrusted(),
              let application = NSRunningApplication(processIdentifier: window.pid),
              !application.isTerminated else { return false }
        let cached = verifiedWindows[window.pid]?[window.windowID]
        var target = AccessibleWindow(
            id: cached?.id ?? UUID(),
            element: cached?.element,
            title: cached?.title ?? "",
            frame: cached?.frame ?? .zero,
            windowNumber: window.windowID,
            isMinimized: cached?.isMinimized ?? false,
            canClose: cached?.canClose ?? false,
            canMinimize: cached?.canMinimize ?? false
        )
        target.isOnCurrentDesktop = false
        target.locationSpaceID = spaceID
        target.ownerPID = window.pid
        do {
            try submitFocus(target, application: application)
            actionLogger.notice("reveal-space pid=\(window.pid, privacy: .public) wid=\(window.windowID, privacy: .public) space=\(spaceID, privacy: .public)")
            return true
        } catch {
            actionLogger.notice("reveal-space failed pid=\(window.pid, privacy: .public) wid=\(window.windowID, privacy: .public) error=\(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// 窗口是否仍然存在，用于关闭动作后的结果确认。
    /// 优先用窗口号查 WindowServer（窗口关闭后会立即消失），无窗口号时退回 AX 元素。
    func isWindowPresent(_ window: AccessibleWindow, application: NSRunningApplication) -> Bool {
        guard !application.isTerminated else { return false }
        if let number = window.windowNumber {
            var raw = UnsafeRawPointer(bitPattern: UInt(number))
            let array = CFArrayCreate(nil, &raw, 1, nil)
            let descriptions = CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]]
            return descriptions?.contains {
                ($0[kCGWindowOwnerPID] as? NSNumber)?.int32Value == application.processIdentifier
            } ?? false
        }
        guard let element = window.element else { return false }
        let app = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.3)
        return AccessibilityService.elements(app, kAXWindowsAttribute as CFString).contains { CFEqual($0, element) }
    }

    /// 关闭窗口。窗口正在消失（element 已失效）时视为已关闭，不抛错，
    /// 由调用方通过 `isWindowPresent` 确认最终状态并移除卡片。
    func close(_ window: AccessibleWindow, application: NSRunningApplication) throws {
        guard AXIsProcessTrusted() else { throw WindowActionError.failed }
        guard !application.isTerminated else { return }
        guard let element = window.element,
              let button = AccessibilityService.value(element, kAXCloseButtonAttribute as CFString),
              CFGetTypeID(button) == AXUIElementGetTypeID() else {
            // 没有可用的关闭按钮（element 已失效 / 补窗无 element）：
            // 若窗口已不在 WindowServer 中，视为已关闭。
            if !isWindowPresent(window, application: application) { return }
            throw WindowActionError.unsupported
        }
        let result = AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
        // 按压返回失败但窗口可能已经关闭（例如应用立即释放了 element），不在此处判定，
        // 交由调用方确认。只有明确失败且窗口仍在时才抛错。
        if result != .success, isWindowPresent(window, application: application) {
            throw WindowActionError.failed
        }
        // 正常关闭可能触发原应用的未保存提示，让该提示进入前台；不强制结束进程。
        _ = application.activate(from: .current, options: [])
    }

    func toggleMinimized(_ window: AccessibleWindow, application: NSRunningApplication, intent: UUID) async throws {
        if window.isMinimized { try await focus(window, application: application, intent: intent); return }
        try validate(window, application: application)
        guard let element = window.element else { throw WindowActionError.unsupported }
        guard window.canMinimize else { throw WindowActionError.unsupported }
        guard AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success else { throw WindowActionError.failed }
    }
}
