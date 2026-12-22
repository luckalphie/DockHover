import Foundation

/// 窗口激活流程的轮询与重试参数，集中管理，避免散落在循环里的魔法数字。
struct FocusTuning: Sendable {
    /// 轮询前台/桌面的间隔。
    var pollInterval: Duration = .milliseconds(80)
    /// 最大轮询轮数；全部用完仍未确认则报失败。
    var maximumAttempts = 24
    /// 第几轮起允许执行「失活再激活」来带动画切桌。
    var reactivateMinimumAttempt = 1
    /// 周期性重提交前置请求的起始轮次、步长与截止轮次（不含）。
    var resubmitFirstAttempt = 2
    var resubmitStride = 3
    var resubmitLastAttempt = 18
    /// 等待本应用真正成为前台的时长上限与轮询间隔。
    var deactivationTimeout: TimeInterval = 0.6
    var deactivationPollInterval: Duration = .milliseconds(30)
    /// 超过该轮次仍未切桌时，直接切 Space 兜底（无动画）。
    var directSpaceSwitchAttempt = 20
    /// 直接切 Space 后等候系统落定的时间。
    var directSpaceSettle: Duration = .milliseconds(80)
    /// 辅助功能层前置失败后重试前的等待（微秒）。
    var promotionRetryDelayMicroseconds: UInt32 = 50_000
}

/// 一次轮询得到的现场快照（纯数据，便于单测）。
struct FocusObservation: Equatable, Sendable {
    let attempt: Int
    let frontmostPID: pid_t?
    let currentSpaceID: UInt64?
    let targetSpaceID: UInt64?
    let confirmed: Bool
    let sourcePID: pid_t?
    let ownPID: pid_t
    let targetPID: pid_t
    let initialSpaceID: UInt64?
    let reactivated: Bool
}

/// 根据现场快照决定下一步动作。
enum FocusStep: Equatable, Sendable {
    /// 前台为目标应用、桌面为目标桌面、且焦点确认在目标窗口：结束。
    case succeeded
    /// 跨桌面但桌面还没切：失活本应用再重新激活目标应用，让系统带动画切桌（只做一次）。
    case reactivate
    /// 周期性重提交前置请求（目标应用偶尔忽略首次前置）。
    case resubmit
    /// 等太久了：直接切到目标桌面并重新断言窗口前置。
    case directSpaceSwitch
    case keepWaiting
    /// 前台被别的应用抢走，或桌面切去了无关位置：放弃本次激活。
    case cancel
}

enum FocusDecision {
    static func decide(_ observation: FocusObservation, tuning: FocusTuning = FocusTuning()) -> FocusStep {
        let frontIsTarget = observation.frontmostPID == observation.targetPID
        let spaceMatches = observation.targetSpaceID == nil || observation.currentSpaceID == observation.targetSpaceID
        if frontIsTarget, spaceMatches, observation.confirmed {
            return .succeeded
        }
        // 失活中间态（前台是本应用自己）不算被别的应用抢走；桌面已到位后前台短暂变化也继续等。
        let transientSelf = observation.reactivated && observation.frontmostPID == observation.ownPID
        // 读不到当前桌面时无法判断是否已切走，不按“被抢走”取消，继续观察。
        let unknownSpace = observation.targetSpaceID != nil && observation.currentSpaceID == nil
        let canContinue = spaceMatches || transientSelf || unknownSpace ||
            NavigationIntent.mayRetry(source: observation.sourcePID, target: observation.targetPID,
                                      front: observation.frontmostPID, initialSpace: observation.initialSpaceID,
                                      targetSpace: observation.targetSpaceID, currentSpace: observation.currentSpaceID)
        guard canContinue else { return .cancel }

        // 跨桌面且目标应用已在前台、桌面没跟着切：单靠前置不产生「应用切换」，系统不会切桌；
        // 需要失活再激活一次。只做一次，避免来回弹跳。
        if !observation.reactivated, frontIsTarget,
           let target = observation.targetSpaceID, observation.currentSpaceID != target,
           observation.attempt >= tuning.reactivateMinimumAttempt {
            return .reactivate
        }
        // 失活再激活之后不再周期性重提交：转场中对刚激活的窗口重发前置会把切换打断。
        if !observation.reactivated, observation.targetSpaceID != nil, !spaceMatches {
            let resubmittable = observation.attempt >= tuning.resubmitFirstAttempt
                && observation.attempt < tuning.resubmitLastAttempt
                && (observation.attempt - tuning.resubmitFirstAttempt) % tuning.resubmitStride == 0
            if resubmittable { return .resubmit }
        }
        if observation.attempt == tuning.directSpaceSwitchAttempt { return .directSpaceSwitch }
        return .keepWaiting
    }
}
