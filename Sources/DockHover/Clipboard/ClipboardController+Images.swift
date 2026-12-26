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
            stageDeletion(item)
        }
    }

    func stageDeletion(_ item: ClipboardImageItem) {
        imageStore.invalidateCache(item)
        if let url = imageStore.fileURL(for: item) {
            pendingDeletion.append(url)
            pendingDeletion.append(ClipboardImageStore.undoURL(for: url))
        }
    }

    func invalidatePendingImages() {
        imageGeneration = UUID()
        imageTask?.cancel()
        imageTask = nil
    }

    // 依次提交，避免较大的第一张图片比第二张更晚出现在历史顶部。
    func enqueueImage(png: Data?, tiff: Data?, sourceApp: String?, sourceBundleID: String?) {
        let previous = imageTask
        let token = imageGeneration
        imageTask = Task { [weak self] in
            await previous?.value
            guard let self, token == imageGeneration else { return }
            let image = await Task.detached(priority: .utility) {
                ClipboardImagePasteboard.convert(png: png, tiff: tiff)
            }.value
            guard token == imageGeneration, let image else { return }
            await recordImage(image, sourceApp: sourceApp, sourceBundleID: sourceBundleID)
        }
    }

    /// 先写入 PNG，再将新记录发布给 UI。等待磁盘期间发生删除或重排时重新计算插入位置。
    func recordImage(_ image: ClipboardImagePasteboard.PastedImage, sourceApp: String?, sourceBundleID: String?) async {
        guard storageWritable else { return }
        let token = imageGeneration
        let result = ClipboardImageHistoryLogic.inserting(images, contentHash: image.contentHash,
            pixelWidth: image.pixelWidth, pixelHeight: image.pixelHeight, byteCount: image.data.count,
            sourceApp: sourceApp, sourceBundleID: sourceBundleID, limit: options.maxImageItems)
        guard let item = result.items.first, item.contentHash == image.contentHash else { return }
        let saved = await withCheckedContinuation { continuation in
            storageQueue.async { [imageStore] in
                if result.storedItem == nil, let url = imageStore.fileURL(for: item),
                   (try? Data(contentsOf: url)) == image.data {
                    continuation.resume(returning: true)
                } else {
                    continuation.resume(returning: imageStore.write(image.data, for: item))
                }
            }
        }
        guard saved else {
            Self.storageLog.error("Failed to store clipboard image.")
            return
        }
        guard token == imageGeneration, options.maxImageItems > 0,
              result.storedItem != nil || images.contains(where: { $0.id == item.id }) else {
            if result.storedItem != nil { imageStore.delete(item) }
            return
        }
        // 写入期间撤销可能恢复同一内容，继续保持哈希唯一。
        let updated = [item] + images.filter { $0.contentHash != item.contentHash }
        applyImages(ClipboardImageHistoryLogic.trimmed(updated, limit: options.maxImageItems))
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
        persist(deferImage: item)
        resizePanelIfNeeded()
        clampSelectionToVisibleCount()
    }

    /// 清空图片列表并删除所有 PNG 文件；文本与收藏列表不受影响。
    func clearImages() {
        invalidatePendingImages()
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
