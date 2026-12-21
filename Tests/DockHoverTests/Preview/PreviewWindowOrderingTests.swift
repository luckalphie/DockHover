import Testing
import CoreGraphics
import Foundation
@testable import DockHover

@Suite("预览窗口拖拽排序")
struct PreviewWindowOrderingTests {
    private func window(_ number: CGWindowID) -> AccessibleWindow {
        AccessibleWindow(id: UUID(), element: nil, title: "w\(number)", frame: .zero,
                         windowNumber: number, isMinimized: false, canClose: false, canMinimize: false)
    }

    @Test("按保存的窗口号顺序排列，新窗口排在末尾")
    func ordersBySavedNumbers() {
        let windows = [window(1), window(2), window(3)]
        #expect(PreviewWindowOrdering.ordered(windows, by: [3, 1]).map(\.windowNumber) == [3, 1, 2])
        #expect(PreviewWindowOrdering.ordered(windows, by: []).map(\.windowNumber) == [1, 2, 3])
    }

    @Test("向左或向右移到目标下标")
    func movesToIndex() {
        let windows = [window(1), window(2), window(3)]
        #expect(PreviewWindowOrdering.moving(windows, number: 3, toIndex: 0).map(\.windowNumber) == [3, 1, 2])
        #expect(PreviewWindowOrdering.moving(windows, number: 1, toIndex: 2).map(\.windowNumber) == [2, 3, 1])
        #expect(PreviewWindowOrdering.moving(windows, number: 2, toIndex: 2).map(\.windowNumber) == [1, 3, 2])
        #expect(PreviewWindowOrdering.moving(windows, number: 2, toIndex: 1).map(\.windowNumber) == [1, 2, 3])
    }

    @Test("拖动不存在的窗口或越界下标不改变顺序")
    func ignoresUnknownWindow() {
        let windows = [window(1), window(2)]
        #expect(PreviewWindowOrdering.moving(windows, number: 99, toIndex: 0).map(\.windowNumber) == [1, 2])
        #expect(PreviewWindowOrdering.moving(windows, number: 1, toIndex: 9).map(\.windowNumber) == [1, 2])
    }

    @Test("顺序的持久化编解码")
    func encodesAndDecodes() {
        let order: [CGWindowID] = [5, 2, 9]
        #expect(PreviewWindowOrdering.decode(PreviewWindowOrdering.encode(order)) == order)
        #expect(PreviewWindowOrdering.decode(nil).isEmpty)
    }
}

@MainActor
private func makeWindow(_ number: CGWindowID) -> AccessibleWindow {
    AccessibleWindow(id: UUID(), element: nil, title: "w\(number)", frame: .zero,
                     windowNumber: number, isMinimized: false, canClose: false, canMinimize: false)
}

@MainActor
@Test("模型拖拽排序后按应用保存顺序，并在刷新后重新应用")
func modelReorderPersists() {
    let bundleID = "com.dockhover.test.order.\(UUID().uuidString)"
    defer { UserDefaults.standard.removeObject(forKey: PreviewWindowOrdering.key(for: bundleID)) }
    let model = PreviewModel()
    model.applicationBundleID = bundleID
    let windows: [AccessibleWindow] = [makeWindow(10), makeWindow(20), makeWindow(30)]
    model.windows = windows

    model.moveWindow(dragged: 30, toIndex: 0)
    #expect(model.windows.map(\.windowNumber) == [30, 10, 20])

    model.windows = windows
    model.applySavedOrder()
    #expect(model.windows.map(\.windowNumber) == [30, 10, 20])
}

@MainActor
@Test("向右拖一格能真正换位")
func modelReorderRightward() {
    let bundleID = "com.dockhover.test.order.right.\(UUID().uuidString)"
    defer { UserDefaults.standard.removeObject(forKey: PreviewWindowOrdering.key(for: bundleID)) }
    let model = PreviewModel()
    model.applicationBundleID = bundleID
    model.windows = [makeWindow(10), makeWindow(20), makeWindow(30)]
    model.moveWindow(dragged: 10, toIndex: 1)
    #expect(model.windows.map(\.windowNumber) == [20, 10, 30])
}

@MainActor
@Test("拖拽结束后短时间内抑制卡片点击，避免误激活窗口")
func focusSuppressedAfterDrag() {
    let model = PreviewModel()
    #expect(!model.shouldSuppressFocus(now: 100))
    model.markReorderEnded(at: 100)
    #expect(model.shouldSuppressFocus(now: 100.2))
    #expect(!model.shouldSuppressFocus(now: 100.5))
}
