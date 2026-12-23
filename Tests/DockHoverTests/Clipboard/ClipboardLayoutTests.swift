import Testing
import CoreGraphics
@testable import DockHover

@Suite("剪贴板面板布局")
struct ClipboardLayoutTests {
    @Test("面板最大高度为屏幕高度的一半")
    func maximumPanelHeightIsHalfScreen() {
        #expect(ClipboardLayout.maximumPanelHeight(screenHeight: 1440, visibleHeight: 1346) == 720)
        #expect(ClipboardLayout.maximumPanelHeight(screenHeight: 956, visibleHeight: 924) == 478)
    }

    @Test("带备注的收藏行更高")
    func notedRowHeight() {
        #expect(ClipboardLayout.rowHeight(hasNote: false) == ClipboardLayout.panelRowHeight)
        #expect(ClipboardLayout.rowHeight(hasNote: true) == ClipboardLayout.panelNotedRowHeight)
        #expect(ClipboardLayout.panelNotedRowHeight > ClipboardLayout.panelRowHeight)
    }

    @Test("最大高度不会超出屏幕可见区域")
    func maximumPanelHeightFitsVisibleArea() {
        #expect(ClipboardLayout.maximumPanelHeight(screenHeight: 1440, visibleHeight: 600) == 584)
        #expect(ClipboardLayout.maximumPanelHeight(screenHeight: 0, visibleHeight: 0)
                == ClipboardLayout.fallbackMaxPanelHeight)
        #expect(ClipboardLayout.maximumPanelHeight(screenHeight: 300, visibleHeight: 280)
                == ClipboardLayout.minPanelHeight)
    }
}
