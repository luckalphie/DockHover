import AppKit
import Combine

@MainActor
final class SwitcherModel: ObservableObject {
    @Published var items: [SwitcherWindow] = []
    @Published var selectedIndex = 0
    @Published var thumbnails: [WindowKey: Thumbnail] = [:]
    @Published var pageSize = 6
    /// 当前缩略图网格排布（卡片尺寸、屏幕容量与比例）；控制器在会话开始时按屏幕可用区域刷新。
    @Published var layout = SwitcherGridLayout(columns: 6, maxRows: 5, screenAspect: 1.6)
    @Published var showsThumbnails = true
    @Published var thumbnailsDisabled = false
    @Published var displayMode: SwitcherDisplayMode = .list
    @Published var maxListHeight: CGFloat = 480
    /// 正在执行关闭 / 最小化动作的窗口：期间忽略重复点击并显示卡片上的关闭中遮罩。
    @Published var isOperating = false
    @Published var closingWindowIDs: Set<WindowKey> = []
    var minimizeWindow: ((SwitcherWindow) -> Void)?
    var closeWindow: ((SwitcherWindow) -> Void)?

    // 缩略图卡片布局：卡宽高与间距由排布算法持有，避免两处常量各写一份。
    var cardWidth: CGFloat { layout.cardWidth }
    var cardHeight: CGFloat { layout.cardHeight }
    var spacing: CGFloat { layout.spacing }
    let imageHeight: CGFloat = 112
    let inset: CGFloat = 10
    let pagerHeight: CGFloat = 18

    // 文字列表布局（原 WindowSwitcher 风格）
    let listWidth: CGFloat = 460
    /// 列表行实际高度（图标 + 双行文字 + 内边距，约 41pt）加 4pt 间距。
    let rowHeight: CGFloat = 45
    let listHeaderHeight: CGFloat = 54

    /// 缩略图模式当前页实际列数（最长行的长度；不超过候选数，避免单卡时面板过宽）。
    var previewColumns: Int {
        layout.columnCount(count: visibleItems.count)
    }

    /// 缩略图模式当前页每行的页内序号，供视图按均衡网格渲染。
    var previewRowIndices: [[Int]] {
        layout.rows(count: visibleItems.count).map { Array($0) }
    }

    /// 全部候选按页均衡切分后的全局行序号，供方向键上下按真实行结构移动。
    var gridRows: [[Int]] {
        layout.allRows(count: items.count, pageSize: pageSize)
    }

    var pageCount: Int {
        max(1, Int(ceil(Double(items.count) / Double(max(1, pageSize)))))
    }

    var page: Int {
        min(max(0, selectedIndex / max(1, pageSize)), pageCount - 1)
    }

    /// 缩略图模式按页显示；列表模式一次显示全部条目，由 ScrollView 滚动。
    var visibleItems: [SwitcherWindow] {
        guard displayMode == .preview else { return items }
        let start = page * max(1, pageSize)
        return Array(items.dropFirst(start).prefix(max(1, pageSize)))
    }

    var panelSize: CGSize {
        if items.isEmpty {
            return SwitcherEmptyCard.panelSize(cardWidth: cardWidth, cardHeight: cardHeight, inset: inset)
        }
        switch displayMode {
        case .list:
            let content = max(rowHeight, CGFloat(items.count) * rowHeight)
            let scroll = min(max(rowHeight * 2, maxListHeight - listHeaderHeight), content)
            return CGSize(width: listWidth, height: scroll + listHeaderHeight)
        case .preview:
            let cols = previewColumns
            let rows = max(1, previewRowIndices.count)
            let width = CGFloat(cols) * cardWidth + CGFloat(max(0, cols - 1)) * spacing + inset * 2
            let gridHeight = CGFloat(rows) * cardHeight + CGFloat(max(0, rows - 1)) * spacing
            let height = gridHeight + (pageCount > 1 ? pagerHeight + 6 : 0) + inset * 2
            return CGSize(width: width, height: height)
        }
    }

    func thumbnail(for item: SwitcherWindow) -> Thumbnail {
        if thumbnailsDisabled { return Thumbnail(image: nil, state: .unavailable) }
        return Thumbnail.display(thumbnails[item.key], minimized: item.window.isMinimized, requiresPermission: !showsThumbnails)
    }

    func reset() {
        items = []
        selectedIndex = 0
        thumbnails = [:]
        isOperating = false
        closingWindowIDs = []
    }
}
