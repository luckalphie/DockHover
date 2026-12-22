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

        let tuning = focusTuning
        var reactivated = false
        do {
            for attempt in 0..<tuning.maximumAttempts {
                try await Task.sleep(for: tuning.pollInterval)
                guard navigation.isCurrent(intent), !application.isTerminated, AXIsProcessTrusted() else { throw CancellationError() }
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
                let space = currentSpace(for: window)
                let confirmed = front == pid && (window.locationSpaceID == nil || space == window.locationSpaceID)
                    ? confirmsFocus(window, pid: pid) : false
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
        _ = application.activate(options: [.activateIgnoringOtherApps])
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
}
