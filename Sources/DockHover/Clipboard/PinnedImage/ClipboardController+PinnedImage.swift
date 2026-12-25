import AppKit

/// 固定图片窗口：把图片预览钉在桌面上，可拖动、可关闭，右上角「更多」菜单可再次打开 / 保存 / 另存为。
/// 每个固定窗口都是独立的新窗口：与图片列表、悬停预览完全解耦（持有图片副本与条目快照，不随条目删除而关闭），
/// 同一张图片可以从预览窗多次创建多个固定窗口，每次创建都是全新的窗口实例。
@MainActor
extension ClipboardController {
    /// 把图片固定到桌面：以悬停预览的位置为参考新建一个固定窗口，并收起悬停预览。
    /// 每次调用都新建窗口，可重复调用创建多个独立窗口。
    func pinImage(_ item: ClipboardImageItem) {
        guard let image = imageStore.previewImage(for: item) else { return }
        let reference: CGPoint
        let referenceSize: CGSize
        if previewPanel?.isVisible == true, let frame = previewPanel?.frame {
            reference = frame.origin
            referenceSize = frame.size
        } else {
            reference = NSEvent.mouseLocation
            referenceSize = .zero
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.screens.first(where: { $0.frame.intersects(CGRect(origin: reference, size: referenceSize)) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(origin: .zero, size: CGSize(width: 1280, height: 800))
        let size = ClipboardPreviewLayout.pinnedWindowSize(pixelWidth: item.pixelWidth, pixelHeight: item.pixelHeight,
                                                           visibleSize: visible.size)
        let origin = ClipboardPreviewLayout.pinnedOrigin(near: reference, previewSize: referenceSize,
                                                         pinnedSize: size, visibleFrame: visible)
        // 固定窗口持有自己的 PNG 副本：列表删除条目（会删除条目自己的 PNG）后「更多」菜单仍可用。
        let snapshot = PinnedImageSnapshot.capture(for: item, store: imageStore)
        let window = PinnedImageWindow(snapshot: snapshot, image: image,
                                       frame: CGRect(origin: origin, size: size), onClose: { [weak self] id in
            self?.removePinnedImageWindow(id: id)
        }, onMenuAction: { [weak self] action in
            self?.performPinnedImageMenuAction(action, for: snapshot)
        })
        pinnedImageWindows[window.id] = window
        pinnedImageOrder.append(window.id)
        window.show()
        ensurePinnedCloseKeyMonitor()
        cancelImagePreview()
    }

    /// 关闭全部固定窗口（退出应用、关闭功能时）。
    func closeAllPinnedImages() {
        let windows = Array(pinnedImageWindows.values)
        pinnedImageWindows.removeAll()
        pinnedImageOrder.removeAll()
        pinnedCloseKeyMonitor?.uninstall()
        for window in windows {
            window.onClose = nil
            window.close()
            window.discardSnapshot()
        }
    }

    /// 鼠标悬停在某个固定窗上按 ⌘W：关闭鼠标点命中的那一扇固定窗（多扇重叠时关最上面/最新的一扇）。
    /// 返回是否确实关闭了一扇窗口，供快捷键监听决定是否吞掉这次 ⌘W。
    @discardableResult
    func closePinnedImageWindow(atScreenPoint point: CGPoint) -> Bool {
        for id in pinnedImageOrder.reversed() {
            guard let window = pinnedImageWindows[id], window.panel.isVisible else { continue }
            if window.panel.frame.contains(point) {
                removePinnedImageWindow(id: id)
                return true
            }
        }
        return false
    }

    private func removePinnedImageWindow(id: UUID) {
        guard let window = pinnedImageWindows.removeValue(forKey: id) else { return }
        pinnedImageOrder.removeAll { $0 == id }
        if pinnedImageWindows.isEmpty { pinnedCloseKeyMonitor?.uninstall() }
        window.onClose = nil
        window.close()
        window.discardSnapshot()
    }

    private func ensurePinnedCloseKeyMonitor() {
        // 测试进程不创建真实事件 tap，避免测试窗口恰好落在用户鼠标下时拦截真实键盘 ⌘W。
        guard !ClipboardController.isRunningTests else { return }
        if let monitor = pinnedCloseKeyMonitor {
            if !monitor.isInstalled { monitor.install() }
            return
        }
        let monitor = PinnedImageCloseKeyMonitor()
        monitor.onShouldCloseAt = { [weak self] point in
            self?.closePinnedImageWindow(atScreenPoint: point) ?? false
        }
        monitor.install()
        pinnedCloseKeyMonitor = monitor
    }

    /// 固定窗口「更多」菜单：基于窗口自己的 PNG 副本执行，不依赖图片列表。
    private func performPinnedImageMenuAction(_ action: ClipboardImageMenuItem, for snapshot: PinnedImageSnapshot) {
        guard let url = snapshot.fileURL else { return }
        switch action {
        case .openInPreview:
            cancelImagePreview()
            guard let previewURL = ClipboardImageExport.openInPreview(from: url, fileName: snapshot.item.fileName) else { return }
            NSWorkspace.shared.open(previewURL)
        case .saveToDownloads:
            guard let saved = ClipboardImageExport.saveToDownloads(from: url) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([saved])
        case .saveAs:
            cancelImagePreview()
            ClipboardImageExport.saveAs(from: url)
        }
    }
}
