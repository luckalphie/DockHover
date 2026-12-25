import Foundation

/// 剪贴板历史的本地持久化（Application Support/DockHover/clipboard.json，权限 0600）。
/// 图片本身以 PNG 文件保存在 Application Support/DockHover/ClipboardImages/，元数据随 clipboard.json 保存。
@MainActor
extension ClipboardController {
    private struct StoredHistory: Codable {
        var items: [ClipboardItem]
        var pinned: [ClipboardItem]
        /// 旧版本文件没有该字段，解码为 nil。
        var images: [ClipboardImageItem]?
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

    struct PersistedClipboard {
        var items: [ClipboardItem] = []
        var pinned: [ClipboardItem] = []
        var images: [ClipboardImageItem] = []
    }

    static var supportDirectoryURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("DockHover", isDirectory: true)
    }

    static var storeURL: URL? {
        supportDirectoryURL?.appendingPathComponent("clipboard.json")
    }

    static func loadPersisted() -> PersistedClipboard {
        guard let url = storeURL, let data = try? Data(contentsOf: url) else { return PersistedClipboard() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let stored = try? decoder.decode(StoredHistory.self, from: data) {
            return PersistedClipboard(items: stored.items, pinned: stored.pinned, images: stored.images ?? [])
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
            return PersistedClipboard(items: all, pinned: pinnedItems, images: [])
        }
        return PersistedClipboard()
    }

    func persist() {
        guard let url = Self.storeURL else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(StoredHistory(items: items, pinned: pinned, images: images))
            // 先把临时文件权限收紧到 0600，再原子替换目标文件，避免临时文件以默认权限短暂暴露剪贴板内容。
            let tempURL = url.deletingLastPathComponent().appendingPathComponent(".clipboard.\(UUID().uuidString).tmp")
            try data.write(to: tempURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
            if rename(tempURL.path, url.path) != 0 {
                let code = errno
                try? FileManager.default.removeItem(at: tempURL)
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
            }
        } catch {
            // 持久化失败不影响当前会话内的历史记录。
        }
    }
}
