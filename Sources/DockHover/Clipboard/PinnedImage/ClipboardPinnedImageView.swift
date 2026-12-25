import SwiftUI

/// 已固定的图片窗口内容：整块区域可拖动窗口，右上角悬浮图钉标记、「更多」与关闭按钮。
/// 「更多」弹出菜单（用「预览」打开 / 保存到下载 / 另存为），由控制器通过 `onMenuAction` 执行。
/// 图片区域会随窗口等比例缩放（保持宽高比、居中显示）。
struct ClipboardPinnedImageView: View {
    let image: NSImage
    let onClose: () -> Void
    var onMenuAction: (ClipboardImageMenuItem) -> Void = { _ in }
    @State private var hoveringClose = false
    @State private var hoveringMore = false
    @State private var presenter = ClipboardImageMenuPresenter()

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(alignment: .topTrailing) {
                HStack(spacing: ClipboardPreviewLayout.pinButtonSpacing) {
                    controlIcon(systemName: "pin.fill", tint: Color.accentColor)
                    Button {
                        popUpMoreMenu()
                    } label: {
                        controlIcon(systemName: "ellipsis", tint: hoveringMore ? Color.accentColor : Color.primary.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringMore = $0 }
                    .help(DockHoverLanguage.text("More"))
                    .accessibilityLabel(DockHoverLanguage.text("More"))
                    Button(action: onClose) {
                        controlIcon(systemName: "xmark", tint: hoveringClose ? Color.primary : Color.primary.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringClose = $0 }
                    .help(DockHoverLanguage.text("Close"))
                    .accessibilityLabel(DockHoverLanguage.text("Close"))
                }
                .padding(ClipboardPreviewLayout.pinButtonInset)
            }
            .frame(minWidth: ClipboardPreviewLayout.minPinnedWidth, minHeight: ClipboardPreviewLayout.minPinnedHeight)
    }

    private func controlIcon(systemName: String, tint: Color) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: ClipboardPreviewLayout.pinButtonSize, height: ClipboardPreviewLayout.pinButtonSize)
            .background(.regularMaterial, in: Circle())
            .overlay(Circle().strokeBorder(.primary.opacity(0.14)))
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
    }

    /// 在「更多」按钮处弹出菜单（按钮位于右上角按钮组中从右往左第 2 个）。
    private func popUpMoreMenu() {
        guard let anchor = ClipboardImageMenuAction.anchorForCurrentHost() else { return }
        // 锚点是窗口内容坐标（左下原点）：先转成宿主视图坐标（SwiftUI 布局用的 flipped 坐标），
        // 再按 flipped 视图的菜单定位语义换算成菜单锚点（菜单顶边贴住按钮下边缘）。
        let flipped = FirstMouseHostingView<ClipboardPinnedImageView>.hostingPoint(
            fromContentPoint: anchor.contentPoint, in: anchor.view)
        let point = FirstMouseHostingView<ClipboardPinnedImageView>.menuAnchorPoint(flippedPoint: flipped, in: anchor.view)
        presenter.popUp(relativeTo: anchor.view, at: point, onSelect: onMenuAction)
    }
}
