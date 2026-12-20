import Foundation

/// 剪贴板历史的本地持久化（Application Support/DockHover/clipboard.json，权限 0600）。
@MainActor
extension ClipboardController {
    private struct StoredHistory: Codable {
        var items: [ClipboardItem]
        var pinned: [ClipboardItem]
    }

    /// 旧版格式：单一数组，条目内带 isPinned 标记。
    private struct LegacyClipboardItem: Codable {
        var id: UUID?
        var text: String
        var sourceApp: String?
        var sourceBundleID: String?
        var createdAt: Date?
        var isPinned: Bool?
    }

    private static var storeURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("DockHover", isDirectory: true).appendingPathComponent("clipboard.json")
    }

    static func loadPersisted() -> (items: [ClipboardItem], pinned: [ClipboardItem]) {
        guard let url = storeURL, let data = try? Data(contentsOf: url) else { return ([], []) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let stored = try? decoder.decode(StoredHistory.self, from: data) {
            return (stored.items, stored.pinned)
        }
        // 兼容旧版纯数组格式：旧置顶项迁入置顶列表，同时全部保留在剪贴板列表。
        if let legacy = try? decoder.decode([LegacyClipboardItem].self, from: data) {
            let all = legacy.compactMap { entry -> ClipboardItem? in
                guard let text = ClipboardHistoryLogic.normalized(entry.text) else { return nil }
                return ClipboardItem(id: entry.id ?? UUID(), text: text, sourceApp: entry.sourceApp,
                                     sourceBundleID: entry.sourceBundleID, createdAt: entry.createdAt ?? Date())
            }
            let pinnedItems = legacy.filter { $0.isPinned == true }.compactMap { entry -> ClipboardItem? in
                guard let text = ClipboardHistoryLogic.normalized(entry.text) else { return nil }
                return ClipboardItem(id: entry.id ?? UUID(), text: text, sourceApp: entry.sourceApp,
                                     sourceBundleID: entry.sourceBundleID, createdAt: entry.createdAt ?? Date())
            }
            return (all, pinnedItems)
        }
        return ([], [])
    }

    func persist() {
        guard let url = Self.storeURL else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(StoredHistory(items: items, pinned: pinned))
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // 持久化失败不影响当前会话内的历史记录。
        }
    }
}
