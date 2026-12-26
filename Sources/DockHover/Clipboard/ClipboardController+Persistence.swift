import Foundation
import os

/// 剪贴板历史的本地持久化（Application Support/DockHover/clipboard.json，权限 0600）。
/// 图片本身以 PNG 文件保存在 Application Support/DockHover/ClipboardImages/，元数据随 clipboard.json 保存。
@MainActor
extension ClipboardController {
    private struct StoredHistory: Codable, Sendable {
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
        var recoverImages = false
        var writable = true
        var items: [ClipboardItem] = []
        var pinned: [ClipboardItem] = []
        var images: [ClipboardImageItem] = []
    }

    static var supportDirectoryURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("DockHover", isDirectory: true)
    }

    /// 未显式注入 `supportDirectory` 时使用的默认目录。
    /// 若当前是测试进程，回退到进程隔离的临时目录：防止单元测试漏传 `supportDirectory` 时
    /// 覆盖用户真实的 `clipboard.json`（曾导致真实图片元数据被测试数据替换、重启丢列表）。
    static func defaultSupportDirectoryForCurrentProcess(fileManager: FileManager = .default) -> URL? {
        guard isRunningTests else { return supportDirectoryURL }
        return fileManager.temporaryDirectory
            .appendingPathComponent("DockHoverTestSupport", isDirectory: true)
            .appendingPathComponent(String(ProcessInfo.processInfo.processIdentifier), isDirectory: true)
    }

    /// 是否运行在测试进程中（兼容 Swift Testing `--disable-xctest` 与 XCTest 两种运行器）。
    static var isRunningTests: Bool {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return true }
        let mainBundlePath = Bundle.main.bundlePath
        if mainBundlePath.contains(".xctest") || mainBundlePath.contains("PackageTests") { return true }
        if Bundle.allBundles.contains(where: { $0.bundleURL.pathExtension == "xctest" }) { return true }
        return NSClassFromString("XCTestCase") != nil
    }

    /// 从指定目录加载；测试可注入临时目录。
    static func loadPersisted(from directory: URL?) -> PersistedClipboard {
        guard let directory else { return PersistedClipboard(writable: false) }
        let url = directory.appendingPathComponent("clipboard.json")
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return PersistedClipboard(recoverImages: true)
        } catch {
            storageLog.error("Clipboard metadata unreadable. Writes suspended for this session.")
            return PersistedClipboard(writable: false)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let stored = try? decoder.decode(StoredHistory.self, from: data) {
            return PersistedClipboard(recoverImages: stored.images == nil, items: stored.items, pinned: stored.pinned, images: stored.images ?? [])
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
            return PersistedClipboard(recoverImages: true, items: all, pinned: pinnedItems, images: [])
        }
        // 解码失败时先保护原始数据。备份失败则不允许覆盖或清理任何文件。
        do {
            let backup = directory.appendingPathComponent("clipboard-corrupt-\(UUID()).json")
            try FileManager.default.moveItem(at: url, to: backup)
            storageLog.error("Invalid clipboard metadata archived.")
            return PersistedClipboard(recoverImages: true)
        } catch {
            storageLog.error("Could not archive invalid clipboard metadata.")
            return PersistedClipboard(writable: false)
        }
    }

    nonisolated static let storageLog = Logger(subsystem: "com.luckalphie.dockhover", category: "ClipboardStorage")

    /// 启动时仅在提交成功后清理超限文件，避免失败时再次读取或覆盖原始元数据。
    func saveInitialHistory() -> Bool {
        guard storageWritable, let directory = supportDirectory else { return false }
        return Self.save(StoredHistory(items: items, pinned: pinned, images: images), in: directory)
    }

    /// 只将不可变快照送到串行队列，提交成功后才删除旧 PNG。
    func persist(deferImage: ClipboardImageItem? = nil, restoreImage: ClipboardImageItem? = nil) {
        guard storageWritable, let directory = supportDirectory else { return }
        let snapshot = StoredHistory(items: items, pinned: pinned, images: images)
        let obsolete = pendingDeletion
        pendingDeletion.removeAll()
        let deferred = deferImage.flatMap { imageStore.fileURL(for: $0) }
        let restored = restoreImage.flatMap { imageStore.fileURL(for: $0) }
        storageQueue.async {
            // 暂存与恢复都在提交队列上执行，用户立即点击撤销也有确定顺序。
            if let restored {
                let pending = ClipboardImageStore.undoURL(for: restored)
                if FileManager.default.fileExists(atPath: pending.path) {
                    do { try FileManager.default.moveItem(at: pending, to: restored) }
                    catch {
                        Self.storageLog.error("Cannot restore clipboard PNG.")
                        return
                    }
                }
            }
            guard Self.save(snapshot, in: directory) else { return }
            if let deferred {
                let pending = ClipboardImageStore.undoURL(for: deferred)
                do {
                    try FileManager.default.createDirectory(at: pending.deletingLastPathComponent(),
                        withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    try FileManager.default.moveItem(at: deferred, to: pending)
                } catch {
                    Self.storageLog.error("Cannot stage clipboard PNG for undo.")
                }
            }
            for file in obsolete {
                do { try FileManager.default.removeItem(at: file) }
                catch CocoaError.fileNoSuchFile { continue }
                catch { Self.storageLog.error("Clipboard image cleanup failed.") }
            }
        }
    }

    func flushPersistence() {
        storageQueue.sync {}
    }

    nonisolated private static func save(_ snapshot: StoredHistory, in directory: URL) -> Bool {
        let url = directory.appendingPathComponent("clipboard.json")
        let temp = directory.appendingPathComponent(".clipboard.\(UUID()).tmp")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(snapshot)
            guard FileManager.default.createFile(atPath: temp.path, contents: nil,
                                                 attributes: [.posixPermissions: 0o600]) else {
                storageLog.error("Could not create clipboard staging file.")
                return false
            }
            defer { try? FileManager.default.removeItem(at: temp) }
            let handle = try FileHandle(forWritingTo: temp)
            try handle.write(contentsOf: data)
            try handle.close()
            guard rename(temp.path, url.path) == 0 else {
                storageLog.error("Clipboard commit failed, errno=\(errno)")
                return false
            }
            return true
        } catch {
            storageLog.error("Clipboard save failed, code=\((error as NSError).code)")
            return false
        }
    }
}
