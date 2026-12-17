import AppKit
import Combine

@MainActor
final class PreviewModel: ObservableObject {
    @Published var applicationName = ""
    @Published var applicationIcon: NSImage?
    @Published var windows: [AccessibleWindow] = []
    @Published var thumbnails: [UUID: Thumbnail] = [:]
    @Published var page = 0
    @Published var pageSize = PreviewGeometry.maxColumns
    @Published var cardWidth: CGFloat = 240
    @Published var message: String?
    @Published var requiresScreenPermission = false
    @Published var isOperating = false
    var focusWindow: ((AccessibleWindow) -> Void)?
    var closeWindow: ((AccessibleWindow) -> Void)?
    var minimizeWindow: ((AccessibleWindow) -> Void)?
    var openSettings: (() -> Void)?
    var changePage: ((Int) -> Void)?

    var pageCount: Int { max(1, Int(ceil(Double(windows.count) / Double(max(1, pageSize))))) }
    var visibleWindows: [AccessibleWindow] {
        let start = min(max(0, page), pageCount - 1) * max(1, pageSize)
        return Array(windows.dropFirst(start).prefix(max(1, pageSize)))
    }
    var imageHeight: CGFloat { (cardWidth * 0.6).rounded() }

    func width(for window: AccessibleWindow) -> CGFloat {
        guard !window.frame.isEmpty else { return cardWidth }
        // 窄窗口少占横向空间，截图始终以自身比例绘制。
        let fittedWidth = imageHeight * window.frame.width / window.frame.height
        return min(cardWidth, max(152, fittedWidth.rounded() + 12))
    }

    var panelSize: CGSize {
        let cards = visibleWindows
        let width = cards.isEmpty ? cardWidth : cards.reduce(CGFloat.zero) { $0 + self.width(for: $1) }
        let gaps = CGFloat(max(0, cards.count - 1)) * PreviewGeometry.spacing
        let height = PreviewGeometry.headerHeight + imageHeight + PreviewGeometry.inset * 3
        return CGSize(width: width + gaps + PreviewGeometry.inset * 2,
                      height: height + (pageCount > 1 ? PreviewGeometry.pagerHeight : 0))
    }

    func thumbnail(for window: AccessibleWindow) -> Thumbnail {
        thumbnails[window.id] ?? Thumbnail(image: nil, state: requiresScreenPermission ? .permissionRequired : (window.isMinimized ? .minimized : .loading), capturedAt: 0)
    }

    func reset() {
        windows = []
        thumbnails = [:]
        page = 0
        message = nil
        applicationIcon = nil
        applicationName = ""
        isOperating = false
        requiresScreenPermission = false
    }

    func pruneCache() {
        let valid = Set(windows.map(\.id))
        let visible = Set(visibleWindows.map(\.id))
        let kept = Set(thumbnails.filter { valid.contains($0.key) && !visible.contains($0.key) }
            .sorted { $0.value.capturedAt > $1.value.capturedAt }.prefix(max(0, 12 - visible.count)).map(\.key)).union(visible)
        thumbnails = thumbnails.filter { kept.contains($0.key) && valid.contains($0.key) }
    }
}
