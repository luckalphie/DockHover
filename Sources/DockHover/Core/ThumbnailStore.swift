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
/// 只负责存取、容量淘汰、TTL 新鲜度与清理，不关心谁在截图、谁在观察。
/// 两端持有同一实例：预览侧负责前台窗口的定时截图，切换器按需补齐其余窗口。
@MainActor
final class ThumbnailStore {
    struct Entry {
        let image: CGImage
        let pid: pid_t
        let capturedAt: TimeInterval
        let size: CGSize?
    }

    var maxEntries = 30 { didSet { prune() } }
    var maxBytes = 40 * 1024 * 1024 { didSet { prune() } }
    private var accessOrder: [WindowKey] = []
    private(set) var generation = UUID()

    var byteCount: Int {
        entries.values.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }
    }

    /// 缓存图的新鲜时长；切换器超过后先显示旧图，同时在后台刷新。
    nonisolated static let lifetime: TimeInterval = 60
    var ttl = ThumbnailStore.lifetime

    private struct Request: Hashable {
        let key: WindowKey
        let pid: pid_t
    }

    private struct Flight {
        let id: UUID
        let size: CGSize?
        let task: Task<Thumbnail, Never>
        var waiters: Set<UUID>
    }

    private var flights: [Request: Flight] = [:]

    func captureOnce(key: WindowKey, pid: pid_t, size: CGSize?,
                     capture: @escaping @MainActor () async -> Thumbnail) async -> Thumbnail? {
        guard !Task.isCancelled else { return nil }
        let request = Request(key: key, pid: pid)
        let waiter = UUID()
        if let previous = flights[request], Self.sizeChanged(previous.size, size) {
            previous.task.cancel()
            flights[request] = nil
        }
        if flights[request] == nil {
            let task = Task { @MainActor in
                guard !Task.isCancelled else { return Thumbnail(image: nil, state: .unavailable) }
                return await capture()
            }
            flights[request] = Flight(id: UUID(), size: size, task: task, waiters: [])
        }
        flights[request]?.waiters.insert(waiter)
        guard let flight = flights[request] else { return nil }
        let result = await withTaskCancellationHandler {
            await flight.task.value
        } onCancel: {
            Task { @MainActor [weak self] in self?.release(request, waiter: waiter) }
        }
        defer { release(request, waiter: waiter) }
        guard !Task.isCancelled, flights[request]?.id == flight.id else { return nil }
        return result
    }

    private func release(_ request: Request, waiter: UUID) {
        guard flights[request]?.waiters.remove(waiter) != nil else { return }
        if flights[request]?.waiters.isEmpty == true {
            flights.removeValue(forKey: request)?.task.cancel()
        }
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

    func isFresh(_ entry: Entry, now: TimeInterval, size: CGSize? = nil) -> Bool {
        now - entry.capturedAt < ttl && !Self.sizeChanged(entry.size, size)
    }

    /// 读取缓存画面（不检查 TTL，调用方按需判断新鲜度）。
    func thumbnail(for key: WindowKey, pid: pid_t) -> Thumbnail? {
        guard let entry = entry(for: key, pid: pid) else { return nil }
        return Thumbnail(image: entry.image, state: .cached)
    }

    /// 写入已完成的截图；失败或未就绪的结果不缓存。
    func store(_ thumbnail: Thumbnail, key: WindowKey, pid: pid_t, size: CGSize? = nil,
               at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard thumbnail.state == .ready, let image = thumbnail.image else { return }
        store(image: image, key: key, pid: pid, size: size, at: time)
    }

    func store(image: CGImage, key: WindowKey, pid: pid_t, size: CGSize? = nil,
               at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard image.height > 0, image.bytesPerRow <= maxBytes / image.height,
              !WindowCapture.isLikelyBlank(image) else { return }
        if let existing = entries[key], existing.pid == pid, existing.capturedAt > time { return }
        entries[key] = Entry(image: image, pid: pid, capturedAt: time, size: size)
        touch(key)
        prune()
    }

    func removeAll() {
        generation = UUID()
        for flight in flights.values { flight.task.cancel() }
        flights.removeAll()
        entries.removeAll()
        accessOrder.removeAll()
    }

    /// 应用退出时清掉该进程的全部截图。
    func removeWindows(for pid: pid_t) {
        for request in flights.keys where request.pid == pid { flights.removeValue(forKey: request)?.task.cancel() }
        entries = entries.filter { $0.value.pid != pid }
        prune()
    }

    /// 清理已关闭窗口的截图：按窗口号向 WindowServer 查询是否仍存在。
    /// 查询失败时保守返回，不误删；AX key 条目由应用退出通知清理。
    func removeClosedWindows(query: ([CGWindowID]) -> Set<CGWindowID>? = ThumbnailStore.liveWindowIDs) {
        let numbers = Set(entries.keys).union(flights.keys.map(\.key)).compactMap { key -> CGWindowID? in
            guard case .windowNumber(let number) = key, number != 0 else { return nil }
            return number
        }
        guard !numbers.isEmpty, let live = query(numbers) else { return }
        for request in flights.keys {
            if case .windowNumber(let number) = request.key, !live.contains(number) {
                flights.removeValue(forKey: request)?.task.cancel()
            }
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
    }
}
