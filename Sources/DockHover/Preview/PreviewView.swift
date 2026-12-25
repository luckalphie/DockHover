import AppKit
import SwiftUI

struct PreviewView: View {
    @ObservedObject var model: PreviewModel
    @ObservedObject var providers: AppProviderRegistry
    @State private var draggingNumber: CGWindowID?
    @State private var dragTranslation: CGSize = .zero
    @State private var dragTargetIndex: Int = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: PreviewGeometry.spacing) {
                ForEach(model.visibleWindows) { window in
                    WindowCard(window: window, thumbnail: model.thumbnail(for: window), model: model, titleFormatter: providers.titleFormatter)
                        .offset(x: draggingNumber == window.windowNumber ? dragTranslation.width : slotOffset(for: window, model: model))
                        .scaleEffect(draggingNumber == window.windowNumber ? 1.04 : 1)
                        .shadow(radius: draggingNumber == window.windowNumber ? 10 : 0)
                        .zIndex(draggingNumber == window.windowNumber ? 1 : 0)
                        .animation(.easeOut(duration: 0.15), value: dragTargetIndex)
                        .simultaneousGesture(reorderGesture(for: window, model: model))
                }
            }
            if model.pageCount > 1 {
                HStack(spacing: 10) {
                    Button { model.changePage?(-1) } label: {
                        Image(systemName: "chevron.left").frame(width: 30, height: 26).contentShape(Rectangle())
                    }
                    .disabled(model.page == 0).accessibilityLabel(DockHoverLanguage.text("Previous page"))
                    Text("\(model.page + 1) / \(model.pageCount)").monospacedDigit()
                    Button { model.changePage?(1) } label: {
                        Image(systemName: "chevron.right").frame(width: 30, height: 26).contentShape(Rectangle())
                    }
                    .disabled(model.page + 1 == model.pageCount).accessibilityLabel(DockHoverLanguage.text("Next page"))
                }
                .font(.system(size: 11, weight: .medium)).frame(height: PreviewGeometry.pagerHeight)
            }
        }
        .overlay(alignment: .bottom) {
            // 操作失败时只显示轻量提示条，不遮挡整张卡片列表；几秒后自动消失。
            if let message = model.message {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.system(size: 11))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 6)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.message)
        .buttonStyle(.plain)
        .padding(PreviewGeometry.inset)
        .frame(width: model.panelSize.width, height: model.panelSize.height)
        .background(.regularMaterial, in: panelShape)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.88), in: panelShape)
        .overlay(panelShape.strokeBorder(.primary.opacity(0.14)))
        .disabled(model.isOperating)
    }

    private func reorderGesture(for window: AccessibleWindow, model: PreviewModel) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                model.isReordering = true
                draggingNumber = window.windowNumber
                dragTranslation = value.translation
                dragTargetIndex = targetIndex(for: window, translation: value.translation, model: model)
            }
            .onEnded { _ in
                defer {
                    model.markReorderEnded(at: ProcessInfo.processInfo.systemUptime)
                    model.isReordering = false
                    draggingNumber = nil
                    dragTranslation = .zero
                    dragTargetIndex = 0
                }
                guard let number = window.windowNumber else { return }
                model.moveWindow(dragged: number, toIndex: dragTargetIndex)
            }
    }

    /// 根据拖动位移计算被拖卡片应插入的目标下标。
    private func targetIndex(for window: AccessibleWindow, translation: CGSize, model: PreviewModel) -> Int {
        guard let number = window.windowNumber,
              let current = model.windows.firstIndex(where: { $0.windowNumber == number }) else { return 0 }
        let stepWidth = model.width(for: window) + PreviewGeometry.spacing
        let steps = Int((translation.width / stepWidth).rounded())
        return max(0, min(model.windows.count - 1, current + steps))
    }

    /// 拖动过程中，目标区间内的卡片主动让出一个位置（向左或向右平移一个卡片宽度）。
    private func slotOffset(for window: AccessibleWindow, model: PreviewModel) -> CGFloat {
        guard let dragging = draggingNumber, window.windowNumber != dragging,
              let source = model.windows.firstIndex(where: { $0.windowNumber == dragging }),
              let index = model.windows.firstIndex(where: { $0.windowNumber == window.windowNumber }),
              let dragged = model.windows.first(where: { $0.windowNumber == dragging }) else { return 0 }
        let step = model.width(for: dragged) + PreviewGeometry.spacing
        if dragTargetIndex > source, index > source, index <= dragTargetIndex { return -step }
        if dragTargetIndex < source, index >= dragTargetIndex, index < source { return step }
        return 0
    }

    private var panelShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }
}

private struct WindowCard: View {
    let window: AccessibleWindow
    let thumbnail: Thumbnail
    @ObservedObject var model: PreviewModel
    let titleFormatter: WindowTitleFormatter
    @State private var hovering = false

    private var title: String {
        let raw = window.title.isEmpty ? model.applicationName : window.title
        return titleFormatter.displayTitle(raw, bundleID: model.applicationBundleID)
    }
    private var isOtherLocation: Bool { !window.isOnCurrentDesktop }
    private var isActive: Bool { model.isActiveWindow(window) }
    private var locationLabel: String { window.locationLabel ?? DockHoverLanguage.text("Other location") }

    var body: some View {
        // 操作按钮与聚焦按钮平级放置：嵌套在 Button 内的 Button 点击会被外层吞掉，
        // 导致关闭 / 最小化按钮无效（点下去反而聚焦窗口）。
        ZStack(alignment: .topTrailing) {
            Button {
                guard !model.shouldSuppressFocus(now: ProcessInfo.processInfo.systemUptime) else { return }
                model.focusWindow?(window)
            } label: {
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        if let icon = model.applicationIcon {
                            Image(nsImage: icon).resizable().scaledToFit().frame(width: 17, height: 17)
                        }
                        Text(title).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                            .foregroundStyle(isOtherLocation ? Color.secondary : Color.primary)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 3)
                    .padding(.trailing, hovering ? 54 : 4)
                    .frame(height: PreviewGeometry.headerHeight)
                    previewImage
                }
                .padding([.horizontal, .bottom], PreviewGeometry.inset)
                .frame(width: model.width(for: window))
                // 沿用此前「其他桌面卡片」的克制强调：淡蓝底色 + 0.36 透明度细边，不改标题色、不额外描边截图。
                .background(
                    isActive
                        ? Color.accentColor.opacity(hovering ? 0.16 : 0.09)
                        : Color.primary.opacity(hovering ? 0.11 : 0.025),
                    in: RoundedRectangle(cornerRadius: 10)
                )
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isActive ? Color.accentColor.opacity(0.36) : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(DockHoverLanguage.format("Switch to %@", title) + (isOtherLocation ? DockHoverLanguage.format(" at %@", locationLabel) : ""))
            .help(isOtherLocation ? "\(title) · \(locationLabel)" : title)

            if hovering {
                HStack(spacing: 1) {
                    if window.canMinimize || window.isMinimized {
                        CardAction(symbol: window.isMinimized ? "arrow.up.left.and.arrow.down.right" : "minus",
                                   title: window.isMinimized ? DockHoverLanguage.text("Restore window") : DockHoverLanguage.text("Minimize window")) {
                            model.minimizeWindow?(window)
                        }
                    }
                    if window.canClose {
                        CardAction(symbol: "xmark", title: DockHoverLanguage.text("Close window"), destructive: true) {
                            model.closeWindow?(window)
                        }
                    }
                }
                .padding(.trailing, 4 + PreviewGeometry.inset)
                .padding(.top, PreviewGeometry.inset)
                .frame(height: PreviewGeometry.headerHeight)
            }
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.1), value: hovering)
    }

    private var previewImage: some View {
        ZStack {
            Color.primary.opacity(0.055)
            if let image = thumbnail.image {
                // 台前调度切换时 AX 和捕获源尺寸可能不同，画面只按实际像素比例缩放。
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                if !thumbnail.state.label.isEmpty {
                    Text(thumbnail.state.label).font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 8).padding(.vertical, 4).background(.regularMaterial, in: Capsule())
                        .padding(6).frame(maxHeight: .infinity, alignment: .bottom)
                }
            } else {
                VStack(spacing: 8) {
                    if thumbnail.state == .loading {
                        ProgressView().controlSize(.small)
                    } else if let icon = model.applicationIcon {
                        Image(nsImage: icon).resizable().scaledToFit().frame(width: 36, height: 36)
                    }
                    Text(thumbnail.state.label).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: model.width(for: window) - 2 * PreviewGeometry.inset, height: model.imageHeight)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.09)))
        .opacity(isOtherLocation ? 0.68 : 1)
        .saturation(isOtherLocation ? 0.72 : 1)
        .overlay(alignment: .bottomLeading) {
            if isOtherLocation {
                Label(locationLabel, systemImage: "rectangle.stack")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.82))
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.18), in: Capsule())
                    .padding(6)
            }
        }
        .overlay {
            if model.closingWindowIDs.contains(window.id) {
                ZStack {
                    Color.black.opacity(0.35)
                    ProgressView().controlSize(.large).tint(.white)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: model.closingWindowIDs.contains(window.id))
    }
}

private struct CardAction: View {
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
        .onHover { hovering = $0 }
        .help(title).accessibilityLabel(title)
    }
}
