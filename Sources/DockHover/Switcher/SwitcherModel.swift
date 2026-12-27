import AppKit
import Combine

@MainActor
final class SwitcherModel: ObservableObject {
    @Published var items: [SwitcherWindow] = []
    @Published var selectedIndex = 0
    @Published var thumbnails: [WindowKey: Thumbnail] = [:]
    @Published var pageSize = 6
    /// 缩略图网格列数，由控制器按屏幕可用宽度计算；至少 1。
    @Published var columns = 6
    @Published var showsThumbnails = true
    @Published var thumbnailsDisabled = false
    @Published var displayMode: SwitcherDisplayMode = .list
    @Published var maxListHeight: CGFloat = 480
    /// 正在执行关闭 / 最小化动作的窗口：期间忽略重复点击并显示卡片上的关闭中遮罩。
    @Published var isOperating = false
    @Published var closingWindowIDs: Set<WindowKey> = []
    var minimizeWindow: ((SwitcherWindow) -> Void)?
    var closeWindow: ((SwitcherWindow) -> Void)?

    // 缩略图卡片布局
    let cardWidth: CGFloat = 196
    let cardHeight: CGFloat = 156
    let imageHeight: CGFloat = 112
    let spacing: CGFloat = 10
    let inset: CGFloat = 10
    let pagerHeight: CGFloat = 18

    // 文字列表布局（原 WindowSwitcher 风格）
    let listWidth: CGFloat = 460
    /// 列表行实际高度（图标 + 双行文字 + 内边距，约 41pt）加 4pt 间距。
    let rowHeight: CGFloat = 45
    let listHeaderHeight: CGFloat = 54

    /// 缩略图模式当前页实际列数（不超过候选数，避免单卡时面板过宽）。
    var previewColumns: Int {
        max(1, min(columns, visibleItems.count))
    }

    /// 缩略图模式按列数把当前页切成多行。
    var previewRows: [[SwitcherWindow]] {
        let visible = visibleItems
        let cols = previewColumns
        return stride(from: 0, to: visible.count, by: cols).map {
            Array(visible[$0..<min($0 + cols, visible.count)])
        }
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
        switch displayMode {
        case .list:
            let content = max(rowHeight, CGFloat(items.count) * rowHeight)
            let scroll = min(max(rowHeight * 2, maxListHeight - listHeaderHeight), content)
            return CGSize(width: listWidth, height: scroll + listHeaderHeight)
        case .preview:
            let cols = previewColumns
            let rows = max(1, previewRows.count)
            let width = CGFloat(cols) * cardWidth + CGFloat(max(0, cols - 1)) * spacing + inset * 2
            let gridHeight = CGFloat(rows) * cardHeight + CGFloat(max(0, rows - 1)) * spacing
            let height = gridHeight + (pageCount > 1 ? pagerHeight + 6 : 0) + inset * 2
            return CGSize(width: width, height: height)
        }
    }

    /// 按屏幕可用区域计算缩略图网格的每页容量与列数。
    /// 高度不足一行时退化为单行，保留原行为；宽度与高度都允许时按 列 × 行 分页。
    func grid(for visibleFrame: CGRect) -> (pageSize: Int, columns: Int) {
        let columns = max(1, Int((visibleFrame.width - 80 + spacing) / (cardWidth + spacing)))
        let rows = max(1, Int((visibleFrame.height - 80 + spacing) / (cardHeight + spacing)))
        return (columns * rows, columns)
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
