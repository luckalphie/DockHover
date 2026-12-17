import Foundation
import Testing
@testable import DockHover

@Suite("窗口画面匹配")
struct WindowMatchingTests {
    private let first = CGRect(x: 10, y: 20, width: 800, height: 600)
    private let second = CGRect(x: 900, y: 20, width: 800, height: 600)

    @Test("同名窗口按几何一一匹配，不依赖枚举顺序")
    func duplicateTitles() {
        let ax = [WindowDescriptor(id: 0, title: "文档", frame: first), WindowDescriptor(id: 1, title: "文档", frame: second)]
        let sc = [WindowDescriptor(id: 12, title: "文档", frame: second), WindowDescriptor(id: 11, title: "文档", frame: first)]
        #expect(WindowMatching.match(accessibility: ax, capture: sc) == [0: 11, 1: 12])
    }

    @Test("台前调度改变位置时可通过双方唯一标题匹配")
    func uniqueTitleFallback() {
        let ax = [WindowDescriptor(id: 0, title: "唯一项目", frame: first)]
        let sc = [WindowDescriptor(id: 11, title: "唯一项目", frame: second)]
        #expect(WindowMatching.match(accessibility: ax, capture: sc) == [0: 11])
    }

    @Test("同名且几何均不匹配时不猜测")
    func ambiguousTitle() {
        let ax = [WindowDescriptor(id: 0, title: "文档", frame: first), WindowDescriptor(id: 1, title: "文档", frame: first)]
        let sc = [WindowDescriptor(id: 11, title: "文档", frame: second)]
        #expect(WindowMatching.match(accessibility: ax, capture: sc).isEmpty)
    }

    @Test("同名且同几何时不把同一画面分配给多个窗口")
    func ambiguousGeometry() {
        let ax = [WindowDescriptor(id: 0, title: "文档", frame: first), WindowDescriptor(id: 1, title: "文档", frame: first)]
        let sc = [WindowDescriptor(id: 11, title: "文档", frame: first)]
        #expect(WindowMatching.match(accessibility: ax, capture: sc).isEmpty)
    }

    @Test("空标题必须依靠唯一几何，不把任意空标题互相匹配")
    func emptyTitles() {
        let ax = [WindowDescriptor(id: 0, title: "", frame: first)]
        #expect(WindowMatching.match(accessibility: ax, capture: [WindowDescriptor(id: 11, title: "", frame: second)]).isEmpty)
        #expect(WindowMatching.match(accessibility: ax, capture: [WindowDescriptor(id: 11, title: "", frame: first)]) == [0: 11])
    }

    @Test("单侧标题缺失时可用唯一几何补齐")
    func missingTitleFallback() {
        let ax = [WindowDescriptor(id: 0, title: "", frame: first)]
        #expect(WindowMatching.match(accessibility: ax, capture: [WindowDescriptor(id: 11, title: "文档", frame: first)]) == [0: 11])
    }

    @Test("无窗口时直接返回空映射")
    func emptyLists() {
        #expect(WindowMatching.match(accessibility: [], capture: []).isEmpty)
        #expect(WindowMatching.match(accessibility: [], capture: [WindowDescriptor(id: 11, title: "文档", frame: first)]).isEmpty)
    }

    @Test("单窗口按 PID 匹配，忽略 1x1 辅助窗口")
    func singleWindowIgnoresTinyCaptureWindows() {
        let ax = [WindowDescriptor(id: 0, title: "云平台 - Microsoft Edge", frame: first)]
        let capture = [WindowDescriptor(id: 11, title: "", frame: CGRect(x: 0, y: 0, width: 1, height: 1), isSignificant: false),
                       WindowDescriptor(id: 12, title: "云平台 - Microsoft Edge", frame: first)]
        #expect(WindowMatching.match(accessibility: ax, capture: capture) == [0: 12])
    }

    @Test("多窗口仍按标题和几何消歧")
    func multipleWindowsKeepTitleMatching() {
        let ax = [WindowDescriptor(id: 0, title: "文档", frame: first), WindowDescriptor(id: 1, title: "画布", frame: second)]
        let capture = [WindowDescriptor(id: 12, title: "画布", frame: second), WindowDescriptor(id: 11, title: "文档", frame: first)]
        #expect(WindowMatching.match(accessibility: ax, capture: capture) == [0: 11, 1: 12])
    }

    @Test("窗口号优先于标题和几何匹配")
    func windowNumberTakesPriority() {
        let ax = [WindowDescriptor(id: 0, title: "旧标题", frame: first, windowNumber: 11)]
        let capture = [WindowDescriptor(id: 11, title: "新标题", frame: second)]
        #expect(WindowMatching.match(accessibility: ax, capture: capture) == [0: 11])
    }

    @Test("台前调度真实窗口保留，幽灵窗口过滤")
    func stageManagerWindowPresentation() {
        #expect(WindowCapture.isPresentedWindow(attributes: 0x1, tags: 0x300000100480001, parentID: 0, alpha: 1))
        #expect(WindowCapture.isPresentedWindow(attributes: 0x3, tags: 0x300000100082401, parentID: 0, alpha: 1))
        #expect(!WindowCapture.isPresentedWindow(attributes: 0x1, tags: 0x100080001, parentID: 0, alpha: 1))
        #expect(!WindowCapture.isPresentedWindow(attributes: 0x1, tags: 0x200000090040, parentID: 0, alpha: 1))
    }

    @Test("只需校正在侧栏缩小的台前调度代理")
    func stageManagerProxyGeometry() {
        #expect(WindowCapture.isStageManagerProxy(capturedFrame: CGRect(x: 0, y: 0, width: 100, height: 114),
                                                 accessibilityFrame: CGRect(x: 0, y: 0, width: 877, height: 535)))
        #expect(!WindowCapture.isStageManagerProxy(capturedFrame: first, accessibilityFrame: first))
    }

    @Test("排除离屏 undefined 幽灵窗口")
    func hiddenPlaceholderWindow() {
        #expect(WindowCapture.isHiddenPlaceholderWindow(title: " undefined ", isOnScreen: false))
        #expect(!WindowCapture.isHiddenPlaceholderWindow(title: "undefined", isOnScreen: true))
        #expect(!WindowCapture.isHiddenPlaceholderWindow(title: "IM", isOnScreen: false))
    }

}
