import AppKit

/// 图片悬停大图预览：在列表面板旁边弹出较大的图片预览窗，不遮挡列表；鼠标离开即收起。
@MainActor
extension ClipboardController {
    /// 悬停在图片行上：停留片刻后显示大图预览，避免鼠标快速划过时闪烁。
    func scheduleImagePreview(_ item: ClipboardImageItem) {
        if previewedImageID == item.id { return }
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled, let self else { return }
            self.showImagePreview(item)
        }
    }

    /// 鼠标离开图片行、切换标签页或面板收起时调用：取消待显示的预览并关闭预览窗。
    func cancelImagePreview() {
        previewTask?.cancel()
        previewTask = nil
        previewedImageID = nil
        previewPanel?.orderOut(nil)
    }

    private func showImagePreview(_ item: ClipboardImageItem) {
        guard panel?.isVisible == true,
              selectedTab == .images,
              images.contains(where: { $0.id == item.id }),
              let image = imageStore.previewImage(for: item) else { return }
        let mouse = NSEvent.mouseLocation
        let listFrame = panel?.frame ?? .zero
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(listFrame) })
            ?? NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? listFrame

        // 显示尺寸：保持原比例、不放大，上限取屏幕可见区域的 55% × 70% 且不超过 640pt。
        let padding: CGFloat = 8
        let gap: CGFloat = 8
        let maxWidth = min(640, visible.width * 0.55)
        let maxHeight = min(640, visible.height * 0.7)
        let pixelSize = CGSize(width: max(1, item.pixelWidth), height: max(1, item.pixelHeight))
        let scale = min(1, maxWidth / pixelSize.width, maxHeight / pixelSize.height)
        let imageSize = CGSize(width: floor(pixelSize.width * scale), height: floor(pixelSize.height * scale))
        let windowSize = CGSize(width: imageSize.width + padding * 2, height: imageSize.height + padding * 2)

        // 位置：优先列表面板左侧，空间不足再放右侧；垂直方向以鼠标所在行为中心并收在屏幕内。
        var origin = CGPoint.zero
        if listFrame.isEmpty {
            origin = CGPoint(x: mouse.x + 12, y: mouse.y - windowSize.height / 2)
        } else {
            let leftSpace = listFrame.minX - gap - (visible.minX + 8)
            let rightSpace = (visible.maxX - 8) - (listFrame.maxX + gap)
            if leftSpace >= windowSize.width {
                origin.x = listFrame.minX - gap - windowSize.width
            } else if rightSpace >= windowSize.width {
                origin.x = listFrame.maxX + gap
            } else if leftSpace >= rightSpace {
                origin.x = listFrame.minX - gap - windowSize.width
            } else {
                origin.x = listFrame.maxX + gap
            }
        }
        origin.x = max(visible.minX + 8, min(origin.x, visible.maxX - windowSize.width - 8))
        origin.y = mouse.y - windowSize.height / 2
        origin.y = max(visible.minY + 8, min(origin.y, visible.maxY - windowSize.height - 8))

        let preview = ensurePreviewPanel()
        preview.setFrame(CGRect(origin: origin, size: windowSize), display: true)
        if let effect = preview.contentView as? NSVisualEffectView,
           let imageView = effect.subviews.first as? NSImageView {
            imageView.image = image
            imageView.frame = NSRect(x: padding, y: padding, width: imageSize.width, height: imageSize.height)
        }
        previewedImageID = item.id
        preview.orderFrontRegardless()
    }

    private func ensurePreviewPanel() -> NSPanel {
        if let previewPanel { return previewPanel }
        let preview = Self.makeOverlayPanel(level: .popUpMenu, ignoresMouseEvents: true)
        let effect = NSVisualEffectView(frame: .zero)
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 10
        effect.layer?.masksToBounds = true
        let imageView = NSImageView(frame: .zero)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.isEditable = false
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 4
        imageView.layer?.masksToBounds = true
        effect.addSubview(imageView)
        preview.contentView = effect
        previewPanel = preview
        return preview
    }
}
