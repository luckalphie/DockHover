import Foundation

/// 与 WindowSwitcher v1.1.0 一致：焦点历史独立于窗口 z-order，
/// 展示时再与本次候选集合取交集。过渡期的旧焦点抑制由 ActivationCoordinator 负责。
struct WindowHistory<ID: Hashable> {
    private(set) var recent: [ID] = []
    private(set) var current: ID?
    private var lastSeen: [ID: TimeInterval] = [:]

    mutating func record(_ id: ID, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lastSeen[id] = now
        current = id
        guard recent.first != id else { return }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
    }

    /// 台前调度可能暂时隐藏窗口，保留 30 秒位置；只在完整扫描后清理历史。
    mutating func reconcile(_ available: [ID], at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        for id in available { lastSeen[id] = now }
        lastSeen = lastSeen.filter { now - $0.value <= 30 }
        recent.removeAll { lastSeen[$0] == nil }
        if let current, lastSeen[current] == nil { self.current = nil }
        var seen = Set(recent)
        for id in available where seen.insert(id).inserted { recent.append(id) }
    }

    /// 连续快速切换时只对本次快照预排目标，系统确认前不能写入历史。
    func snapshot(visible: Set<ID>, pending: ID?) -> [ID] {
        var result = recent.filter { visible.contains($0) }
        if let pending, visible.contains(pending) {
            result.removeAll { $0 == pending }
            result.insert(pending, at: 0)
        }
        return result
    }

    static func survivingSelection(_ ids: [ID], selected: Int, live: Set<ID>) -> (ids: [ID], index: Int)? {
        let remaining = ids.filter(live.contains)
        guard !remaining.isEmpty else { return nil }
        let key = ids.indices.contains(selected) ? ids[selected] : nil
        let index = key.flatMap { remaining.firstIndex(of: $0) } ?? min(max(0, selected), remaining.count - 1)
        return (remaining, index)
    }

    static func initialIndex(_ ids: [ID], current: ID?, reverse: Bool) -> Int {
        guard ids.count > 1 else { return 0 }
        if reverse { return ids.count - 1 }
        return ids.first == current ? 1 : 0
    }

    static func switchingCurrent(_ ids: [ID], pending: ID?, focused: ID?, history: ID?,
                                 belongsToFront: (ID) -> Bool) -> ID? {
        if let pending, ids.contains(pending) { return pending }
        if let focused, ids.contains(focused), belongsToFront(focused) { return focused }
        if let history, ids.contains(history), belongsToFront(history) { return history }
        return ids.first(where: belongsToFront)
    }
}
