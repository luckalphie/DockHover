import SwiftUI

/// 图片悬停大图预览：图片居中显示，右上角悬浮「更多」与图钉按钮。
/// 图钉把这张图固定到桌面，「更多」弹出菜单（用「预览」打开 / 保存到下载 / 另存为）。
/// 整个预览窗的悬停状态通过 `onHoverChange` 上报，控制器据此在指针进入预览窗时保持显示、
/// 离开预览窗且不在列表内时收起。
struct ClipboardImagePreviewView: View {
    let image: NSImage
    let onPin: () -> Void
    /// 点击「更多」时回调：宿主视图与窗口内容坐标中的按钮中心点（菜单相对该视图弹出）。
    var onMore: (NSView, NSPoint) -> Void = { _, _ in }
    var onHoverChange: (Bool) -> Void = { _ in }
    @State private var hoveringPin = false
    @State private var hoveringMore = false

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
                    Button {
                        popUpMoreMenu()
                    } label: {
                        controlIcon(systemName: "ellipsis", tint: hoveringMore ? Color.accentColor : Color.primary.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringMore = $0 }
                    .help(DockHoverLanguage.text("More"))
                    .accessibilityLabel(DockHoverLanguage.text("More"))

                    Button(action: onPin) {
                        controlIcon(systemName: "pin", tint: hoveringPin ? Color.accentColor : Color.primary.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringPin = $0 }
                    .help(DockHoverLanguage.text("Pin to Desktop"))
                    .accessibilityLabel(DockHoverLanguage.text("Pin to Desktop"))
                }
                .padding(ClipboardPreviewLayout.pinButtonInset)
            }
            .contentShape(Rectangle())
            .onHover(perform: onHoverChange)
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

    /// 在「更多」按钮中心弹出菜单（按钮位于右上角按钮组中从右往左第 2 个）。
    private func popUpMoreMenu() {
        guard let anchor = ClipboardImageMenuAction.anchorForCurrentHost() else { return }
        onMore(anchor.view, anchor.contentPoint)
    }
}
