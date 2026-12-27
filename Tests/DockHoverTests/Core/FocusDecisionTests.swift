import Darwin
import Testing
@testable import DockHover

@Suite("窗口激活决策")
struct FocusDecisionTests {
    @Test("跨桌面前置不会发送合成 key 事件")
    func crossSpacePromotionSkipsSyntheticKeyEvent() {
        #expect(WindowServerFront.shouldSendSyntheticKeyEvent(isOnCurrentDesktop: true))
        #expect(!WindowServerFront.shouldSendSyntheticKeyEvent(isOnCurrentDesktop: false))
    }

    private func observation(attempt: Int = 0, front: pid_t? = 200, space: UInt64? = 5,
                             targetSpace: UInt64? = 4, confirmed: Bool = false,
                             source: pid_t? = 100, own: pid_t = 300, target: pid_t = 200,
                             initialSpace: UInt64? = 5, reactivated: Bool = false) -> FocusObservation {
        FocusObservation(attempt: attempt, frontmostPID: front, currentSpaceID: space, targetSpaceID: targetSpace,
                         confirmed: confirmed, sourcePID: source, ownPID: own, targetPID: target,
                         initialSpaceID: initialSpace, reactivated: reactivated)
    }

    @Test("前台、桌面、焦点三者都就位才算成功")
    func succeeds() {
        #expect(FocusDecision.decide(observation(space: 4, targetSpace: 4, confirmed: true)) == .succeeded)
        // 桌面到了但焦点还没确认：继续等。
        #expect(FocusDecision.decide(observation(space: 4, targetSpace: 4, confirmed: false)) == .keepWaiting)
        // 空格桌面（同桌面激活）：不需要等桌面。
        #expect(FocusDecision.decide(observation(space: 5, targetSpace: nil, confirmed: true)) == .succeeded)
    }

    @Test("第 0 轮不做失活再激活，下一轮才触发且只触发一次")
    func reactivateTiming() {
        let atZero = observation(attempt: 0, front: 200, space: 5, targetSpace: 4)
        #expect(FocusDecision.decide(atZero) == .keepWaiting)
        let atOne = observation(attempt: 1, front: 200, space: 5, targetSpace: 4)
        #expect(FocusDecision.decide(atOne) == .reactivate)
        let alreadyDone = observation(attempt: 1, front: 200, space: 5, targetSpace: 4, reactivated: true)
        #expect(FocusDecision.decide(alreadyDone) == .keepWaiting)
    }

    @Test("失活中间态前台是本应用自己时不算被抢走")
    func transientSelfFront() {
        let reactivating = observation(attempt: 2, front: 300, space: 5, targetSpace: 4, reactivated: true)
        #expect(FocusDecision.decide(reactivating) == .keepWaiting)
        // 没走过失活流程时，前台变成无关进程才判定为被抢走。
        let stolen = observation(attempt: 2, front: 400, space: 5, targetSpace: 4)
        #expect(FocusDecision.decide(stolen) == .cancel)
    }

    @Test("目标应用一直没到前台时：第 2 轮起每 3 轮重提交一次，18 轮后停止")
    func resubmitCadence() {
        // 前台仍是发起方（目标应用尚未被带到前台），不会触发失活再激活，只能靠重提交。
        for attempt in 0..<10 {
            let step = FocusDecision.decide(observation(attempt: attempt, front: 100, space: 5, targetSpace: 4))
            let expected: FocusStep = [2, 5, 8].contains(attempt) ? .resubmit : .keepWaiting
            #expect(step == expected, "attempt \(attempt)")
        }
        // 11、14、17 仍在窗口内；18 起停止重提交。
        #expect(FocusDecision.decide(observation(attempt: 11, front: 100, space: 5, targetSpace: 4)) == .resubmit)
        #expect(FocusDecision.decide(observation(attempt: 14, front: 100, space: 5, targetSpace: 4)) == .resubmit)
        #expect(FocusDecision.decide(observation(attempt: 17, front: 100, space: 5, targetSpace: 4)) == .resubmit)
        #expect(FocusDecision.decide(observation(attempt: 18, front: 100, space: 5, targetSpace: 4)) == .keepWaiting)
        // 目标应用到了前台时优先失活再激活，不会走重提交。
        #expect(FocusDecision.decide(observation(attempt: 2, front: 200, space: 5, targetSpace: 4)) == .reactivate)
    }

    @Test("重激活之后不再重提交，等满轮次才直接切桌面兜底")
    func noResubmitAfterReactivate() {
        for attempt in 2..<20 {
            let step = FocusDecision.decide(observation(attempt: attempt, front: 200, space: 5, targetSpace: 4, reactivated: true))
            #expect(step == .keepWaiting, "attempt \(attempt)")
        }
        let fallback = observation(attempt: 20, front: 200, space: 5, targetSpace: 4, reactivated: true)
        #expect(FocusDecision.decide(fallback) == .directSpaceSwitch)
    }

    @Test("桌面到达后前台短暂不是目标应用也不取消")
    func spaceMatchesKeepsWaiting() {
        let switching = observation(attempt: 3, front: 400, space: 4, targetSpace: 4, reactivated: false)
        #expect(FocusDecision.decide(switching) == .keepWaiting)
    }

    @Test("当前桌面读取不到时不算被抢走，仍可走失活再激活")
    func unknownCurrentSpace() {
        let unknown = observation(attempt: 1, front: 200, space: nil, targetSpace: 4)
        #expect(FocusDecision.decide(unknown) == .reactivate)
    }

    @Test("桌面被切去了无关位置时放弃")
    func unrelatedSpaceCancels() {
        let jumped = observation(attempt: 3, front: 200, space: 9, targetSpace: 4, initialSpace: 5)
        #expect(FocusDecision.decide(jumped) == .cancel)
    }

    @Test("前台读不到时：桌面未到位则取消，桌面已到位则继续等待焦点确认")
    func unknownFrontBoundaries() {
        let inFlight = observation(attempt: 3, front: nil, space: 5, targetSpace: 4)
        #expect(FocusDecision.decide(inFlight) == .cancel)
        let arrived = observation(attempt: 3, front: nil, space: 4, targetSpace: 4, confirmed: true)
        #expect(FocusDecision.decide(arrived) == .keepWaiting)
    }
}
