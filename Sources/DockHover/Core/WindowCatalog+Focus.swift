import AppKit
import ApplicationServices
import os

/// 跨桌面 / 跨应用激活窗口的编排：前置断言 → 轮询确认 → 失活再激活带动画切桌 → 超时兜底。
/// 预览、切换器、桌面指示器都通过这里的 `focus` 完成激活；本文件不涉及任何面板或悬停状态。
extension WindowCatalog {
    /// 激活窗口的统一入口（预览、切换器、桌面指示器共用）：
    /// 先用窗口服务层把目标窗口提为 key，再用辅助功能层 raise + 设为 main。
    /// 跨桌面时单次前置往往不切桌面：重新 `requestFront` 断言目标窗口后，把前台交给无窗口的
    /// 本应用自己，再经 LaunchServices 重新激活目标应用 —— 系统把它当成一次真正的应用切换，
    /// 带动画切到目标窗口所在桌面（只做一次，避免来回弹跳）。
    /// 等待约 1.6 秒仍没切成才直接切换桌面兜底（无动画）。
    func focus(_ window: AccessibleWindow, application: NSRunningApplication, intent: UUID) async throws {
        var window = window
        guard navigation.isCurrent(intent) else { throw CancellationError() }
        let own = ProcessInfo.processInfo.processIdentifier
        let source = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let pid = application.processIdentifier
        let initialSpace = currentSpace(for: window)
        let start = ProcessInfo.processInfo.systemUptime
        // 预览卡片可能来自补窗（无 AX element），或元素在刷新间隙丢失：现场用远程 token 扫描补回，
        // 否则无法把目标窗口设为 main/key，系统也就不会按目标窗口切桌。
        if window.element == nil, let number = window.windowNumber {
            let recovered = await recoverRemoteElements(pid: pid, windowIDs: [number])
            window = window.withElement(recovered[number])
        }
        actionLogger.notice("focus-start source=\(source ?? -1, privacy: .public) pid=\(pid, privacy: .public) isActive=\(application.isActive, privacy: .public) current=\(window.isOnCurrentDesktop, privacy: .public) hasElement=\(window.element != nil, privacy: .public) wid=\(window.windowNumber ?? 0, privacy: .public) space=\(window.locationSpaceID ?? 0, privacy: .public) initial=\(initialSpace ?? 0, privacy: .public) display=\(window.locationDisplayID ?? "", privacy: .public)")

        try requestFront(window, application: application)
        actionLogger.notice("focus-submitted")

        let tuning = FocusTuning()
        var reactivated = false
        do {
            for attempt in 0..<tuning.maximumAttempts {
                try await Task.sleep(for: tuning.pollInterval)
                guard navigation.isCurrent(intent), !application.isTerminated, AXIsProcessTrusted() else { throw CancellationError() }
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
                let space = currentSpace(for: window)
                let confirmed = front == pid && (window.locationSpaceID == nil || space == window.locationSpaceID)
                    ? confirmsFocus(window, pid: pid) : false
                actionLogger.notice("focus-attempt attempt=\(attempt, privacy: .public) front=\(front ?? -1, privacy: .public) space=\(space ?? 0, privacy: .public) target=\(window.locationSpaceID ?? 0, privacy: .public) spaceMatches=\(window.locationSpaceID == nil || space == window.locationSpaceID, privacy: .public) confirmed=\(confirmed, privacy: .public)")
                let observation = FocusObservation(attempt: attempt, frontmostPID: front, currentSpaceID: space,
                                                   targetSpaceID: window.locationSpaceID, confirmed: confirmed,
                                                   sourcePID: source, ownPID: own, targetPID: pid,
                                                   initialSpaceID: initialSpace, reactivated: reactivated)
                switch FocusDecision.decide(observation, tuning: tuning) {
                case .succeeded:
                    actionLogger.notice("focus-success attempt=\(attempt, privacy: .public)")
                    return
                case .cancel:
                    throw CancellationError()
                case .reactivate:
                    reactivated = true
                    try await reactivateTarget(window, application: application, intent: intent, tuning: tuning)
                case .resubmit:
                    try? requestFront(window, application: application)
                case .directSpaceSwitch:
                    try await switchSpaceDirectly(for: window, application: application, expectedFront: front,
                                                  attempt: attempt, since: start, intent: intent, tuning: tuning)
                case .keepWaiting:
                    break
                }
            }
        } catch {
            // 取消/失败时若前台停在 DockHover 自己身上，把它还给目标应用。
            if reactivated, NSWorkspace.shared.frontmostApplication?.processIdentifier == own {
                _ = application.activate(options: [.activateIgnoringOtherApps])
            }
            throw error
        }
        actionLogger.notice("focus-failed pid=\(pid, privacy: .public)")
        throw WindowActionError.failed
    }

    /// 让无窗口的本应用先成为前台，再经 LaunchServices 重新激活目标应用：
    /// 系统把它当成一次真正的应用切换，按刚断言的目标窗口所在桌面带动画切过去。
    private func reactivateTarget(_ window: AccessibleWindow, application: NSRunningApplication,
                                  intent: UUID, tuning: FocusTuning) async throws {
        let own = ProcessInfo.processInfo.processIdentifier
        try requestFront(window, application: application)
        let bringToFront = ownApplicationActivator
        let broughtToFront = await MainActor.run { bringToFront() }
        let waitStart = Date()
        if broughtToFront {
            while NSWorkspace.shared.frontmostApplication?.processIdentifier != own,
                  Date().timeIntervalSince(waitStart) < tuning.deactivationTimeout {
                try? await Task.sleep(for: tuning.deactivationPollInterval)
            }
        }
        guard navigation.isCurrent(intent) else { throw CancellationError() }
        let deactivatedFront = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
        let activated = application.activate(options: [.activateIgnoringOtherApps])
        actionLogger.notice("focus-reactivate deactivatedFront=\(deactivatedFront, privacy: .public) waited=\(Date().timeIntervalSince(waitStart), privacy: .public) activated=\(activated, privacy: .public)")
    }

    /// 等待上限已到：确认没有新的用户输入后直接切到目标桌面，再重新断言窗口前置（无动画兜底）。
    private func switchSpaceDirectly(for window: AccessibleWindow, application: NSRunningApplication,
                                     expectedFront: pid_t?, attempt: Int, since start: TimeInterval,
                                     intent: UUID, tuning: FocusTuning) async throws {
        guard navigation.isCurrent(intent), !hasNewInput(since: start),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == expectedFront else { throw CancellationError() }
        let current = currentSpace(for: window)
        if let target = window.locationSpaceID, target != current, let display = window.locationDisplayID {
            guard let number = window.windowNumber, DisplaySpaces.windowIDs(onSpace: target).contains(number),
                  DisplaySpaces.snapshots().contains(where: { $0.displayID == display && $0.spaces.contains(where: { $0.id == target && $0.isDesktop }) }) else {
                throw CancellationError()
            }
            actionLogger.notice("focus-fallback-space attempt=\(attempt, privacy: .public) target=\(target, privacy: .public) current=\(current ?? 0, privacy: .public)")
            await MainActor.run {
                if self.navigation.isCurrent(intent) { DisplaySpaces.activateSpace(target, onDisplay: display) }
            }
            try await Task.sleep(for: tuning.directSpaceSettle)
        }
        guard navigation.isCurrent(intent), !hasNewInput(since: start) else { throw CancellationError() }
        try requestFront(window, application: application)
    }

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
        for round in 0..<maximumRounds {
            if try promoteInWindowServer(window, application: application) {
                submitted = true
            }
            if let element = window.element {
                if promoteWithAccessibility(element, round: round) {
                    submitted = true
                    break
                }
                usleep(FocusTuning().promotionRetryDelayMicroseconds)
            } else if submitted {
                break
            }
        }

        if !submitted {
            // 没有窗口号或窗口服务层前置均失败时，退回公开激活。
            let activated = application.activate(options: [.activateIgnoringOtherApps])
            actionLogger.notice("submit-activate fallback result=\(activated, privacy: .public)")
            submitted = activated
        }
        actionLogger.notice("submit-result submitted=\(submitted, privacy: .public)")
        guard submitted else { throw WindowActionError.failed }
        return submitted
    }

    /// 窗口服务层前置：确认窗口仍属于该进程后，把进程与窗口提到前台并投递合成 key 事件。
    private func promoteInWindowServer(_ window: AccessibleWindow, application: NSRunningApplication) throws -> Bool {
        guard let number = window.windowNumber else { return false }
        var raw = UnsafeRawPointer(bitPattern: UInt(number))
        let numbers = CFArrayCreate(nil, &raw, 1, nil)
        let descriptions = CGWindowListCreateDescriptionFromArray(numbers) as? [[CFString: Any]]
        guard (descriptions?.first?[kCGWindowOwnerPID] as? NSNumber)?.int32Value == application.processIdentifier else {
            throw WindowActionError.disappeared
        }
        let outcome = WindowServerFront.promote(pid: application.processIdentifier, windowID: number)
        actionLogger.notice("submit-setfront psn=\(outcome.processStatus, privacy: .public) result=\(outcome.frontStatus?.rawValue ?? -1, privacy: .public) wid=\(number, privacy: .public)")
        return outcome.succeeded
    }

    /// 辅助功能层前置：把窗口 raise 并设为 main。
    private func promoteWithAccessibility(_ element: AXUIElement, round: Int) -> Bool {
        let raised = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        let main = AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        actionLogger.notice("submit-ax attempt=\(round, privacy: .public) raise=\(raised.rawValue, privacy: .public) main=\(main.rawValue, privacy: .public)")
        return raised == .success || main == .success
    }

    /// 目标窗口的键盘焦点是否确实落在它身上。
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

    /// 窗口所在显示器当前的 Space。
    private func currentSpace(for window: AccessibleWindow) -> UInt64? {
        guard let id = window.locationDisplayID else { return nil }
        return DisplaySpaces.snapshots().first { $0.displayID == id }?.currentSpaceID
    }

    /// 激活流程开始后是否出现了新的用户输入（有则放弃后续兜底动作）。
    private func hasNewInput(since start: TimeInterval) -> Bool {
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        return [CGEventType.leftMouseDown, .rightMouseDown, .keyDown].contains {
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < elapsed
        }
    }
}
