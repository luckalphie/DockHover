import Foundation

extension Thumbnail {
    static func display(_ saved: Thumbnail?, minimized: Bool, requiresPermission: Bool,
                        unavailable: Bool = false) -> Thumbnail {
        if requiresPermission { return Thumbnail(image: nil, state: .permissionRequired) }
        if minimized { return Thumbnail(image: saved?.image, state: saved?.image == nil ? .minimized : .cached) }
        return saved ?? Thumbnail(image: nil, state: unavailable ? .unavailable : .loading)
    }

    var fallback: Thumbnail? { image.map { Thumbnail(image: $0, state: .cached) } }
}

/// 每个面板独立计时，共用缓存和重试规则。缓存的有效期从实际抓取时间算起。
struct ThumbnailRefreshSchedule<Key: Hashable> {
    private var attempts: [Key: (next: TimeInterval, failures: Int)] = [:]
    private var refreshInterval: TimeInterval { 5 }

    func isDue(_ id: Key, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        now >= (attempts[id]?.next ?? 0)
    }

    func nextRefresh(for id: Key) -> TimeInterval? {
        guard let next = attempts[id]?.next, next.isFinite else { return nil }
        return next
    }

    @MainActor
    mutating func prepare(_ id: Key, minimized: Bool, saved: Thumbnail?, store: ThumbnailStore?,
                          key: WindowKey?, pid: pid_t, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Thumbnail? {
        if minimized { attempts.removeValue(forKey: id) }
        guard isDue(id, now: now), let store, let key, let entry = store.entry(for: key, pid: pid) else { return saved }
        let cached = Thumbnail(image: entry.image, state: .cached)
        let next = entry.capturedAt + min(refreshInterval, store.ttl)
        if !minimized, store.isFresh(entry, now: now), next > now {
            attempts[id] = (next, 0)
            return cached
        }
        return saved?.image != nil ? saved : cached
    }

    func shouldCapture(_ id: Key, minimized: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        !minimized && isDue(id, now: now)
    }

    mutating func record(_ id: Key, success: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let failures = success ? 0 : (attempts[id]?.failures ?? 0) + 1
        let delay: TimeInterval = success ? refreshInterval : (failures > 2 ? .infinity : Double(failures))
        attempts[id] = (now + delay, failures)
    }

    mutating func finish(_ id: Key, result: Thumbnail, previous: Thumbnail?) -> Thumbnail {
        let success = result.state == .ready || result.state == .corrected
        record(id, success: success)
        if success || result.state == .permissionRequired || result.image != nil { return result }
        return previous?.fallback ?? result
    }

    mutating func retain(_ ids: Set<Key>) {
        attempts = attempts.filter { ids.contains($0.key) }
    }
}
