import Testing
@testable import DockHover

@Suite("悬停时序")
struct HoverIntentTests {
    @Test("同一图标上的移动不会重置延迟")
    func stableCandidate() {
        var hover = HoverIntent()
        hover.update(candidate: 1, insidePanel: false, now: 10)
        hover.update(candidate: 1, insidePanel: false, now: 10.2)
        #expect(!hover.isReady(now: 10.3, delay: 0.4))
        #expect(hover.isReady(now: 10.5, delay: 0.4))
    }

    @Test("快速跨图标只激活最后停留的应用")
    func switchesCandidate() {
        var hover = HoverIntent()
        hover.update(candidate: 1, insidePanel: false, now: 10)
        hover.update(candidate: 2, insidePanel: false, now: 10.3)
        #expect(!hover.isReady(now: 10.5, delay: 0.4))
        #expect(hover.candidate == 2)
        #expect(hover.isReady(now: 10.8, delay: 0.4))
    }

    @Test("鼠标经过间隙进入面板仍保持显示")
    func transitGrace() {
        var hover = HoverIntent()
        hover.update(candidate: 1, insidePanel: false, now: 10)
        hover.update(candidate: nil, insidePanel: false, now: 10.1)
        #expect(!hover.shouldDismiss(now: 10.2))
        hover.update(candidate: nil, insidePanel: true, now: 10.25)
        #expect(!hover.shouldDismiss(now: 10.5))
        #expect(hover.shouldDismiss(now: 10.6))
    }

    @Test("按 Esc 或完成操作后，不在原图标上立即重开")
    func suppressedUntilExit() {
        var hover = HoverIntent()
        hover.update(candidate: 1, insidePanel: false, now: 10)
        hover.suppressUntilExit()
        hover.update(candidate: 1, insidePanel: false, now: 12)
        #expect(!hover.isReady(now: 12, delay: 0.4))
        hover.update(candidate: nil, insidePanel: false, now: 13)
        hover.update(candidate: 1, insidePanel: false, now: 14)
        #expect(hover.isReady(now: 14.5, delay: 0.4))
    }

    @Test("锁屏或显示器变化后清空候选状态")
    func resetsState() {
        var hover = HoverIntent()
        hover.update(candidate: 1, insidePanel: false, now: 10)
        hover.suppressUntilExit()
        hover.reset()
        #expect(hover.candidate == nil)
        #expect(hover.suppressed == nil)
        #expect(!hover.isReady(now: 20, delay: 0.4))
    }
}
