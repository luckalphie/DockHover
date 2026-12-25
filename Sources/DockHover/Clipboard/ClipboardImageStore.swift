import AppKit
import ImageIO

/// 剪贴板图片的本地存储：PNG 文件读写、残留文件清理与缩略图缓存。
/// 目录通过初始化注入（默认 Application Support/DockHover/ClipboardImages），便于单元测试。
final class ClipboardImageStore {
    let directory: URL?
    private let fileManager: FileManager
    private let thumbnailMaxPixelSize: CGFloat
    private let thumbnailCache = NSCache<NSString, NSImage>()

    /// 缩略图默认最大像素边长（2x 屏下约 72pt 宽的行内缩略图足够清晰）。
    static let defaultThumbnailMaxPixelSize: CGFloat = 240

    init(directory: URL?, fileManager: FileManager = .default,
         thumbnailMaxPixelSize: CGFloat = ClipboardImageStore.defaultThumbnailMaxPixelSize) {
        self.directory = directory
        self.fileManager = fileManager
        self.thumbnailMaxPixelSize = thumbnailMaxPixelSize
        // 限制内存缓存上限，避免图片上限调大后缓存无限增长。
        thumbnailCache.countLimit = 64
        thumbnailCache.totalCostLimit = 32 * 1024 * 1024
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

    /// 删除条目的 PNG 文件并清掉对应缩略图缓存。
    func delete(_ item: ClipboardImageItem) {
        thumbnailCache.removeObject(forKey: item.id.uuidString as NSString)
        guard let url = fileURL(for: item) else { return }
        try? fileManager.removeItem(at: url)
    }

    /// 启动时保留仍存在对应 PNG 文件的图片条目，并按上限截断。
    func existingItems(from stored: [ClipboardImageItem], limit: Int) -> [ClipboardImageItem] {
        guard let directory else { return [] }
        let existing = stored.filter {
            fileManager.fileExists(atPath: directory.appendingPathComponent("\($0.id.uuidString).png").path)
        }
        return Array(existing.prefix(max(0, limit)))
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

    /// 行内缩略图：按需从 PNG 文件降采样生成并缓存，避免把整张大图读进内存。
    func thumbnail(for item: ClipboardImageItem) -> NSImage? {
        let key = item.id.uuidString as NSString
        if let cached = thumbnailCache.object(forKey: key) { return cached }
        guard let url = fileURL(for: item),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        thumbnailCache.setObject(image, forKey: key, cost: cgImage.bytesPerRow * cgImage.height)
        return image
    }

    /// 清空缩略图缓存（测试用）。
    func clearThumbnailCache() {
        thumbnailCache.removeAllObjects()
    }
}
