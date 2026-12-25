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
    /// 当前前台 App 的焦点窗口号：预览卡片据此显示淡蓝强调，快速识别激活窗口。
    @Published var focusedWindowNumber: CGWindowID?
    var focusWindow: ((AccessibleWindow) -> Void)?
    var closeWindow: ((AccessibleWindow) -> Void)?
    var minimizeWindow: ((AccessibleWindow) -> Void)?
    var openSettings: (() -> Void)?
    var changePage: ((Int) -> Void)?
    var orderChanged: (() -> Void)?
    /// 拖拽排序进行中：用于避免松手时误触发卡片的聚焦点击。
    @Published var isReordering = false
    /// 拖动结束的时刻；之后短时间内抑制卡片点击，避免松手误激活窗口。
    private(set) var lastReorderEndedAt: TimeInterval = 0

    func markReorderEnded(at time: TimeInterval) { lastReorderEndedAt = time }
    /// 拖拽刚结束（0.4 秒内）时吞掉卡片点击。
    func shouldSuppressFocus(now: TimeInterval) -> Bool {
        isReordering || now - lastReorderEndedAt < 0.4
    }

    /// 拖拽排序持久化：按应用 bundle id 保存窗口号顺序。
    private var savedOrders: [String: [CGWindowID]] = [:]

    init() {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("previewWindowOrder.") {
            let bundleID = String(key.dropFirst("previewWindowOrder.".count))
            savedOrders[bundleID] = PreviewWindowOrdering.decode(defaults.value(forKey: key))
        }
    }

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

    /// 刷新后按保存的顺序排列窗口；新窗口排在末尾。
    func applySavedOrder() {
        guard let bundleID = applicationBundleID, let saved = savedOrders[bundleID], !saved.isEmpty else { return }
        let ordered = PreviewWindowOrdering.ordered(windows, by: saved)
        if ordered.map(\.windowNumber) != windows.map(\.windowNumber) { windows = ordered }
    }

    /// 拖拽排序：把 dragged 窗口移动到 windows 数组的目标下标。
    func moveWindow(dragged: CGWindowID, toIndex: Int) {
        guard let source = windows.firstIndex(where: { $0.windowNumber == dragged }),
              toIndex >= 0, toIndex < windows.count, source != toIndex else { return }
        let updated = PreviewWindowOrdering.moving(windows, number: dragged, toIndex: toIndex)
        guard updated.map(\.windowNumber) != windows.map(\.windowNumber) else { return }
        windows = updated
        guard let bundleID = applicationBundleID else { return }
        let order = updated.compactMap(\.windowNumber)
        savedOrders[bundleID] = order
        UserDefaults.standard.set(PreviewWindowOrdering.encode(order), forKey: PreviewWindowOrdering.key(for: bundleID))
        orderChanged?()
    }

    /// 只有前台 App 才存在全局激活窗口；后台 App 的 AX 焦点窗口不参与蓝色强调。
    static func globalActiveWindowNumber(applicationIsActive: Bool, focused: CGWindowID?) -> CGWindowID? {
        applicationIsActive ? focused : nil
    }

    /// 是否为当前激活（焦点）窗口；最小化或无窗口号的窗口不参与强调。
    func isActiveWindow(_ window: AccessibleWindow) -> Bool {
        guard !window.isMinimized, let focused = focusedWindowNumber,
              let number = window.windowNumber else { return false }
        return number == focused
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
        focusedWindowNumber = nil
        thumbnails = [:]
        page = 0
        message = nil
        applicationIcon = nil
        applicationName = ""
        applicationBundleID = nil
        isOperating = false
        requiresScreenPermission = false
        captureSourceListUnavailable = false
        isReordering = false
        lastReorderEndedAt = 0
    }
}
