import Testing
import Foundation
import AppKit
@testable import DockHover

@MainActor
private func makeSwitcherItems(_ count: Int) -> [SwitcherWindow] {
    (0..<count).map { i in
        SwitcherWindow(key: .windowNumber(CGWindowID(i + 1)),
                       window: AccessibleWindow(id: UUID(), element: nil, title: "w\(i)", frame: .zero,
                                                windowNumber: CGWindowID(i + 1), isMinimized: false,
                                                canClose: false, canMinimize: false),
                       application: NSRunningApplication(), appName: "App", icon: NSImage(), title: "w\(i)")
    }
}

@MainActor
@Test("空候选时面板收成一张空卡片尺寸")
func emptySwitcherPanelUsesCardSize() {
    let model = SwitcherModel()
    let expected = CGSize(width: model.cardWidth + model.inset * 2, height: model.cardHeight + model.inset * 2)
    #expect(model.panelSize == expected)
    model.displayMode = .preview
    #expect(model.panelSize == expected)
}

@MainActor
@Test("缩略图按列数切成多行且面板高度随行数增长")
func previewGridWrapsIntoRows() {
    let model = SwitcherModel()
    model.displayMode = .preview
    model.layout = SwitcherGridLayout(columns: 3, maxRows: 2, screenAspect: 1.6)
    model.pageSize = 6
    model.items = makeSwitcherItems(6)

    #expect(model.previewColumns == 3)
    #expect(model.previewRowIndices.map(\.count) == [3, 3])
    let singleRow = CGSize(width: 3 * model.cardWidth + 2 * model.spacing + model.inset * 2,
                           height: model.cardHeight + model.inset * 2)
    #expect(model.panelSize.width == singleRow.width)
    #expect(model.panelSize.height == singleRow.height + model.cardHeight + model.spacing)
}

@MainActor
@Test("候选不足一列时面板按实际数量收窄")
func previewGridShrinksForFewItems() {
    let model = SwitcherModel()
    model.displayMode = .preview
    model.pageSize = 6
    model.items = makeSwitcherItems(2)
    #expect(model.previewColumns == 2)
    #expect(model.previewRowIndices.count == 1)
    #expect(model.panelSize.width == 2 * model.cardWidth + model.spacing + model.inset * 2)
}

@Test("网格按屏幕宽高计算行列空间不足退化为单行")
func gridUsesAvailableSpace() {
    // 容器宽 900 高 900：宽可放约 4 列，高可放约 5 行。
    let roomy = SwitcherGridLayout(visibleFrame: CGRect(x: 0, y: 0, width: 900, height: 900))
    #expect(roomy.columns >= 3)
    #expect(roomy.pageSize == roomy.columns * 5)
    #expect(roomy.pageSize > roomy.columns)

    // 矮屏：高度只够一行，容量退化为列数。
    let short = SwitcherGridLayout(visibleFrame: CGRect(x: 0, y: 0, width: 900, height: 200))
    #expect(short.pageSize == short.columns)
}

@MainActor
@Test("同一页按屏幕比例均衡分行，避免两排过满或末行只剩一张卡")
func previewGridBalancesRows() {
    let model = SwitcherModel()
    model.displayMode = .preview
    // 接近 14 寸 MacBook：7 列容量、5 行容量、可见区域约 16:10。
    model.layout = SwitcherGridLayout(columns: 7, maxRows: 5, screenAspect: 1.68)
    model.pageSize = 35

    model.items = makeSwitcherItems(13)
    #expect(model.previewRowIndices.map(\.count) == [5, 5, 3])
    #expect(model.previewColumns == 5)
    #expect(model.panelSize.width == 5 * model.cardWidth + 4 * model.spacing + model.inset * 2)

    model.items = makeSwitcherItems(24)
    #expect(model.previewRowIndices.map(\.count) == [6, 6, 6, 6])

    model.items = makeSwitcherItems(10)
    #expect(model.previewRowIndices.map(\.count) == [4, 4, 2])

    model.items = makeSwitcherItems(16)
    #expect(model.previewRowIndices.map(\.count) == [6, 6, 4])

    model.items = makeSwitcherItems(7)
    #expect(model.previewRowIndices.map(\.count) == [4, 3])

    model.items = makeSwitcherItems(3)
    #expect(model.previewRowIndices.map(\.count) == [3])

    model.items = makeSwitcherItems(2)
    #expect(model.previewRowIndices.map(\.count) == [2])
}

@Test("排布算法独立可用：按比例挑行数、最长行与均分")
func gridLayoutAlgorithm() {
    let layout = SwitcherGridLayout(columns: 7, maxRows: 5, screenAspect: 1.68)
    #expect(layout.rows(count: 0).isEmpty)
    #expect(layout.rows(count: 13).map(\.count) == [5, 5, 3])
    #expect(layout.columnCount(count: 13) == 5)
    #expect(layout.allRows(count: 13, pageSize: 6) == [[0, 1, 2], [3, 4, 5], [6, 7, 8], [9, 10, 11], [12]])
    #expect(SwitcherGridLayout.split(count: 10, rows: 3) == [0..<4, 4..<8, 8..<10])
}

@MainActor
@Test("均衡网格的全局行覆盖分页，方向键按行移动")
func gridRowsAndNavigation() {
    let model = SwitcherModel()
    model.displayMode = .preview
    model.layout = SwitcherGridLayout(columns: 3, maxRows: 2, screenAspect: 1.6)
    model.pageSize = 6
    model.items = makeSwitcherItems(13)
    #expect(model.gridRows == [[0, 1, 2], [3, 4, 5], [6, 7, 8], [9, 10, 11], [12]])

    let rows = [[0, 1, 2, 3, 4, 5, 6], [7, 8, 9, 10, 11, 12]]
    #expect(SwitcherNavigation.gridTarget(from: 3, direction: .down, rows: rows) == 10)
    #expect(SwitcherNavigation.gridTarget(from: 12, direction: .up, rows: rows) == 5)
    #expect(SwitcherNavigation.gridTarget(from: 5, direction: .up, rows: rows) == nil)
    #expect(SwitcherNavigation.gridTarget(from: 0, direction: .left, rows: rows) == nil)
    #expect(SwitcherNavigation.gridTarget(from: 6, direction: .right, rows: rows) == 7)
    #expect(SwitcherNavigation.gridTarget(from: 12, direction: .right, rows: rows) == nil)
    #expect(SwitcherNavigation.gridTarget(from: 2, direction: .down, rows: [[0, 1, 2], [3, 4]]) == 4)
}
