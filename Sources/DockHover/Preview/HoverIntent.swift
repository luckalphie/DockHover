import CoreGraphics
import Foundation

struct HoverIntent {
    private(set) var candidate: Int32?
    private(set) var enteredAt: TimeInterval = 0
    private(set) var lastInsideAt: TimeInterval = 0
    private(set) var suppressed: Int32?
    /// 整块 Dock 都暂时不响应悬停，直到指针离开触发动作时的位置。
    private(set) var suppressedUntilExit = false
    private(set) var suppressOrigin: CGPoint?
    /// 系统菜单（如 Dock 图标右键菜单）是否处于打开状态，以及被右键的 Dock 图标（若有）。
    /// 菜单打开期间不冻结整块 Dock：被右键的图标禁止预览，其他图标照常计时，
    /// 由调用方在显示它们的预览前先关掉菜单。
    private(set) var menuOpen = false
    private(set) var menuOwner: Int32?

    mutating func update(candidate newCandidate: Int32?, insidePanel: Bool, now: TimeInterval) {
        if insidePanel {
            lastInsideAt = now
            return
        }
        // suppressedUntilExit 的解除由调用方用指针相对抑制锚点的位移判断，
        // 不能靠 candidate == nil 解除：切桌面时 Dock 的 AX 查询可能短暂返回 nil。
        if newCandidate != suppressed { suppressed = nil }
        if newCandidate != candidate {
            candidate = newCandidate
            enteredAt = now
        }
        if newCandidate != nil { lastInsideAt = now }
    }

    func isReady(now: TimeInterval, delay: TimeInterval) -> Bool {
        guard candidate != nil, !suppressedUntilExit, candidate != suppressed, now - enteredAt >= delay else { return false }
        // 菜单打开时只拦下被右键的那个图标；其他图标可以就绪，由调用方先关闭菜单再显示。
        if menuOpen, candidate == menuOwner { return false }
        return true
    }

    func shouldDismiss(now: TimeInterval, grace: TimeInterval = 0.32) -> Bool {
        now - lastInsideAt >= grace
    }

    mutating func suppressUntilExit() { suppressed = candidate }
    /// 抑制整个 Dock 的悬停。记录触发动作时的指针位置：点击卡片时指针在面板上（不在 Dock 图标上），
    /// 面板消失、桌面切换期间指针也不动，所以解除条件必须是「指针离开这个位置」，
    /// 而不能是「指针不在 Dock 图标上」——后者在触发瞬间就成立，抑制会立刻失效。
    mutating func suppressAllUntilExit(at point: CGPoint) {
        suppressedUntilExit = true
        suppressOrigin = point
    }

    /// 记录系统右键菜单已打开：`owner` 是被右键的图标（右键落在 Dock 空白或分隔线时为 nil）。
    /// 菜单关闭由调用方显式 `endMenu()`；不会按位移解除，因为菜单期间指针会在菜单项间移动。
    mutating func beginMenu(owner: Int32?) {
        menuOpen = true
        menuOwner = owner
    }

    mutating func endMenu() {
        menuOpen = false
        menuOwner = nil
    }

    /// 解除整块抑制，同时清掉旧的候选与按图标抑制，
    /// 让解除后的悬停重新计满延迟，而不是沿用抑制期间累计的时间立刻弹出。
    mutating func clearSuppressedUntilExit(now: TimeInterval) {
        guard suppressedUntilExit else { return }
        suppressedUntilExit = false
        suppressOrigin = nil
        suppressed = nil
        candidate = nil
        enteredAt = now
    }

    /// 更新整块抑制：指针离开锚点超过 `threshold` 时解除，并让后续悬停重新计满延迟。
    /// 返回是否刚刚解除抑制。
    @discardableResult
    mutating func updateSuppression(at point: CGPoint, now: TimeInterval, threshold: CGFloat = 12) -> Bool {
        guard suppressedUntilExit, let origin = suppressOrigin else { return false }
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        guard dx * dx + dy * dy >= threshold * threshold else { return false }
        clearSuppressedUntilExit(now: now)
        return true
    }

    mutating func reset() { self = HoverIntent() }
}
