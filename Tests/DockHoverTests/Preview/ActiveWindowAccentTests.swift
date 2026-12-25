import AppKit
import Testing
@testable import DockHover

@MainActor
@Suite("窗口预览激活窗口蓝色强调")
struct ActiveWindowAccentTests {
    private func window(number: CGWindowID?, isMinimized: Bool = false) -> AccessibleWindow {
        AccessibleWindow(id: UUID(), element: nil, title: "Window", frame: .zero,
                         windowNumber: number, isMinimized: isMinimized, canClose: true, canMinimize: true)
    }

    @Test("只有前台 App 的焦点窗口算全局激活，后台 App 的焦点窗口不参与强调")
    func onlyFrontmostAppHasActiveWindow() {
        #expect(PreviewModel.globalActiveWindowNumber(applicationIsActive: true, focused: 42) == 42)
        #expect(PreviewModel.globalActiveWindowNumber(applicationIsActive: false, focused: 42) == nil)
        #expect(PreviewModel.globalActiveWindowNumber(applicationIsActive: true, focused: nil) == nil)
    }

    @Test("只有与当前焦点窗口号一致且未最小化的卡片被标为激活")
    func onlyFocusedWindowIsActive() {
        let model = PreviewModel()
        #expect(!model.isActiveWindow(window(number: 42)))

        model.focusedWindowNumber = 42
        #expect(model.isActiveWindow(window(number: 42)))
        #expect(!model.isActiveWindow(window(number: 43)))
        #expect(!model.isActiveWindow(window(number: nil)))
        #expect(!model.isActiveWindow(window(number: 42, isMinimized: true)))

        model.reset()
        #expect(model.focusedWindowNumber == nil)
        #expect(!model.isActiveWindow(window(number: 42)))
    }
}
