import AppKit
import CryptoKit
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

/// 剪贴板图片列表的纯逻辑：读取剪贴板图片、按内容哈希去重插入、容量淘汰、排序与搜索过滤。
/// 图片列表与文本列表、收藏列表互相独立；图片不支持收藏。
enum ClipboardImageLogic {
    /// 默认保留的图片张数。
    static let defaultMaxItems = 10

    /// 从剪贴板读取的图片（已统一为 PNG 编码）。
    struct PastedImage: Equatable {
        let data: Data
        let pixelWidth: Int
        let pixelHeight: Int
        let contentHash: String
    }

    /// 插入结果：`storedItem` 为首次出现、需要写入磁盘的新条目；`evicted` 为超出上限需删除文件的条目。
    struct Insertion: Equatable {
        let items: [ClipboardImageItem]
        let storedItem: ClipboardImageItem?
        let evicted: [ClipboardImageItem]
    }

    /// 读取剪贴板中的图片并统一转成 PNG；没有图片或无法解码时返回 nil。
    /// 优先使用剪贴板自带的 PNG，其次把 TIFF 转成 PNG。
    static func pastedImage(from pasteboard: NSPasteboard) -> PastedImage? {
        if let png = pasteboard.data(forType: .png), let image = pastedImage(pngData: png) {
            return image
        }
        guard let tiff = pasteboard.data(forType: .tiff),
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return pastedImage(pngData: png)
    }

    /// 把 PNG 数据解析为可记录的图片：读取像素尺寸并计算内容哈希。
    static func pastedImage(pngData: Data) -> PastedImage? {
        guard let rep = NSBitmapImageRep(data: pngData), rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return nil }
        let digest = SHA256.hash(data: pngData)
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        return PastedImage(data: pngData, pixelWidth: rep.pixelsWide, pixelHeight: rep.pixelsHigh, contentHash: hash)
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
            return Insertion(items: trimmed(result, limit: limit), storedItem: nil, evicted: [])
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

    /// 搜索过滤（不区分大小写，匹配来源应用或「宽×高」尺寸），保持原有顺序。
    static func filtered(_ items: [ClipboardImageItem], query: String) -> [ClipboardImageItem] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return items }
        return items.filter {
            ($0.sourceApp?.localizedCaseInsensitiveContains(trimmedQuery) ?? false)
                || "\($0.pixelWidth)×\($0.pixelHeight)".localizedCaseInsensitiveContains(trimmedQuery)
                || "\($0.pixelWidth)x\($0.pixelHeight)".localizedCaseInsensitiveContains(trimmedQuery)
        }
    }
}
