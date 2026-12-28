import ApplicationServices
import CoreGraphics
import Foundation
import os

/// 窗口标识：优先用稳定的窗口号，极少数没有窗口号的窗口退回 AX 元素。
/// AX 引用和 AccessibleWindow 一样仅作为不可变标识在线程间传递。
enum WindowKey: Hashable, @unchecked Sendable {
    case windowNumber(CGWindowID)
    case accessibility(AXUIElement)
}

/// 预览与切换器共用的缩略图存储。
/// 只负责存取、容量淘汰、尺寸匹配与清理，不关心谁在截图、谁在观察。
/// 两端持有同一实例：预览侧负责前台窗口的事件截图，切换器按需补齐其余窗口。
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

    var maxEntries = 30 { didSet { prune() } }
    var maxBytes = 40 * 1024 * 1024 { didSet { prune() } }
    private var accessOrder: [WindowKey] = []
    private(set) var generation = UUID()

    var byteCount: Int {
        entries.values.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }
    }

    struct Request: Hashable {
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
    private(set) var attempts = 0
    private(set) var hits = 0
    private(set) var misses = 0
    private var totalDuration: TimeInterval = 0
    private let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "ThumbnailCache")

    func recordLookup(hit: Bool) {
        if hit { hits += 1 } else { misses += 1 }
    }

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
        if failure.state == .protected, case .windowNumber(let number) = key {
            if case .shareable = WindowSharingCheck.check(windowNumber: number, pid: pid) {
                failures[request] = nil
                return nil
            }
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
        attempts += 1
        totalDuration += now - started
        if attempts % 20 == 0 {
            let rate = hits * 100 / max(1, hits + misses)
            let mean = Int(totalDuration * 1000 / Double(attempts))
            logger.info("captures=\(self.attempts) meanMs=\(mean) cacheHitPercent=\(rate)")
        }
        guard result.state == .unavailable || result.failure != nil || result.state == .protected else { return }
        let protected = result.state == .protected
        if protected, entries[request.key]?.pid == request.pid {
            entries[request.key] = nil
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

    private var entries: [WindowKey: Entry] = [:]

    var count: Int { entries.count }

    func entry(for key: WindowKey, pid: pid_t) -> Entry? {
        guard let entry = entries[key], entry.pid == pid else { return nil }
        touch(key)
        return entry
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
        guard image.height > 0, image.bytesPerRow <= maxBytes / image.height,
              !WindowCapture.isLikelyBlank(image) else { return false }
        if let existing = entries[key], existing.pid == pid {
            guard time >= existing.capturedAt, !isCorrected || existing.isCorrected else { return false }
        }
        let request = Request(key: key, pid: pid)
        failures[request] = nil
        if let change = dirty[request], change.time > time {
            dirty[request] = Change(time: change.time, due: time + ThumbnailEvent.click.interval)
        } else { dirty[request] = nil }
        entries[key] = Entry(image: image, pid: pid, capturedAt: time, size: size, isCorrected: isCorrected)
        touch(key)
        prune()
        return entries[key] != nil
    }

    private func invalidateCaptures() {
        generation = UUID()
        coordinator.cancel { _ in true }
    }

    func removeAll() {
        invalidateCaptures()
        failures.removeAll()
        dirty.removeAll()
        entries.removeAll()
        accessOrder.removeAll()
    }

    /// 应用退出时清掉该进程的全部截图。
    func removeWindows(for pid: pid_t) {
        coordinator.cancel { $0.pid == pid }
        failures = failures.filter { $0.key.pid != pid }
        entries = entries.filter { $0.value.pid != pid }
        prune()
    }

    /// 清理已关闭窗口的截图：按窗口号向 WindowServer 查询是否仍存在。
    /// 查询失败时保守返回，不误删；AX key 条目由应用退出通知清理。
    func removeClosedWindows(query: ([CGWindowID]) -> Set<CGWindowID>? = ThumbnailStore.liveWindowIDs) {
        let numbers = Set(entries.keys).union(coordinator.requests.map(\.key)).union(failures.keys.map(\.key)).compactMap { key -> CGWindowID? in
            guard case .windowNumber(let number) = key, number != 0 else { return nil }
            return number
        }
        guard !numbers.isEmpty, let live = query(numbers) else { return }
        coordinator.cancel { request in
            if case .windowNumber(let number) = request.key { return !live.contains(number) }
            return false
        }
        failures = failures.filter { request, _ in
            if case .windowNumber(let id) = request.key { return live.contains(id) }
            return true
        }
        entries = entries.filter { key, _ in
            switch key {
            case .windowNumber(let number): return live.contains(number)
            case .accessibility: return true
            }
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

    private func touch(_ key: WindowKey) {
        accessOrder.removeAll { $0 == key }
        accessOrder.append(key)
    }

    private func prune() {
        accessOrder.removeAll { entries[$0] == nil }
        while !accessOrder.isEmpty && (entries.count > maxEntries || byteCount > maxBytes) {
            entries.removeValue(forKey: accessOrder.removeFirst())
        }
        dirty = dirty.filter { request, _ in entries[request.key]?.pid == request.pid || coordinator.contains(request) }
    }
}
