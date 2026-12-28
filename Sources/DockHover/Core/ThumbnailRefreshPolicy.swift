import Foundation

enum ThumbnailEvent {
    case input, click, activation

    var interval: TimeInterval { self == .activation ? 5 : 10 }
}

/// 时间单位为秒。冷却结束只允许按需重试，不触发定时截图。
enum ThumbnailRefreshPolicy {
    static let clickDebounce: TimeInterval = 0.4
    static let activationDebounce: TimeInterval = 0.5
    static let stageSettle: TimeInterval = 0.8
    static let scanBudget = 4

    static func cooldown(blank: Bool, stageManager: Bool) -> TimeInterval {
        blank ? (stageManager ? 120 : 10) : 30
    }
}
