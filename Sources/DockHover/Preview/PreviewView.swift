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

    private var title: String {
        let raw = window.title.isEmpty ? model.applicationName : window.title
        return titleFormatter.displayTitle(raw, bundleID: model.applicationBundleID)
    }
    var body: some View {
        WindowCardButton(window: window, icon: model.applicationIcon, title: title, thumbnail: thumbnail,
                         width: model.width(for: window), imageHeight: model.imageHeight,
                         headerHeight: PreviewGeometry.headerHeight, inset: PreviewGeometry.inset,
                         emphasis: model.isActiveWindow(window) ? .focused : .normal,
                         closing: model.closingWindowIDs.contains(window.id),
                         action: {
                             guard !model.shouldSuppressFocus(now: ProcessInfo.processInfo.systemUptime) else { return }
                             model.focusWindow?(window)
                         },
                         onMinimize: { model.minimizeWindow?(window) },
                         onClose: { model.closeWindow?(window) })
    }
}
