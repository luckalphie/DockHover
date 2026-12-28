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

/// 每个面板独立计时，共用缓存和重试规则。成功后仅在尺寸变化或新会话时重新判断。
struct ThumbnailRefreshSchedule<Key: Hashable> {
    private var attempts: [Key: (next: TimeInterval, failures: Int)] = [:]
    private var measured = Set<Key>()
    private var sizes: [Key: CGSize] = [:]

    func isDue(_ id: Key, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        now >= (attempts[id]?.next ?? 0)
    }

    func nextRefresh(for id: Key) -> TimeInterval? {
        guard let next = attempts[id]?.next, next.isFinite else { return nil }
        return next
    }

    @MainActor
    mutating func prepare(_ id: Key, minimized: Bool, saved: Thumbnail?, store: ThumbnailStore?,
                          key: WindowKey?, pid: pid_t, size: CGSize? = nil, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Thumbnail? {
        if minimized || ThumbnailStore.sizeChanged(sizes[id], size) { attempts.removeValue(forKey: id) }
        if !minimized, let size { sizes[id] = size }
        if saved == nil, attempts[id]?.failures == 0 { attempts.removeValue(forKey: id) }
        guard isDue(id, now: now) else { return saved }
        guard let store, let key else { return saved?.fallback ?? saved }
        let firstLookup = measured.insert(id).inserted
        if let state = store.blocked(key, pid: pid, size: size, now: now) {
            if firstLookup { store.recordLookup(.blocked) }
            attempts[id] = (.infinity, 1)
            if state == .protected { return Thumbnail(image: nil, state: state) }
            return store.thumbnail(for: key, pid: pid) ?? saved?.fallback ?? Thumbnail(image: nil, state: state)
        }
        guard let entry = store.entry(for: key, pid: pid) else {
            if firstLookup { store.recordLookup(.missing) }
            return saved?.fallback ?? saved
        }
        let usable = !minimized && store.matchesSize(entry, size: size)
        if firstLookup { store.recordLookup(usable ? .direct : .fallback) }
        if usable {
            if !store.needsRefresh(key, pid: pid, now: now) { attempts[id] = (.infinity, 0) }
            return Thumbnail(image: entry.image, state: .ready)
        }
        return saved?.fallback ?? Thumbnail(image: entry.image, state: .cached)
    }

    func shouldCapture(_ id: Key, minimized: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        !minimized && isDue(id, now: now)
    }

    mutating func record(_ id: Key, success: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let failures = success ? 0 : (attempts[id]?.failures ?? 0) + 1
        let delay: TimeInterval = success ? .infinity : (failures > 2 ? .infinity : Double(failures))
        attempts[id] = (now + delay, failures)
    }

    mutating func finish(_ id: Key, result: Thumbnail, previous: Thumbnail?) -> Thumbnail {
        let success = result.state == .ready || result.state == .corrected || (result.state == .cached && result.failure == nil)
        record(id, success: success)
        if success || result.state == .permissionRequired || result.state == .protected || result.image != nil { return result }
        return previous?.fallback ?? result
    }

    mutating func retain(_ ids: Set<Key>) {
        measured.formIntersection(ids)
        sizes = sizes.filter { ids.contains($0.key) }
        attempts = attempts.filter { ids.contains($0.key) }
    }
}

/// 两个主执行器任务交替领取窗口，等待系统截图时另一项可以继续。
@MainActor
func loadPreviewBatch(count: Int, operation: @escaping @MainActor (Int) async -> Void) async {
    await withTaskGroup(of: Void.self) { group in
        for index in 0..<count {
            if index >= ThumbnailCaptureCoordinator.capacity { await group.next() }
            guard !Task.isCancelled else { break }
            group.addTask { await operation(index) }
        }
    }
}
