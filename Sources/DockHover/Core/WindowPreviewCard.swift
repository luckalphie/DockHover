import SwiftUI

/// 外层负责布局和交互，卡片只绘制窗口及其状态。
struct WindowPreviewCard: View {
    /// 焦点态统一由切换器选中卡片和 Dock 预览激活窗口共用，避免两处蓝色强调强度不一致。
    enum Emphasis { case normal, focused }

    private enum FocusStyle {
        static let backgroundOpacity: CGFloat = 0.24
        static let hoverBackgroundOpacity: CGFloat = 0.32
        static let borderOpacity: CGFloat = 0.45
        static let borderWidth: CGFloat = 2
    }

    let window: AccessibleWindow
    let icon: NSImage?
    let title: String
    let thumbnail: Thumbnail
    let width: CGFloat
    let imageHeight: CGFloat
    let headerHeight: CGFloat
    let inset: CGFloat
    let emphasis: Emphasis
    let hovering: Bool
    var reservesActions = false
    var closing = false
    var disabledCaption: String? = nil

    private var location: String? {
        window.isOnCurrentDesktop ? nil : window.locationLabel ?? DockHoverLanguage.text("Other location")
    }

    private var backgroundColor: Color {
        switch emphasis {
        case .normal: Color.primary.opacity(hovering ? 0.11 : 0.025)
        case .focused: Color.accentColor.opacity(hovering ? FocusStyle.hoverBackgroundOpacity : FocusStyle.backgroundOpacity)
        }
    }

    private var borderColor: Color {
        switch emphasis {
        case .normal: hovering ? Color.primary.opacity(0.25) : .clear
        case .focused: Color.accentColor.opacity(FocusStyle.borderOpacity)
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let icon {
                    Image(nsImage: icon).resizable().scaledToFit().frame(width: 17, height: 17)
                }
                Text(title).font(.system(size: 12, weight: emphasis == .focused ? .semibold : .regular))
                    .lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(location == nil ? Color.primary : Color.secondary)
                Spacer(minLength: 0)
            }
            .padding(.leading, 3)
            .padding(.trailing, reservesActions ? 54 : 4)
            .frame(height: headerHeight)
            preview
        }
        .padding([.horizontal, .bottom], inset)
        .frame(width: width)
        .background(backgroundColor, in: shape)
        .overlay(shape.strokeBorder(borderColor, lineWidth: emphasis == .focused ? FocusStyle.borderWidth : 1))
        .contentShape(Rectangle())
        .accessibilityLabel(DockHoverLanguage.format("Switch to %@", title) + (location.map { DockHoverLanguage.format(" at %@", $0) } ?? ""))
        .help(location.map { "\(title) · \($0)" } ?? title)
    }

    /// 拿不到缩略图时统一用 App 图标放大模糊做底，再叠状态文案；受保护、最小化等原因共用同一占位。
    @ViewBuilder
    private var placeholder: some View {
        let contentWidth = width - 2 * inset
        if thumbnail.state == .loading {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(disabledCaption ?? thumbnail.state.label).font(.system(size: 11))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, location == nil ? 0 : 24)
        } else {
            ZStack {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .scaledToFill()
                        .frame(width: contentWidth, height: imageHeight)
                        .blur(radius: 30)
                        .scaleEffect(1.25)
                        .opacity(0.55)
                } else {
                    Color.primary.opacity(0.055)
                }
                Rectangle().fill(.ultraThinMaterial)
                VStack(spacing: 8) {
                    if let icon {
                        Image(nsImage: icon).resizable().scaledToFit().frame(width: 36, height: 36)
                    }
                    Text(disabledCaption ?? thumbnail.state.label).font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary).multilineTextAlignment(.center).lineLimit(2)
                }
                .padding(.horizontal, 4)
                .padding(.bottom, location == nil ? 0 : 24)
            }
            .frame(width: contentWidth, height: imageHeight)
        }
    }

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return ZStack {
            Color.primary.opacity(0.055)
            if let image = thumbnail.image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                placeholder
            }
        }
        .frame(width: width - 2 * inset, height: imageHeight)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.09)))
        .opacity(location == nil ? 1 : 0.68)
        .saturation(location == nil ? 1 : 0.72)
        .overlay(alignment: .bottom) {
            HStack(spacing: 4) {
                if let location {
                    Label(location, systemImage: "rectangle.stack")
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                    Spacer(minLength: 0)
                }
                if thumbnail.image != nil && !thumbnail.state.label.isEmpty {
                    Text(thumbnail.state.label)
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(.regularMaterial, in: Capsule())
                }
            }
            .font(.system(size: 10, weight: .medium)).lineLimit(1).padding(6)
        }
        .overlay {
            if closing {
                ZStack {
                    Color.black.opacity(0.35)
                    ProgressView().controlSize(.large).tint(.white)
                }
                .clipShape(shape)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: closing)
    }
}

/// 可点击的窗口卡片：Dock 预览与切换器缩略图共用。
/// 负责悬停高亮、悬停时在右上角显示最小化 / 关闭按钮，以及卡片本身的点击动作。
/// 操作按钮与卡片按钮平级放置：嵌套在 Button 内的 Button 点击会被外层吞掉，
/// 导致关闭 / 最小化按钮无效（点下去反而聚焦窗口）。
struct WindowCardButton: View {
    let window: AccessibleWindow
    let icon: NSImage?
    let title: String
    let thumbnail: Thumbnail
    let width: CGFloat
    let imageHeight: CGFloat
    let headerHeight: CGFloat
    let inset: CGFloat
    let emphasis: WindowPreviewCard.Emphasis
    let closing: Bool
    var disabledCaption: String? = nil
    let action: () -> Void
    let onMinimize: () -> Void
    let onClose: () -> Void
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: action) {
                WindowPreviewCard(window: window, icon: icon, title: title, thumbnail: thumbnail,
                                  width: width, imageHeight: imageHeight, headerHeight: headerHeight,
                                  inset: inset, emphasis: emphasis, hovering: hovering,
                                  reservesActions: hovering, closing: closing,
                                  disabledCaption: disabledCaption)
            }
            .buttonStyle(.plain)

            if hovering {
                WindowCardActionButtons(window: window, inset: inset, headerHeight: headerHeight,
                                        onMinimize: onMinimize, onClose: onClose)
            }
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.1), value: hovering)
    }
}

/// 最小化 / 关闭按钮组本身，不负责定位：Dock 预览、切换器缩略图卡片与切换器列表行共用，
/// 由各自的容器决定摆放在右上角还是行尾。
struct WindowActionButtons: View {
    let window: AccessibleWindow
    let onMinimize: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 1) {
            if window.canMinimize || window.isMinimized {
                WindowActionIconButton(symbol: window.isMinimized ? "arrow.up.left.and.arrow.down.right" : "minus",
                                       title: window.isMinimized ? DockHoverLanguage.text("Restore window") : DockHoverLanguage.text("Minimize window")) {
                    onMinimize()
                }
            }
            if window.canClose {
                WindowActionIconButton(symbol: "xmark", title: DockHoverLanguage.text("Close window"), destructive: true) {
                    onClose()
                }
            }
        }
    }
}

/// 卡片右上角的操作按钮组：把 `WindowActionButtons` 定位到卡片头部右侧。
struct WindowCardActionButtons: View {
    let window: AccessibleWindow
    let inset: CGFloat
    let headerHeight: CGFloat
    let onMinimize: () -> Void
    let onClose: () -> Void

    var body: some View {
        WindowActionButtons(window: window, onMinimize: onMinimize, onClose: onClose)
            .padding(.trailing, 4 + inset)
            .padding(.top, inset)
            .frame(height: headerHeight)
    }
}

private struct WindowActionIconButton: View {
    let symbol: String
    let title: String
    var destructive = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                .frame(width: 26, height: 24).contentShape(Rectangle())
                .foregroundStyle(hovering && destructive ? Color.white : Color.primary)
                .background(hovering ? (destructive ? Color.red : Color.primary.opacity(0.12)) : .clear,
                            in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title).accessibilityLabel(title)
    }
}
