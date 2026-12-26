import AppKit
import ImageIO

/// 剪贴板图片的本地存储：PNG 文件读写、残留文件清理与缩略图缓存。
/// 目录通过初始化注入（默认 Application Support/DockHover/ClipboardImages），便于单元测试。
// 配置不可变；缓存使用线程安全的 NSCache，文件更新由控制器的串行队列排序。
final class ClipboardImageStore: @unchecked Sendable {
    let directory: URL?
    private let fileManager: FileManager
    private let thumbnailMaxPixelSize: CGFloat
    private let thumbnailCache = NSCache<NSString, NSImage>()
    private let previewCache = NSCache<NSString, NSImage>()

    /// 缩略图默认最大像素边长（2x 屏下约 72pt 宽的行内缩略图足够清晰）。
    static let defaultThumbnailMaxPixelSize: CGFloat = 240
    /// 悬停大图预览的最大像素边长（足够覆盖 2x 屏上的大尺寸展示，又不至于解码整张原图）。
    static let defaultPreviewMaxPixelSize: CGFloat = 1600

    init(directory: URL?, fileManager: FileManager = .default,
         thumbnailMaxPixelSize: CGFloat = ClipboardImageStore.defaultThumbnailMaxPixelSize) {
        self.directory = directory
        self.fileManager = fileManager
        self.thumbnailMaxPixelSize = thumbnailMaxPixelSize
        // 限制内存缓存上限，避免图片上限调大后缓存无限增长。
        thumbnailCache.countLimit = 64
        thumbnailCache.totalCostLimit = 32 * 1024 * 1024
        previewCache.countLimit = 6
        previewCache.totalCostLimit = 48 * 1024 * 1024
    }

    convenience init() {
        self.init(directory: ClipboardImageStore.defaultDirectoryURL)
    }

    static var defaultDirectoryURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("DockHover", isDirectory: true)
            .appendingPathComponent("ClipboardImages", isDirectory: true)
    }

    func fileURL(for item: ClipboardImageItem) -> URL? {
        directory?.appendingPathComponent("\(item.id.uuidString).png")
    }

    static func undoURL(for file: URL) -> URL {
        file.deletingLastPathComponent().appendingPathComponent(".undo", isDirectory: true)
            .appendingPathComponent(file.lastPathComponent)
    }

    func removeExpiredUndoFiles() {
        guard let directory else { return }
        let pending = directory.appendingPathComponent(".undo", isDirectory: true)
        guard let files = try? fileManager.contentsOfDirectory(at: pending, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "png" && UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil {
            try? fileManager.removeItem(at: file)
        }
    }

    /// 写入 PNG 文件（目录 0700、文件 0600）；失败返回 false，调用方应放弃记录该条目。
    @discardableResult
    func write(_ data: Data, for item: ClipboardImageItem) -> Bool {
        guard let directory, let url = fileURL(for: item) else { return false }
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    /// 清除对应缩略图与预览缓存。
    func invalidateCache(_ item: ClipboardImageItem) {
        thumbnailCache.removeObject(forKey: item.id.uuidString as NSString)
        previewCache.removeObject(forKey: item.id.uuidString as NSString)
    }

    func delete(_ item: ClipboardImageItem) {
        invalidateCache(item)
        guard let url = fileURL(for: item) else { return }
        try? fileManager.removeItem(at: url)
    }

    /// 清理图片目录中不再被任何条目引用的残留 PNG 文件。
    func removeOrphans(keeping items: [ClipboardImageItem]) {
        guard let directory,
              let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        let referenced = Set(items.map { "\($0.id.uuidString).png" })
        for file in files where file.pathExtension.lowercased() == "png" && !referenced.contains(file.lastPathComponent) {
            try? fileManager.removeItem(at: file)
        }
    }

    /// 自愈恢复：当持久化元数据缺失或损坏时，从图片目录中遗留的条目 PNG（文件名即条目 ID）重建图片条目。
    /// 只认文件名是合法 UUID 的 PNG；尺寸与字节数从 PNG 读取，创建时间取文件创建时间（缺失时取修改时间），
    /// 按创建时间从新到旧排序，保证恢复后的列表顺序与淘汰顺序正确。无法解析的文件跳过。
    func recoverOrphanItems() -> [ClipboardImageItem] {
        guard let directory,
              let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [
                  .creationDateKey, .contentModificationDateKey, .fileSizeKey,
              ]) else { return [] }
        var recovered: [ClipboardImageItem] = []
        for file in files where file.pathExtension.lowercased() == "png" {
            let name = file.deletingPathExtension().lastPathComponent
            // 复用剪贴板入口的 PNG 解析与 SHA-256 哈希，保证恢复后的条目在再次复制同图时能正确去重。
            guard let id = UUID(uuidString: name), let data = try? Data(contentsOf: file),
                  let pasted = ClipboardImagePasteboard.pastedImage(pngData: data) else { continue }
            let values = try? file.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            let date = values?.creationDate ?? values?.contentModificationDate ?? Date()
            recovered.append(ClipboardImageItem(id: id, contentHash: pasted.contentHash,
                                                pixelWidth: pasted.pixelWidth, pixelHeight: pasted.pixelHeight,
                                                byteCount: data.count, sourceApp: nil, sourceBundleID: nil,
                                                createdAt: date))
        }
        return recovered.sorted { $0.createdAt > $1.createdAt }
    }

    @MainActor
    func loadBitmap(_ item: ClipboardImageItem, preview: Bool) async -> NSImage? {
        let cache = preview ? previewCache : thumbnailCache
        let key = item.id.uuidString as NSString
        if let image = cache.object(forKey: key) { return image }
        let size = preview ? Self.defaultPreviewMaxPixelSize : thumbnailMaxPixelSize
        let bitmap = await Task.detached(priority: .utility) { self.bitmap(item, maxPixelSize: size) }.value
        guard !Task.isCancelled, let bitmap else { return nil }
        let image = NSImage(cgImage: bitmap, size: NSSize(width: bitmap.width, height: bitmap.height))
        cache.setObject(image, forKey: key, cost: Self.bitmapCost(of: image))
        return image
    }

    /// 行内缩略图：按需从 PNG 文件降采样生成并缓存，避免把整张大图读进内存。
    func thumbnail(for item: ClipboardImageItem) -> NSImage? {
        let key = item.id.uuidString as NSString
        if let cached = thumbnailCache.object(forKey: key) { return cached }
        guard let image = downsample(item, maxPixelSize: thumbnailMaxPixelSize) else { return nil }
        thumbnailCache.setObject(image, forKey: key, cost: Self.bitmapCost(of: image))
        return image
    }

    /// 悬停预览用的大图：比缩略图清晰、比原图省内存，单独缓存。
    func previewImage(for item: ClipboardImageItem) -> NSImage? {
        let key = item.id.uuidString as NSString
        if let cached = previewCache.object(forKey: key) { return cached }
        guard let image = downsample(item, maxPixelSize: Self.defaultPreviewMaxPixelSize) else { return nil }
        previewCache.setObject(image, forKey: key, cost: Self.bitmapCost(of: image))
        return image
    }

    /// 清空缩略图与预览缓存（测试用）。
    func clearThumbnailCache() {
        thumbnailCache.removeAllObjects()
        previewCache.removeAllObjects()
    }

    /// 用 ImageIO 从 PNG 文件生成长边不超过 `maxPixelSize` 的位图（原图更小时保持原尺寸）。
    private func downsample(_ item: ClipboardImageItem, maxPixelSize: CGFloat) -> NSImage? {
        guard let cgImage = bitmap(item, maxPixelSize: maxPixelSize) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    private func bitmap(_ item: ClipboardImageItem, maxPixelSize: CGFloat) -> CGImage? {
        guard let url = fileURL(for: item),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func bitmapCost(of image: NSImage) -> Int {
        guard let rep = image.representations.first else { return 0 }
        return rep.pixelsWide * rep.pixelsHigh * 4
    }
}
