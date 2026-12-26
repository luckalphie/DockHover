import AppKit
import SwiftUI

/// 图片悬停大图预览（独立功能模块）：在列表面板旁边弹出较大的图片预览窗，不遮挡列表；
/// 鼠标离开列表与预览窗后收起。预览窗右上角有图钉按钮，点击后调用外部注入的 `onPin`
/// 创建固定在桌面上的图片窗口（固定窗口本身属于 `PinnedImage` 模块，这里不依赖其实现）。
@MainActor
extension ClipboardController {
    /// 悬停在图片行上：停留片刻后显示大图预览，避免鼠标快速划过时闪烁。
    func scheduleImagePreview(_ item: ClipboardImageItem) {
        previewTask?.cancel()
        if previewedImageID == item.id, let preview = previewPanel, preview.isVisible {
            // 同一张图已显示预览（例如指针离开预览窗又回到原行），只需取消待执行的收起并保持前台。
            previewTask = nil
            preview.orderFrontRegardless()
            return
        }
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled, let self else { return }
            guard let image = await imageStore.loadBitmap(item, preview: true), !Task.isCancelled else { return }
            self.showImagePreview(item, image: image)
        }
    }

    /// 指针离开图片行：不立即收起，交给统一判定（指针可能正位于列表与预览窗之间的间隙，
    /// 正在移向预览窗点击图钉）；仅在指针既不在列表内也不在预览窗内时收起。
    func imageRowHoverEnded(_ item: ClipboardImageItem) {
        guard previewedImageID == item.id else {
            if let preview = previewPanel, preview.isVisible, preview.frame.contains(NSEvent.mouseLocation) { return }
            previewTask?.cancel()
            previewTask = nil
            return
        }
        schedulePreviewDismiss()
    }

    /// 指针离开预览窗：若指针在列表内（例如移回原行）则由行悬停保持，否则收起。
    func imagePreviewHoverEnded() {
        guard previewedImageID != nil else { return }
        schedulePreviewDismiss()
    }

    /// 鼠标离开图片行、切换标签页或面板收起时调用：取消待显示的预览并关闭预览窗。
    func cancelImagePreview() {
        previewTask?.cancel()
        previewTask = nil
        previewedImageID = nil
        previewPanel?.orderOut(nil)
    }

    /// 延迟一小段时间后统一判定是否收起预览：指针仍在预览窗或剪贴板面板内则保持，
    /// 否则收起。延迟用于跨过列表与预览窗之间的间隙，并给指针移入预览窗留出时间。
    private func schedulePreviewDismiss() {
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, let self, self.previewedImageID != nil else { return }
            let mouse = NSEvent.mouseLocation
            if self.previewPanel?.isVisible == true, let frame = self.previewPanel?.frame, frame.contains(mouse) {
                return
            }
            if self.panel?.isVisible == true, let frame = self.panel?.frame, frame.contains(mouse) {
                return
            }
            self.cancelImagePreview()
        }
    }

    private func showImagePreview(_ item: ClipboardImageItem, image: NSImage) {
        guard panel?.isVisible == true,
              selectedTab == .images,
              images.contains(where: { $0.id == item.id }) else { return }
        let mouse = NSEvent.mouseLocation
        let listFrame = panel?.frame ?? .zero
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(listFrame) })
            ?? NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? listFrame

        let imageSize = ClipboardPreviewLayout.previewImageSize(pixelWidth: item.pixelWidth, pixelHeight: item.pixelHeight,
                                                               visibleSize: visible.size)
        // 窗口紧贴图片（无四周宽边框，仅内侧 1pt 边框线）。
        let windowSize = imageSize
        let origin = ClipboardPreviewLayout.previewOrigin(listFrame: listFrame, size: windowSize,
                                                          mouse: mouse, visibleFrame: visible)

        let preview = ensurePreviewPanel()
        preview.setFrame(CGRect(origin: origin, size: windowSize), display: true)
        if let host = preview.contentView as? FirstMouseHostingView<ClipboardImagePreviewView> {
            host.rootView = ClipboardImagePreviewView(image: image, onPin: { [weak self] in
                self?.onPinImage?(item)
            }, onMore: { [weak self] view, point in
                self?.presentImageMenu(for: item, relativeTo: view, at: point)
            }, onHoverChange: { [weak self] hovering in
                if hovering {
                    self?.previewPointerEntered()
                } else {
                    self?.imagePreviewHoverEnded()
                }
            })
            host.frame = NSRect(origin: .zero, size: windowSize)
        }
        previewedImageID = item.id
        preview.orderFrontRegardless()
    }

    /// 在预览窗「更多」按钮处弹出菜单（用「预览」打开 / 保存到下载 / 另存为）。
    private func presentImageMenu(for item: ClipboardImageItem, relativeTo view: NSView, at point: NSPoint) {
        // 菜单打开期间指针会离开预览窗（菜单是独立窗口），先取消待执行的收起，避免预览在选菜单时消失。
        previewPointerEntered()
        // 锚点是窗口内容坐标（左下原点）：先转成宿主视图坐标（SwiftUI 布局用的 flipped 坐标），
        // 再按 flipped 视图的菜单定位语义换算成菜单锚点（菜单顶边贴住按钮下边缘）。
        let flipped = FirstMouseHostingView<ClipboardImagePreviewView>.hostingPoint(fromContentPoint: point, in: view)
        let menuPoint = FirstMouseHostingView<ClipboardImagePreviewView>.menuAnchorPoint(flippedPoint: flipped, in: view)
        ClipboardImageMenuAction.present(presenter: imageMenuPresenter, view: view, at: menuPoint) { [weak self] action in
            self?.performImageMenuAction(action, for: item)
        }
    }

    /// 指针进入预览窗：取消待执行的收起，确保预览保持显示以便点击图钉。
    func previewPointerEntered() {
        guard previewedImageID != nil else { return }
        previewTask?.cancel()
        previewTask = nil
    }

    private func ensurePreviewPanel() -> NSPanel {
        if let previewPanel { return previewPanel }
        // 预览窗需要接收图钉按钮的点击与悬停，因此不再忽略鼠标事件；它仍是不可成为 key 的浮层，
        // 且位于剪贴板面板之上，点击按钮不会导致主面板失焦收起。
        // 不使用 .transient：预览窗不随主面板失焦等系统事件被自动收起，改由控制器显式管理；
        // 层级与主面板相同（statusBar），避免被主面板遮挡图钉按钮。
        let preview = Self.makeOverlayPanel(level: .statusBar, ignoresMouseEvents: false)
        preview.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        preview.title = DockHoverLanguage.text("Image Preview")
        preview.identifier = NSUserInterfaceItemIdentifier("DockHoverClipboardImagePreview")
        preview.setAccessibilityLabel(DockHoverLanguage.text("Image Preview"))
        // 使用 FirstMouseHostingView：主面板失焦后（例如被系统事件打断）预览窗仍能接收首次点击，
        // 否则 SwiftUI 按钮的第一次点击只会激活窗口而不触发 action。
        let host = FirstMouseHostingView(rootView: ClipboardImagePreviewView(image: NSImage(), onPin: {}))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: preview.frame.size)
        host.autoresizingMask = [.width, .height]
        preview.contentView = host
        previewPanel = preview
        return preview
    }
}
