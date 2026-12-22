import AppKit
import ApplicationServices
import Darwin
import os

/// 取消令牌：每次导航动作开始前刷新，异步流程持有自己的 token 判断是否已被新的动作取代。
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

    /// 目标窗口的前置流程是否还值得继续：前台必须仍是发起方或目标方，
    /// 且当前桌面还停留在起始桌面或目标桌面（没有切去别处）。
    static func mayRetry(source: pid_t?, target: pid_t, front: pid_t?, initialSpace: UInt64?,
                         targetSpace: UInt64?, currentSpace: UInt64?) -> Bool {
        guard let front, front == source || front == target else { return false }
        guard let targetSpace else { return true }
        return currentSpace != nil && (currentSpace == initialSpace || currentSpace == targetSpace)
    }
}
