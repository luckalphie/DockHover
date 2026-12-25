import Foundation

/// 一条剪贴板图片记录：图片以 PNG 文件保存在本地，这里只保存元数据。
struct ClipboardImageItem: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var contentHash: String
    var pixelWidth: Int
    var pixelHeight: Int
    var byteCount: Int
    var sourceApp: String?
    var sourceBundleID: String?
    var createdAt: Date

    init(id: UUID = UUID(), contentHash: String, pixelWidth: Int, pixelHeight: Int, byteCount: Int,
         sourceApp: String? = nil, sourceBundleID: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.contentHash = contentHash
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.byteCount = byteCount
        self.sourceApp = sourceApp
        self.sourceBundleID = sourceBundleID
        self.createdAt = createdAt
    }

    /// 图片在图片目录下的文件名，由条目 ID 决定。
    var fileName: String { "\(id.uuidString).png" }
}

/// 剪贴板图片列表的纯逻辑（不依赖 AppKit 与磁盘）：按内容哈希去重插入、容量淘汰、排序与搜索过滤。
/// 图片列表与文本列表、收藏列表互相独立；图片不支持收藏。
enum ClipboardImageHistoryLogic {
    /// 默认保留的图片张数。
    static let defaultMaxItems = 10

    /// 插入结果：`storedItem` 为首次出现、需要写入磁盘的新条目；`evicted` 为超出上限需删除文件的条目
    /// （包括重复图片走截断时被挤掉的条目）。
    struct Insertion: Equatable {
        let items: [ClipboardImageItem]
        let storedItem: ClipboardImageItem?
        let evicted: [ClipboardImageItem]
    }

    /// 图片列表：相同内容去重（保留旧条目身份与文件并移到最前），超出上限时淘汰最旧条目。
    /// 新内容会生成新条目；`limit <= 0` 时不记录。
    static func inserting(_ items: [ClipboardImageItem], contentHash: String, pixelWidth: Int, pixelHeight: Int,
                          byteCount: Int, sourceApp: String?, sourceBundleID: String?,
                          date: Date = Date(), limit: Int = defaultMaxItems) -> Insertion {
        guard limit > 0 else { return Insertion(items: items, storedItem: nil, evicted: []) }
        var result = items
        if let index = result.firstIndex(where: { $0.contentHash == contentHash }) {
            var existing = result.remove(at: index)
            existing.sourceApp = sourceApp ?? existing.sourceApp
            existing.sourceBundleID = sourceBundleID ?? existing.sourceBundleID
            existing.createdAt = date
            result.insert(existing, at: 0)
            let kept = Array(result.prefix(limit))
            let evicted = Array(result.dropFirst(limit))
            return Insertion(items: kept, storedItem: nil, evicted: evicted)
        }
        let item = ClipboardImageItem(contentHash: contentHash, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                                      byteCount: byteCount, sourceApp: sourceApp,
                                      sourceBundleID: sourceBundleID, createdAt: date)
        result.insert(item, at: 0)
        let kept = Array(result.prefix(limit))
        let evicted = Array(result.dropFirst(limit))
        return Insertion(items: kept, storedItem: item, evicted: evicted)
    }

    /// 超出上限时淘汰最旧条目。
    static func trimmed(_ items: [ClipboardImageItem], limit: Int = defaultMaxItems) -> [ClipboardImageItem] {
        guard limit > 0 else { return [] }
        guard items.count > limit else { return items }
        return Array(items.prefix(limit))
    }

    /// 从列表中删除指定条目。
    static func removing(_ items: [ClipboardImageItem], id: UUID) -> [ClipboardImageItem] {
        items.filter { $0.id != id }
    }

    /// 把指定条目移到列表顶部并刷新时间（点击条目后重排）。
    static func movingToTop(_ items: [ClipboardImageItem], id: UUID, date: Date = Date()) -> [ClipboardImageItem] {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return items }
        var result = items
        var item = result.remove(at: index)
        item.createdAt = date
        result.insert(item, at: 0)
        return result
    }

    /// 从 `old` 变为 `new` 后不再被引用、需要删除 PNG 文件的条目 ID。
    /// `deferring` 为撤销窗口内暂留文件的条目（已从列表移除但文件保留到撤销结束）。
    static func removedIDs(from old: [ClipboardImageItem], to new: [ClipboardImageItem],
                           deferring deferredID: UUID? = nil) -> [UUID] {
        let keptIDs = Set(new.map(\.id))
        return old.filter { !keptIDs.contains($0.id) && $0.id != deferredID }.map(\.id)
    }

    /// 搜索过滤（不区分大小写，匹配来源应用或「宽×高」尺寸），保持原有顺序。
    /// 尺寸匹配忽略空格与分隔符写法：`1920×1080`、`1920x1080`、`1920 × 1080` 都可以。
    static func filtered(_ items: [ClipboardImageItem], query: String) -> [ClipboardImageItem] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return items }
        let compactQuery = compact(trimmedQuery)
        return items.filter { item in
            if item.sourceApp?.localizedCaseInsensitiveContains(trimmedQuery) == true { return true }
            let dimensions = "\(item.pixelWidth)×\(item.pixelHeight)"
            return dimensions.localizedCaseInsensitiveContains(trimmedQuery)
                || compact(dimensions).contains(compactQuery)
        }
    }

    /// 去掉空白并把 `x` / `*` 统一成 `×`，让尺寸搜索不挑写法。
    private static func compact(_ text: String) -> String {
        String(text.lowercased().filter { !$0.isWhitespace }.map { character in
            (character == "x" || character == "*") ? "×" : character
        })
    }
}
