import SwiftUI

/// 外层负责布局和交互，卡片只绘制窗口及其状态。
struct WindowPreviewCard: View {
    enum Emphasis { case normal, active, selected }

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
        case .active: Color.accentColor.opacity(hovering ? 0.16 : 0.09)
        case .selected: Color.accentColor.opacity(hovering ? 0.26 : 0.18)
        }
    }

    private var borderColor: Color {
        switch emphasis {
        case .normal: hovering ? Color.primary.opacity(0.25) : .clear
        case .active: Color.accentColor.opacity(0.36)
        case .selected: .accentColor
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let icon {
                    Image(nsImage: icon).resizable().scaledToFit().frame(width: 17, height: 17)
                }
                Text(title).font(.system(size: 12, weight: emphasis == .selected ? .semibold : .regular))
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
        .overlay(shape.strokeBorder(borderColor, lineWidth: emphasis == .selected ? 2 : 1))
        .contentShape(Rectangle())
        .accessibilityLabel(DockHoverLanguage.format("Switch to %@", title) + (location.map { DockHoverLanguage.format(" at %@", $0) } ?? ""))
        .help(location.map { "\(title) · \($0)" } ?? title)
    }

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return ZStack {
            Color.primary.opacity(0.055)
            if let image = thumbnail.image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                VStack(spacing: 8) {
                    if thumbnail.state == .loading {
                        ProgressView().controlSize(.small)
                    } else if let icon {
                        Image(nsImage: icon).resizable().scaledToFit().frame(width: 36, height: 36)
                    }
                    Text(disabledCaption ?? thumbnail.state.label).font(.system(size: 11))
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2)
                }
                .padding(.horizontal, 4)
                .padding(.bottom, location == nil ? 0 : 24)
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
