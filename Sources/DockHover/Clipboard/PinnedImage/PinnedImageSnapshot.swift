import Foundation

/// 固定窗口持有的图片副本：条目快照（元数据）与原始 PNG 文件的独立拷贝。
/// 固定窗口与图片列表完全解耦：列表删除、清空或超限淘汰条目会删除条目自己的 PNG，
/// 固定窗口的「更多」菜单（用「预览」打开 / 保存到下载 / 另存为）仍然可用。
struct PinnedImageSnapshot {
    let item: ClipboardImageItem
    /// 固定窗口自己的 PNG 副本；拷贝失败时为 nil（此时导出操作会静默忽略，窗口仍可正常显示图片）。
    let fileURL: URL?

    /// 固定窗口副本的根目录（`PinnedImages` 子目录的上一级）：统一在这里计算，避免调用方与内部重复拼接。
    static func rootDirectory(for store: ClipboardImageStore, fileManager: FileManager = .default) -> URL? {
        store.directory ?? fileManager.temporaryDirectory.appendingPathComponent("DockHover", isDirectory: true)
    }

    /// 把条目的原始 PNG 拷贝到 `<根目录>/PinnedImages/pin-<随机UUID>.png`（每个窗口各自一份，同图多次固定互不覆盖）。
    static func capture(for item: ClipboardImageItem, store: ClipboardImageStore,
                        directory: URL? = nil, fileManager: FileManager = .default) -> PinnedImageSnapshot {
        let base = directory ?? rootDirectory(for: store, fileManager: fileManager)
        guard let base, let source = store.fileURL(for: item), fileManager.fileExists(atPath: source.path) else {
            return PinnedImageSnapshot(item: item, fileURL: nil)
        }
        let folder = base.appendingPathComponent("PinnedImages", isDirectory: true)
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent("pin-\(UUID().uuidString).png")
            try fileManager.copyItem(at: source, to: destination)
            return PinnedImageSnapshot(item: item, fileURL: destination)
        } catch {
            return PinnedImageSnapshot(item: item, fileURL: nil)
        }
    }

    /// 删除固定窗口自己的 PNG 副本。
    func discard(fileManager: FileManager = .default) {
        guard let fileURL else { return }
        try? fileManager.removeItem(at: fileURL)
    }

    /// 清理残留的固定窗口 PNG 副本。
    /// 固定窗口只在当前会话存在、重启后不恢复，因此启动时 `PinnedImages/` 里的文件（上次崩溃或被强杀留下的）全部可删。
    static func removeStaleCopies(for store: ClipboardImageStore, fileManager: FileManager = .default) {
        guard let base = rootDirectory(for: store, fileManager: fileManager) else { return }
        let folder = base.appendingPathComponent("PinnedImages", isDirectory: true)
        guard let files = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files {
            try? fileManager.removeItem(at: file)
        }
    }
}
