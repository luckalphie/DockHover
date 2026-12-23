import Foundation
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
        hover.beginMenu(owner: 1)
        #expect(hover.menuOpen)
        // reset 会清掉菜单状态，锁屏 / 休眠 / 显示器变化后不会残留拦截。
        hover.reset()
        #expect(hover.candidate == nil)
        #expect(hover.suppressed == nil)
        #expect(!hover.menuOpen)
        #expect(hover.menuOwner == nil)
        #expect(!hover.isReady(now: 20, delay: 0.4))
    }

    @Test("右键菜单打开时只禁止被右键图标，其他图标到点仍可预览")
    func menuBlocksOnlyOwner() {
        var hover = HoverIntent()
        hover.update(candidate: 1, insidePanel: false, now: 10)
        hover.beginMenu(owner: 1)
        // 被右键的图标：菜单打开期间悬停再久也不就绪。
        hover.update(candidate: 1, insidePanel: false, now: 11)
        #expect(!hover.isReady(now: 12, delay: 0.4))
        // 移到别的图标：不被菜单拦住，到点就绪（由调用方先关掉菜单再显示预览）。
        hover.update(candidate: 2, insidePanel: false, now: 12)
        #expect(!hover.isReady(now: 12.2, delay: 0.4))
        #expect(hover.isReady(now: 12.4, delay: 0.4))
        // 菜单关闭后，被右键的图标恢复正常。
        hover.endMenu()
        hover.update(candidate: 1, insidePanel: false, now: 13)
        #expect(hover.isReady(now: 13.5, delay: 0.4))
    }

    @Test("右键 Dock 空白处没有所属图标时，任意图标都可到点就绪")
    func menuWithoutOwner() {
        var hover = HoverIntent()
        hover.beginMenu(owner: nil)
        hover.update(candidate: 3, insidePanel: false, now: 10)
        #expect(hover.isReady(now: 10.5, delay: 0.4))
        #expect(hover.menuOpen)
        hover.endMenu()
        #expect(!hover.menuOpen)
        #expect(hover.menuOwner == nil)
    }

    @Test("切桌面后整个 Dock 的悬停都被抑制，直到指针离开触发位置")
    func suppressAllUntilExit() {
        var hover = HoverIntent()
        hover.update(candidate: 1, insidePanel: false, now: 10)
        hover.suppressAllUntilExit(at: CGPoint(x: 100, y: 100))
        // 指针原地不动、或只轻微抖动，即便 Dock 命中换成了别的图标也不应就绪。
        hover.update(candidate: 2, insidePanel: false, now: 12)
        let jittered = hover.updateSuppression(at: CGPoint(x: 104, y: 103), now: 12.5)
        #expect(!jittered)
        #expect(hover.suppressedUntilExit)
        #expect(!hover.isReady(now: 12.5, delay: 0.4))
        // 指针真正移动后解除抑制，并重新计满延迟（不能沿用抑制期间累计的时间）。
        let moved = hover.updateSuppression(at: CGPoint(x: 130, y: 100), now: 13)
        #expect(moved)
        #expect(!hover.suppressedUntilExit)
        hover.update(candidate: 2, insidePanel: false, now: 13)
        #expect(!hover.isReady(now: 13.1, delay: 0.4))
        #expect(hover.isReady(now: 13.5, delay: 0.4))
    }
}
