import Foundation

/// 一条剪贴板历史记录（纯文本）。
struct ClipboardItem: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var text: String
    var sourceApp: String?
    var sourceBundleID: String?
    var createdAt: Date
    /// 收藏条目的短备注；仅收藏列表使用，取消收藏时随收藏条目一起丢弃。
    var note: String?

    init(id: UUID = UUID(), text: String, sourceApp: String? = nil, sourceBundleID: String? = nil,
         createdAt: Date = Date(), note: String? = nil) {
        self.id = id
        self.text = text
        self.sourceApp = sourceApp
        self.sourceBundleID = sourceBundleID
        self.createdAt = createdAt
        self.note = note
    }
}

/// 剪贴板历史的纯逻辑：归一化、去重插入、容量淘汰、置顶列表与搜索过滤。
/// 剪贴板列表与置顶列表互相独立：各自去重、互不影响，置顶不会把条目从剪贴板列表移除。
enum ClipboardHistoryLogic {
    static let maxItems = 100
    static let maxTextLength = 100_000
    /// 收藏备注的最大长度（短名）。
    static let maxNoteLength = 20

    /// 去掉首尾空白；空内容或超过单条最大长度时返回 nil（超长文本不记录，避免保存残缺内容）。
    static func normalized(_ text: String, maxLength: Int = maxTextLength) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard maxLength > 0, trimmed.count <= maxLength else { return nil }
        return trimmed
    }

    /// 备注归一化：去掉首尾空白与换行；空内容返回 nil（等同清除备注）；超长截断为短名。
    static func normalizedNote(_ raw: String?, maxLength: Int = maxNoteLength) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(max(1, maxLength)))
    }

    /// 剪贴板列表：相同内容去重（保留旧条目身份并移到最前），超出上限时淘汰最旧条目。
    static func inserting(_ items: [ClipboardItem], text: String, sourceApp: String?,
                          sourceBundleID: String?, date: Date = Date(), limit: Int = maxItems,
                          maxTextLength: Int = ClipboardHistoryLogic.maxTextLength) -> [ClipboardItem] {
        guard let text = normalized(text, maxLength: maxTextLength) else { return items }
        var result = items
        if let index = result.firstIndex(where: { $0.text == text }) {
            var existing = result.remove(at: index)
            existing.sourceApp = sourceApp ?? existing.sourceApp
            existing.sourceBundleID = sourceBundleID ?? existing.sourceBundleID
            existing.createdAt = date
            result.insert(existing, at: 0)
        } else {
            result.insert(ClipboardItem(text: text, sourceApp: sourceApp, sourceBundleID: sourceBundleID, createdAt: date), at: 0)
        }
        return trimmed(result, limit: limit)
    }

    /// 超出上限时淘汰最旧条目。
    static func trimmed(_ items: [ClipboardItem], limit: Int = maxItems) -> [ClipboardItem] {
        guard items.count > limit else { return items }
        return Array(items.prefix(limit))
    }

    /// 置顶/收藏列表：与剪贴板列表独立；相同内容只保留一条（重复收藏不产生副本）；
    /// 超过收藏条数上限时淘汰最旧的收藏。
    static func pinning(_ pinned: [ClipboardItem], item: ClipboardItem, limit: Int = Int.max) -> [ClipboardItem] {
        guard let text = normalized(item.text) else { return pinned }
        guard !pinned.contains(where: { $0.text == text }) else { return pinned }
        var result = pinned
        result.insert(ClipboardItem(text: text, sourceApp: item.sourceApp, sourceBundleID: item.sourceBundleID, createdAt: item.createdAt), at: 0)
        if limit > 0, result.count > limit {
            result = Array(result.prefix(limit))
        }
        return result
    }

    /// 从置顶列表移除指定条目。
    static func unpinning(_ pinned: [ClipboardItem], id: UUID) -> [ClipboardItem] {
        pinned.filter { $0.id != id }
    }

    /// 设置或清除收藏条目的备注；备注为空时归一化为 nil。
    static func settingNote(_ items: [ClipboardItem], id: UUID, note: String?,
                            maxLength: Int = maxNoteLength) -> [ClipboardItem] {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return items }
        var result = items
        result[index].note = normalizedNote(note, maxLength: maxLength)
        return result
    }

    /// 取消收藏时把条目补回剪贴板列表：历史已有同文本则保持原位置不动；
    /// 历史缺失（被清空或淘汰）时作为最新记录插到顶部，按历史去重与上限裁剪。
    static func restoringFromFavorite(_ items: [ClipboardItem], item: ClipboardItem, date: Date = Date(),
                                      limit: Int = maxItems,
                                      maxTextLength: Int = ClipboardHistoryLogic.maxTextLength) -> [ClipboardItem] {
        guard let text = normalized(item.text, maxLength: maxTextLength) else { return items }
        guard !items.contains(where: { $0.text == text }) else { return items }
        return inserting(items, text: text, sourceApp: item.sourceApp, sourceBundleID: item.sourceBundleID,
                         date: date, limit: limit, maxTextLength: maxTextLength)
    }

    /// 从列表中删除指定条目（右键删除）。
    static func removing(_ items: [ClipboardItem], id: UUID) -> [ClipboardItem] {
        items.filter { $0.id != id }
    }

    /// 把指定条目移到列表顶部并刷新时间（点击条目后重排）。
    static func movingToTop(_ items: [ClipboardItem], id: UUID, date: Date = Date()) -> [ClipboardItem] {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return items }
        var result = items
        var item = result.remove(at: index)
        item.createdAt = date
        result.insert(item, at: 0)
        return result
    }

    /// 该文本是否已在置顶列表中。
    static func isPinned(_ pinned: [ClipboardItem], text: String) -> Bool {
        pinned.contains { $0.text == text }
    }

    /// 搜索过滤（不区分大小写，匹配正文、备注或来源应用），保持原有顺序。
    static func filtered(_ items: [ClipboardItem], query: String) -> [ClipboardItem] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return items }
        return items.filter {
            $0.text.localizedCaseInsensitiveContains(trimmedQuery)
                || ($0.note?.localizedCaseInsensitiveContains(trimmedQuery) ?? false)
                || ($0.sourceApp?.localizedCaseInsensitiveContains(trimmedQuery) ?? false)
        }
    }
}
