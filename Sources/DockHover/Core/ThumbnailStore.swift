import ApplicationServices
import CoreGraphics
import Foundation

/// 窗口标识：优先用稳定的窗口号，极少数没有窗口号的窗口退回 AX 元素。
/// AX 引用和 AccessibleWindow 一样仅作为不可变标识在线程间传递。
enum WindowKey: Hashable, @unchecked Sendable {
    case windowNumber(CGWindowID)
    case accessibility(AXUIElement)
}

/// 预览与切换器共用的缩略图存储。
/// 协调图像缓存、更新条件和窗口生命周期，对两个面板提供同一入口。
@MainActor
final class ThumbnailStore {
    struct Entry {
        let image: CGImage
        let pid: pid_t
        let capturedAt: TimeInterval
        let size: CGSize?
        /// 仅供缓存判断替换优先级，面板命中时统一显示为正常预览。
        let isCorrected: Bool

        func refreshAfter(activation: Bool) -> TimeInterval {
            capturedAt + (activation && isCorrected ? 0 : (activation ? ThumbnailEvent.activation : .click).interval)
        }

        func satisfiesForegroundEvent(_ eventAt: TimeInterval) -> Bool {
            eventAt == 0 || (!isCorrected && capturedAt >= eventAt)
        }
    }

    private let cache = ThumbnailCache()
    private var entries: [WindowKey: Entry] { cache.entries }
    var maxEntries: Int {
        get { cache.maxEntries }
        set { cache.maxEntries = newValue; prune() }
    }
    var maxBytes: Int {
        get { cache.maxBytes }
        set { cache.maxBytes = newValue; prune() }
    }
    var byteCount: Int { cache.byteCount }
    private(set) var generation = UUID()

    struct Request: Hashable, Sendable {
        let key: WindowKey
        let pid: pid_t
    }

    private struct Failure {
        let state: ThumbnailState
        let size: CGSize?
        let blank: Bool
        let attemptedAt: TimeInterval
        let foreground: Bool
        let retryAfter: TimeInterval
    }

    private var failures: [Request: Failure] = [:]
    var stageManagerEnabled = false

    /// 只在切换动画结束后调用。废弃旧请求，防止迟到的空白结果重新封锁窗口。
    func recoverAfterStageManager(candidates: [Request] = []) -> [pid_t: Set<CGWindowID>] {
        var targets: [pid_t: Set<CGWindowID>] = [:]
        func collect(_ request: Request) {
            guard failures[request]?.state != .protected, case .windowNumber(let id) = request.key else { return }
            if let entry = entries[request.key], entry.pid == request.pid, !entry.isCorrected { return }
            targets[request.pid, default: []].insert(id)
        }
        for (request, failure) in failures where failure.state != .protected { collect(request) }
        failures = failures.filter { $0.value.state == .protected }
        for (key, entry) in entries where entry.isCorrected {
            let request = Request(key: key, pid: entry.pid)
            dirty[request] = Change(time: ProcessInfo.processInfo.systemUptime, due: 0)
            collect(request)
        }
        for request in coordinator.requests + candidates { collect(request) }
        invalidateCaptures()
        return targets
    }
    private struct Change {
        let time: TimeInterval
        let due: TimeInterval
    }
    private var dirty: [Request: Change] = [:]
    private var metrics = ThumbnailCaptureMetrics()
    var attempts: Int { metrics.attempts }
    func recordLookup(_ lookup: ThumbnailCaptureMetrics.Lookup) { metrics.record(lookup) }

    func markChanged(_ key: WindowKey, pid: pid_t, event: ThumbnailEvent = .input, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let request = Request(key: key, pid: pid)
        // 只有经过焦点确认的前台点击才能重试空白图；保留临时错误冷却与受保护状态。
        if let failure = failures[request], failure.state != .protected,
           event == .activation || (event == .click && failure.blank),
           !failure.foreground || now >= failure.attemptedAt + event.interval {
            failures[request] = nil
        }
        if entries[key]?.pid == pid || coordinator.contains(request) {
            let due = entries[key]?.refreshAfter(activation: event == .activation) ?? 0
            dirty[request] = Change(time: now, due: min(dirty[request]?.due ?? .infinity, due))
        }
    }

    func needsRefresh(_ key: WindowKey, pid: pid_t, now: TimeInterval) -> Bool {
        now >= (dirty[Request(key: key, pid: pid)]?.due ?? .infinity)
    }

    func blocked(_ key: WindowKey, pid: pid_t, size: CGSize?, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> ThumbnailState? {
        let request = Request(key: key, pid: pid)
        guard let failure = failures[request] else { return nil }
        if failure.state == .protected {
            scheduleWindowCheck()
            return .protected
        }
        if now >= failure.retryAfter || Self.sizeChanged(failure.size, size) {
            failures[request] = nil
            return nil
        }
        return failure.state
    }

    private func completed(_ result: Thumbnail, request: Request, size: CGSize?, started: TimeInterval, foreground: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        metrics.finish(duration: now - started)
        guard result.state == .unavailable || result.failure != nil || result.state == .protected else { return }
        let protected = result.state == .protected
        if protected, entries[request.key]?.pid == request.pid {
            cache.remove { key, entry in key == request.key && entry.pid == request.pid }
            prune()
        }
        // 空白图等待窗口事件；普通临时错误仅在冷却后按需重试。
        if failures.count >= 256, let oldest = failures.min(by: { $0.value.attemptedAt < $1.value.attemptedAt })?.key {
            failures[oldest] = nil
        }
        let cooldown = ThumbnailRefreshPolicy.cooldown(blank: result.failure == .blank, stageManager: stageManagerEnabled)
        failures[request] = Failure(state: protected ? .protected : .unavailable, size: size,
                                    blank: result.failure == .blank, attemptedAt: started, foreground: foreground, retryAfter: protected ? .infinity : now + cooldown)
    }

    private let coordinator: ThumbnailCaptureCoordinator
    init(coordinator: ThumbnailCaptureCoordinator = ThumbnailCaptureCoordinator()) { self.coordinator = coordinator }
    var backgroundPaused: Bool {
        get { coordinator.paused }
        set { coordinator.paused = newValue }
    }

    func captureOnce(priority: ThumbnailCaptureCoordinator.Priority = .visible, key: WindowKey, pid: pid_t, size: CGSize?,
                     capture: @escaping @MainActor () async -> Thumbnail) async -> Thumbnail? {
        guard !Task.isCancelled else { return nil }
        let request = Request(key: key, pid: pid)
        if let state = blocked(key, pid: pid, size: size) { return Thumbnail(image: nil, state: state) }
        return await coordinator.captureOnce(request, size: size, priority: priority, completed: { [weak self] result, started in
            self?.completed(result, request: request, size: size, started: started, foreground: priority == .foreground)
        }, capture: capture)
    }

    nonisolated static func sizeChanged(_ old: CGSize?, _ new: CGSize?) -> Bool {
        guard let old, let new, old.width > 0, old.height > 0, new.width > 0, new.height > 0 else { return false }
        return abs(old.width - new.width) >= 1 || abs(old.height - new.height) >= 1
    }


    var count: Int { entries.count }

    func entry(for key: WindowKey, pid: pid_t) -> Entry? {
        cache.entry(for: key, pid: pid)
    }

    func matchesSize(_ entry: Entry, size: CGSize?) -> Bool {
        !Self.sizeChanged(entry.size, size)
    }

    func thumbnail(for key: WindowKey, pid: pid_t) -> Thumbnail? {
        guard let entry = entry(for: key, pid: pid) else { return nil }
        return Thumbnail(image: entry.image, state: .cached)
    }

    /// 写入已完成的截图；失败或未就绪的结果不缓存。
    @discardableResult
    func store(_ thumbnail: Thumbnail, key: WindowKey, pid: pid_t, size: CGSize? = nil,
               at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard thumbnail.state == .ready || thumbnail.state == .corrected, let image = thumbnail.image else { return false }
        return store(image: image, key: key, pid: pid, size: size, isCorrected: thumbnail.state == .corrected, at: thumbnail.captureStartedAt ?? time)
    }

    @discardableResult
    func store(image: CGImage, key: WindowKey, pid: pid_t, size: CGSize? = nil, isCorrected: Bool = false,
               at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        let entry = Entry(image: image, pid: pid, capturedAt: time, size: size, isCorrected: isCorrected)
        guard cache.insert(entry, for: key) else { return false }
        let request = Request(key: key, pid: pid)
        failures[request] = nil
        if let change = dirty[request], change.time > time {
            dirty[request] = Change(time: change.time, due: time + ThumbnailEvent.click.interval)
        } else { dirty[request] = nil }
        prune()
        return entries[key] != nil
    }

    private func invalidateCaptures() {
        windowCheck?.cancel()
        windowCheck = nil
        generation = UUID()
        coordinator.cancel { _ in true }
    }

    func removeAll() {
        invalidateCaptures()
        failures.removeAll()
        dirty.removeAll()
        cache.remove { _, _ in true }
    }

    /// 应用退出时清掉该进程的全部截图。
    func removeWindows(for pid: pid_t) {
        coordinator.cancel { $0.pid == pid }
        failures = failures.filter { $0.key.pid != pid }
        cache.remove { _, entry in entry.pid == pid }
        prune()
    }

    /// 清理已关闭窗口的截图：按窗口号向 WindowServer 查询是否仍存在。
    /// 查询失败时保守返回，不误删；AX key 条目由应用退出通知清理。
    private var windowNumbers: [CGWindowID] {
        Set(entries.keys).union(coordinator.requests.map(\.key)).union(failures.keys.map(\.key)).compactMap { key -> CGWindowID? in
            guard case .windowNumber(let number) = key, number != 0 else { return nil }
            return number
        }
    }

    private var windowCheck: Task<Void, Never>?

    /// 合并并发清理；只删除查询开始时已存在、且确认关闭的窗口。
    func scheduleWindowCheck() {
        guard windowCheck == nil else { return }
        let numbers = windowNumbers
        guard !numbers.isEmpty else { return }
        let token = generation
        let protected = failures.filter { $0.value.state == .protected }
        windowCheck = Task { [weak self] in
            let (live, released) = await Self.inspect(numbers, protected: Array(protected.keys))
            guard let self, token == generation, !Task.isCancelled else { return }
            windowCheck = nil
            if let live { removeClosed(Set(numbers).subtracting(live)) }
            for request in released where failures[request]?.attemptedAt == protected[request]?.attemptedAt {
                failures[request] = nil
            }
        }
    }

    @concurrent
    private static func inspect(_ numbers: [CGWindowID], protected: [Request]) async -> (Set<CGWindowID>?, [Request]) {
        let live = liveWindowIDs(numbers)
        let released = protected.filter { request in
            guard case .windowNumber(let number) = request.key else { return false }
            if case .shareable = WindowSharingCheck.check(windowNumber: number, pid: request.pid) { return true }
            return false
        }
        return (live, released)
    }

    func removeClosedWindows(query: ([CGWindowID]) -> Set<CGWindowID>?) {
        let numbers = windowNumbers
        guard !numbers.isEmpty, let live = query(numbers) else { return }
        removeClosed(Set(numbers).subtracting(live))
    }

    private func removeClosed(_ closed: Set<CGWindowID>) {
        guard !closed.isEmpty else { return }
        coordinator.cancel { request in
            if case .windowNumber(let number) = request.key { return closed.contains(number) }
            return false
        }
        failures = failures.filter { request, _ in
            if case .windowNumber(let id) = request.key { return !closed.contains(id) }
            return true
        }
        cache.remove { key, _ in
            if case .windowNumber(let number) = key { return closed.contains(number) }
            return false
        }
        prune()
    }

    nonisolated static func liveWindowIDs(_ numbers: [CGWindowID]) -> Set<CGWindowID>? {
        let ids = numbers.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        let array = ids.withUnsafeBufferPointer {
            CFArrayCreate(nil, UnsafeMutablePointer(mutating: $0.baseAddress), $0.count, nil)
        }
        guard let descriptions = CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]] else { return nil }
        return Set(descriptions.compactMap { item -> CGWindowID? in
            (item[kCGWindowNumber] as? NSNumber).map { CGWindowID($0.uint32Value) }
        })
    }

    private func prune() {
        dirty = dirty.filter { request, _ in entries[request.key]?.pid == request.pid || coordinator.contains(request) }
    }
}
