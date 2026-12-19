import ApplicationServices
import CoreGraphics
import Foundation

/// 窗口标识：优先用稳定的窗口号，极少数没有窗口号的窗口退回 AX 元素。
enum WindowKey: Hashable {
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
    }

    /// 最多保留的缩略图数量，超量时淘汰最早截图的条目。
    var maxEntries = 60
    /// 缓存图的新鲜时长；切换器超过后先显示旧图，同时在后台刷新。
    var ttl: TimeInterval = 60

    private var entries: [WindowKey: Entry] = [:]

    var count: Int { entries.count }

    func entry(for key: WindowKey, pid: pid_t) -> Entry? {
        guard let entry = entries[key], entry.pid == pid else { return nil }
        return entry
    }

    func isFresh(_ entry: Entry, now: TimeInterval) -> Bool {
        now - entry.capturedAt < ttl
    }

    /// 读取缓存画面（不检查 TTL，调用方按需判断新鲜度）。
    func thumbnail(for key: WindowKey, pid: pid_t) -> Thumbnail? {
        guard let entry = entry(for: key, pid: pid) else { return nil }
        return Thumbnail(image: entry.image, state: .cached)
    }

    /// 写入已完成的截图；失败或未就绪的结果不缓存。
    func store(_ thumbnail: Thumbnail, key: WindowKey, pid: pid_t,
               at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard thumbnail.state == .ready, let image = thumbnail.image else { return }
        entries[key] = Entry(image: image, pid: pid, capturedAt: time)
        prune()
    }

    func store(image: CGImage, key: WindowKey, pid: pid_t,
               at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        entries[key] = Entry(image: image, pid: pid, capturedAt: time)
        prune()
    }

    /// 会话开始时把仍匹配当前候选的缓存预填进模型，避免首帧空白。
    func seed(for items: [(key: WindowKey, pid: pid_t)]) -> [WindowKey: Thumbnail] {
        var result: [WindowKey: Thumbnail] = [:]
        for item in items {
            guard let entry = entry(for: item.key, pid: item.pid) else { continue }
            result[item.key] = Thumbnail(image: entry.image, state: .cached)
        }
        return result
    }

    func removeAll() {
        entries.removeAll()
    }

    /// 应用退出时清掉该进程的全部截图。
    func removeWindows(for pid: pid_t) {
        entries = entries.filter { $0.value.pid != pid }
    }

    /// 清理已关闭窗口的截图：按窗口号向 WindowServer 查询是否仍存在。
    /// 查询失败时保守返回，不误删；AX key 条目由应用退出通知清理。
    func removeClosedWindows() {
        guard !entries.isEmpty else { return }
        let ids = entries.keys.compactMap { key -> UnsafeRawPointer? in
            guard case .windowNumber(let number) = key else { return nil }
            return UnsafeRawPointer(bitPattern: UInt(number))
        }.map { Optional($0) }
        guard !ids.isEmpty else { return }
        let array = ids.withUnsafeBufferPointer {
            CFArrayCreate(nil, UnsafeMutablePointer(mutating: $0.baseAddress), $0.count, nil)
        }
        guard let descriptions = CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]] else { return }
        let live = Set(descriptions.compactMap { item -> CGWindowID? in
            (item[kCGWindowNumber] as? NSNumber).map { CGWindowID($0.uint32Value) }
        })
        entries = entries.filter { key, _ in
            switch key {
            case .windowNumber(let number): return live.contains(number)
            case .accessibility: return true
            }
        }
    }

    private func prune() {
        guard entries.count > maxEntries else { return }
        let oldest = entries.sorted { $0.value.capturedAt < $1.value.capturedAt }
        for (key, _) in oldest.prefix(entries.count - maxEntries) {
            entries.removeValue(forKey: key)
        }
    }
}
