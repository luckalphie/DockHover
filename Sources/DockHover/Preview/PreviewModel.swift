import AppKit
import Combine

@MainActor
final class PreviewModel: ObservableObject {
    @Published var applicationName = ""
    @Published var applicationBundleID: String?
    @Published var applicationIcon: NSImage?
    @Published var windows: [AccessibleWindow] = []
    @Published var thumbnails: [UUID: Thumbnail] = [:]
    @Published var page = 0
    @Published var pageSize = PreviewGeometry.maxColumns
    @Published var cardWidth: CGFloat = 240
    @Published var message: String?
    @Published var requiresScreenPermission = false
    @Published var captureSourceListUnavailable = false
    @Published var isOperating = false
    /// 正在关闭中的窗口 id：卡片显示关闭中状态，直到确认窗口消失。
    @Published var closingWindowIDs: Set<UUID> = []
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
        if requiresScreenPermission { return Thumbnail(image: nil, state: .permissionRequired) }
        let saved = thumbnails[window.id]
        if window.isMinimized {
            let image = saved?.image
            return Thumbnail(image: image, state: image == nil ? .minimized : .cached)
        }
        return saved ?? Thumbnail(image: nil, state: captureSourceListUnavailable ? .unavailable : .loading)
    }

    func reset() {
        windows = []
        closingWindowIDs = []
        thumbnails = [:]
        page = 0
        message = nil
        applicationIcon = nil
        applicationName = ""
        applicationBundleID = nil
        isOperating = false
        requiresScreenPermission = false
        captureSourceListUnavailable = false
    }
}
