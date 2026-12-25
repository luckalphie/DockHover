import AppKit

/// 剪贴板图片的业务编排：记录、再次复制、删除、清空与上限淘汰。
/// 文件读写与缩略图交给 `ClipboardImageStore`，纯列表逻辑交给 `ClipboardImageHistoryLogic`。
/// 图片列表独立于文本列表与收藏列表，不支持收藏。
/// 固定到桌面的图片窗口与图片列表完全解耦：删除、清空或超限淘汰条目不会关闭已固定的窗口。
@MainActor
extension ClipboardController {
    // MARK: - State

    /// 应用新的图片列表：统一在此计算被移除的条目并删除其 PNG 文件；`deferringDeletionOf` 用于撤销窗口内暂留文件。
    func applyImages(_ newImages: [ClipboardImageItem], deferringDeletionOf deferredID: UUID? = nil) {
        let staleIDs = Set(ClipboardImageHistoryLogic.removedIDs(from: images, to: newImages, deferring: deferredID))
        let staleItems = images.filter { staleIDs.contains($0.id) }
        guard newImages != images || !staleItems.isEmpty else { return }
        if let previewed = previewedImageID, !newImages.contains(where: { $0.id == previewed }) {
            cancelImagePreview()
        }
        images = newImages
        for item in staleItems {
            imageStore.delete(item)
        }
    }

    func thumbnail(for item: ClipboardImageItem) -> NSImage? {
        imageStore.thumbnail(for: item)
    }

    // MARK: - Recording

    /// 记录一张从剪贴板读到的图片：相同内容去重并移到最前，超出上限时淘汰最旧条目并删除其文件。
    func recordImage(_ image: ClipboardImagePasteboard.PastedImage, sourceApp: String?, sourceBundleID: String?) {
        let result = ClipboardImageHistoryLogic.inserting(images, contentHash: image.contentHash,
                                                          pixelWidth: image.pixelWidth, pixelHeight: image.pixelHeight,
                                                          byteCount: image.data.count, sourceApp: sourceApp,
                                                          sourceBundleID: sourceBundleID, limit: options.maxImageItems)
        if let newItem = result.storedItem {
            // 写文件失败则放弃记录，保持列表与磁盘一致。
            guard imageStore.write(image.data, for: newItem) else { return }
        }
        // 新条目写入完毕后再切换列表；被淘汰条目（含去重截断挤掉的）由 applyImages 统一删文件。
        applyImages(result.items)
        persist()
        resizePanelIfNeeded()
        clampSelectionToVisibleCount()
    }

    // MARK: - Actions

    /// 把图片写回剪贴板（PNG 立即写入，TIFF 按需转换），并把该条目移到顶部。
    func copyImage(_ item: ClipboardImageItem) {
        cancelTooltip()
        guard let url = imageStore.fileURL(for: item), let data = try? Data(contentsOf: url) else { return }
        let pasteboard = NSPasteboard.general
        let pasteboardItem = ClipboardImagePasteboard.pasteboardItem(pngData: data)
        pasteboard.clearContents()
        pasteboard.writeObjects([pasteboardItem])
        // 数据提供方由粘贴板弱持有，这里保留到下一次复制，避免目标应用读取 TIFF 时已释放。
        imagePasteboardProvider = pasteboardItem
        lastChangeCount = pasteboard.changeCount
        if images.contains(where: { $0.id == item.id }) {
            applyImages(ClipboardImageHistoryLogic.movingToTop(images, id: item.id))
            persist()
        }
        hidePanel()
    }

    /// 删除图片条目；PNG 文件保留到撤销窗口结束，以便撤销恢复。
    func removeImage(_ item: ClipboardImageItem) {
        cancelTooltip()
        guard let index = images.firstIndex(where: { $0.id == item.id }) else { return }
        recordDeleted(.image(item, index: index))
        applyImages(ClipboardImageHistoryLogic.removing(images, id: item.id), deferringDeletionOf: item.id)
        persist()
        resizePanelIfNeeded()
        clampSelectionToVisibleCount()
    }

    /// 清空图片列表并删除所有 PNG 文件；文本与收藏列表不受影响。
    func clearImages() {
        cancelTooltip()
        clearUndo()
        applyImages([])
        persist()
        resizePanelIfNeeded()
        clampSelectionToVisibleCount()
    }

    /// 图片张数上限变化：淘汰超出部分并删除对应文件。
    func applyImageLimit(_ limit: Int) {
        let kept = Array(images.prefix(max(0, limit)))
        guard kept != images else { return }
        applyImages(kept)
        persist()
        resizePanelIfNeeded()
        clampSelectionToVisibleCount()
    }
}
