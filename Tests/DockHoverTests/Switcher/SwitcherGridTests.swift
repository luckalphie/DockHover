import Testing
import Foundation
import AppKit
@testable import DockHover

@MainActor
@Test("缩略图按列数切成多行且面板高度随行数增长")
func previewGridWrapsIntoRows() {
    let model = SwitcherModel()
    model.displayMode = .preview
    model.columns = 3
    model.pageSize = 6
    model.items = (0..<6).map { i in
        SwitcherWindow(key: .windowNumber(CGWindowID(i + 1)),
                       window: AccessibleWindow(id: UUID(), element: nil, title: "w\(i)", frame: .zero,
                                                windowNumber: CGWindowID(i + 1), isMinimized: false,
                                                canClose: false, canMinimize: false),
                       application: NSRunningApplication(), appName: "App", icon: NSImage(), title: "w\(i)")
    }

    #expect(model.previewColumns == 3)
    #expect(model.previewRows.count == 2)
    #expect(model.previewRows.map(\.count) == [3, 3])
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
    model.columns = 6
    model.pageSize = 6
    model.items = (0..<2).map { i in
        SwitcherWindow(key: .windowNumber(CGWindowID(i + 1)),
                       window: AccessibleWindow(id: UUID(), element: nil, title: "w\(i)", frame: .zero,
                                                windowNumber: CGWindowID(i + 1), isMinimized: false,
                                                canClose: false, canMinimize: false),
                       application: NSRunningApplication(), appName: "App", icon: NSImage(), title: "w\(i)")
    }
    #expect(model.previewColumns == 2)
    #expect(model.previewRows.count == 1)
    #expect(model.panelSize.width == 2 * model.cardWidth + model.spacing + model.inset * 2)
}

@MainActor
@Test("网格按屏幕宽高计算行列空间不足退化为单行")
func gridUsesAvailableSpace() {
    let model = SwitcherModel()
    // 容器宽 900 高 900：宽可放约 4 列，高可放约 5 行。
    let roomy = model.grid(for: CGRect(x: 0, y: 0, width: 900, height: 900))
    #expect(roomy.columns >= 3)
    #expect(roomy.pageSize == roomy.columns * 5)
    #expect(roomy.pageSize > roomy.columns)

    // 矮屏：高度只够一行，容量退化为列数。
    let short = model.grid(for: CGRect(x: 0, y: 0, width: 900, height: 200))
    #expect(short.pageSize == short.columns)
}
