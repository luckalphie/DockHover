import AppKit
import ImageIO

/// 剪贴板图片：PNG 文件读写、缩略图缓存，以及记录、再次复制、删除、清空与上限淘汰。
/// 图片列表独立于文本列表与收藏列表，不支持收藏。
@MainActor
extension ClipboardController {
    /// 缩略图最大像素边长（2x 屏下约 72pt 宽的行内缩略图足够清晰）。
    private static let thumbnailMaxPixelSize: CGFloat = 240

    // MARK: - Disk store

    func imageFileURL(for item: ClipboardImageItem) -> URL? {
        Self.imagesDirectoryURL?.appendingPathComponent(item.fileName)
    }

    /// 写入 PNG 文件（0600）；失败返回 false，调用方应放弃记录该条目。
    func storeImageFile(_ data: Data, for item: ClipboardImageItem) -> Bool {
        guard let directory = Self.imagesDirectoryURL, let url = imageFileURL(for: item) else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    func deleteImageFile(for item: ClipboardImageItem) {
        thumbnailCache.removeObject(forKey: item.id.uuidString as NSString)
        guard let url = imageFileURL(for: item) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// 启动时保留仍存在对应 PNG 文件的图片条目，并按上限截断。
    static func existingImages(from stored: [ClipboardImageItem], limit: Int) -> [ClipboardImageItem] {
        guard let directory = imagesDirectoryURL else { return [] }
        let filtered = stored.filter { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0.fileName).path) }
        return Array(filtered.prefix(max(0, limit)))
    }

    /// 清理图片目录中不再被任何条目引用的残留 PNG 文件。
    static func removeOrphanImageFiles(keeping items: [ClipboardImageItem]) {
        guard let directory = imagesDirectoryURL,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        let referenced = Set(items.map(\.fileName))
        for file in files where file.pathExtension.lowercased() == "png" && !referenced.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: - Thumbnails

    /// 行内缩略图：按需从 PNG 文件降采样生成并缓存，避免把整张大图读进内存。
    func thumbnail(for item: ClipboardImageItem) -> NSImage? {
        let key = item.id.uuidString as NSString
        if let cached = thumbnailCache.object(forKey: key) { return cached }
        guard let url = imageFileURL(for: item),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.thumbnailMaxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        thumbnailCache.setObject(image, forKey: key)
        return image
    }

    // MARK: - Recording

    /// 记录一张从剪贴板读到的图片：相同内容去重并移到最前，超出上限时淘汰最旧条目并删除其文件。
    func recordImage(_ image: ClipboardImageLogic.PastedImage, sourceApp: String?, sourceBundleID: String?) {
        let result = ClipboardImageLogic.inserting(images, contentHash: image.contentHash,
                                                   pixelWidth: image.pixelWidth, pixelHeight: image.pixelHeight,
                                                   byteCount: image.data.count, sourceApp: sourceApp,
                                                   sourceBundleID: sourceBundleID, limit: options.maxImageItems)
        if let newItem = result.storedItem {
            guard storeImageFile(image.data, for: newItem) else { return }
        }
        for evicted in result.evicted {
            deleteImageFile(for: evicted)
        }
        guard result.items != images else { return }
        images = result.items
        persist()
        resizePanelIfNeeded()
    }

    // MARK: - Actions

    /// 把图片写回剪贴板（同时提供 PNG 与 TIFF 以兼容更多应用），并把该条目移到顶部。
    func copyImage(_ item: ClipboardImageItem) {
        cancelTooltip()
        guard let url = imageFileURL(for: item), let data = try? Data(contentsOf: url) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .png)
        if let rep = NSBitmapImageRep(data: data), let tiff = rep.representation(using: .tiff, properties: [:]) {
            pasteboard.setData(tiff, forType: .tiff)
        }
        lastChangeCount = pasteboard.changeCount
        if images.contains(where: { $0.id == item.id }) {
            images = ClipboardImageLogic.movingToTop(images, id: item.id)
            persist()
        }
        hidePanel()
    }

    /// 删除图片条目；PNG 文件保留到撤销窗口结束，以便撤销恢复。
    func removeImage(_ item: ClipboardImageItem) {
        cancelTooltip()
        guard let index = images.firstIndex(where: { $0.id == item.id }) else { return }
        recordDeleted(.image(item, index: index))
        images = ClipboardImageLogic.removing(images, id: item.id)
        persist()
        resizePanelIfNeeded()
    }

    /// 清空图片列表并删除所有 PNG 文件；文本与收藏列表不受影响。
    func clearImages() {
        cancelTooltip()
        clearUndo()
        let removed = images
        images = []
        for item in removed {
            deleteImageFile(for: item)
        }
        persist()
        resizePanelIfNeeded()
    }

    /// 图片张数上限变化：淘汰超出部分并删除对应文件。
    func applyImageLimit(_ limit: Int) {
        guard images.count > limit else { return }
        let evicted = Array(images.dropFirst(max(0, limit)))
        images = Array(images.prefix(max(0, limit)))
        for item in evicted {
            deleteImageFile(for: item)
        }
        persist()
        resizePanelIfNeeded()
    }
}
