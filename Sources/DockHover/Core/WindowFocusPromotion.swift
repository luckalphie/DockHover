import AppKit
import ApplicationServices

/// 窗口前置与焦点确认的底层原语：窗口服务层前置、辅助功能层 raise/main、
/// 焦点确认、当前桌面查询与用户输入检测。`focus` 的决策编排在 `WindowCatalog+Focus.swift`。
extension WindowCatalog {
    /// 提交一次「让这个窗口到前台」：
    /// 窗口服务层与辅助功能层（AX raise + main）组成一组，辅助功能层失败时整组重来，最多 3 轮；
    /// 两层都不可用时退回公开激活。
    @discardableResult
    func requestFront(_ window: AccessibleWindow, application: NSRunningApplication) throws -> Bool {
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
        let maximumRounds = window.element == nil ? 1 : 3
        for _ in 0..<maximumRounds {
            if try promoteInWindowServer(window, application: application) {
                submitted = true
            }
            if let element = window.element {
                if promoteWithAccessibility(element) {
                    submitted = true
                    break
                }
                usleep(focusTuning.promotionRetryDelayMicroseconds)
            } else if submitted {
                break
            }
        }

        if !submitted {
            // 没有窗口号或窗口服务层前置均失败时，退回公开激活。
            submitted = application.activate(options: [])
        }
        guard submitted else { throw WindowActionError.failed }
        return submitted
    }

    /// 窗口服务层前置：确认窗口仍属于该进程后，把进程与窗口提到前台并投递合成 key 事件。
    func promoteInWindowServer(_ window: AccessibleWindow, application: NSRunningApplication) throws -> Bool {
        guard let number = window.windowNumber else { return false }
        var raw = UnsafeRawPointer(bitPattern: UInt(number))
        let numbers = CFArrayCreate(nil, &raw, 1, nil)
        let descriptions = CGWindowListCreateDescriptionFromArray(numbers) as? [[CFString: Any]]
        guard (descriptions?.first?[kCGWindowOwnerPID] as? NSNumber)?.int32Value == application.processIdentifier else {
            throw WindowActionError.disappeared
        }
        return WindowServerFront.promote(pid: application.processIdentifier, windowID: number,
                                         sendKeyEvent: window.isOnCurrentDesktop).succeeded
    }

    /// 辅助功能层前置：把窗口 raise 并设为 main。
    func promoteWithAccessibility(_ element: AXUIElement) -> Bool {
        let raised = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        let main = AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        return raised == .success || main == .success
    }

    /// 目标窗口的键盘焦点是否确实落在它身上。
    func confirmsFocus(_ window: AccessibleWindow, pid: pid_t) -> Bool {
        let focused = WindowFocusObserver.readFocus(pid)?.key
        if let focused, focused == window.switchKey { return true }
        if case .windowNumber = focused { return false }
        if case .accessibility(let element) = focused, let target = window.element {
            return CFEqual(element, target)
        }
        guard let number = window.windowNumber else { return false }
        return WindowFocusObserver.frontWindowNumber(pid) == number
    }

    /// 窗口所在显示器当前的 Space。
    func currentSpace(for window: AccessibleWindow) -> UInt64? {
        guard let id = window.locationDisplayID else { return nil }
        return DisplaySpaces.snapshots().first { $0.displayID == id }?.currentSpaceID
    }

    /// 激活流程开始后是否出现了新的用户输入（有则放弃后续兜底动作）。
    func hasNewInput(since start: TimeInterval) -> Bool {
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        return [CGEventType.leftMouseDown, .rightMouseDown, .keyDown].contains {
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < elapsed
        }
    }
}
