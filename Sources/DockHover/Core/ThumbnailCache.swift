import CoreGraphics
import Foundation

/// 缓存只持有画面和 LRU 顺序，失败、冷却和执行队列独立管理。
@MainActor
final class ThumbnailCache {
    typealias Entry = ThumbnailStore.Entry
    private(set) var entries: [WindowKey: Entry] = [:]
    private var accessOrder: [WindowKey] = []
    var maxEntries = 60 { didSet { prune() } }
    var maxBytes = 80 * 1024 * 1024 { didSet { prune() } }
    var byteCount: Int { entries.values.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height } }

    func entry(for key: WindowKey, pid: pid_t) -> Entry? {
        guard let entry = entries[key], entry.pid == pid else { return nil }
        touch(key)
        return entry
    }

    func insert(_ entry: Entry, for key: WindowKey) -> Bool {
        let image = entry.image
        guard image.height > 0, image.bytesPerRow <= maxBytes / image.height,
              !WindowCapture.isLikelyBlank(image) else { return false }
        if let old = entries[key], old.pid == entry.pid {
            guard entry.capturedAt >= old.capturedAt, !entry.isCorrected || old.isCorrected else { return false }
        }
        entries[key] = entry
        touch(key)
        prune()
        return entries[key] != nil
    }

    func remove(where matches: (WindowKey, Entry) -> Bool) {
        entries = entries.filter { !matches($0.key, $0.value) }
        prune()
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
