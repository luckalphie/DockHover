import Foundation

/// 系统切换台前调度时窗口列表会短暂抖动，等关闭状态稳定后只恢复一次。
struct StageManagerTransition {
    private(set) var enabled = false
    private var recoveryAt: TimeInterval?

    static func read() -> Bool? {
        var valid = DarwinBoolean(false)
        let value = CFPreferencesGetAppBooleanValue("GloballyEnabled" as CFString, "com.apple.WindowManager" as CFString, &valid)
        return valid.boolValue ? value : nil
    }

    mutating func observe(_ value: Bool?, now: TimeInterval) {
        guard let value, value != enabled else { return }
        enabled = value
        recoveryAt = value ? nil : now + ThumbnailRefreshPolicy.stageSettle
    }

    mutating func takeRecovery(now: TimeInterval) -> Bool {
        guard let recoveryAt, now >= recoveryAt else { return false }
        self.recoveryAt = nil
        return true
    }
}

/// 复用现有界面时钟，无独立定时器。弹出面板前强制核对。
@MainActor
final class StageManagerMonitor {
    private let store: ThumbnailStore
    private var transition = StageManagerTransition()
    private var nextCheck: TimeInterval = 0
    init(store: ThumbnailStore) { self.store = store }

    func invalidate() { nextCheck = 0 }

    func check(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        transition.observe(StageManagerTransition.read(), now: now)
        store.stageManagerEnabled = transition.enabled
        nextCheck = now + 2
    }

    func shouldRecover(now: TimeInterval, busy: Bool) -> Bool {
        if now >= nextCheck { check(now: now) }
        guard !busy, transition.takeRecovery(now: now) else { return false }
        check(now: now)
        return !transition.enabled
    }
}
