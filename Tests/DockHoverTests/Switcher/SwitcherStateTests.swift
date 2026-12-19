import Testing
@testable import DockHover

@Suite("Command+Tab 会话状态")
struct SwitcherStateTests {
    @Test("只按 Command 不进入会话、不拦截事件")
    func commandAlonePassesThrough() {
        var state = SwitcherState()
        #expect(state.handle(.commandDown) == .passThrough)
        #expect(!state.sessionActive)
        #expect(state.handle(.commandUp) == .passThrough)
        #expect(!state.sessionActive)
    }

    @Test("首次 Tab 开始会话，后续 Tab 循环选择")
    func tabCycles() {
        var state = SwitcherState()
        _ = state.handle(.commandDown)
        #expect(state.handle(.tabDown(reverse: false)) == .beginSession(reverse: false))
        #expect(state.sessionActive)
        #expect(state.handle(.tabDown(reverse: false)) == .cycle(reverse: false))
        #expect(state.handle(.tabDown(reverse: true)) == .cycle(reverse: true))
        #expect(!state.overlayVisible)
    }

    @Test("延迟到达后才显示浮层，且只触发一次")
    func overlayDelay() {
        var state = SwitcherState()
        _ = state.handle(.commandDown)
        #expect(state.handle(.overlayDelayElapsed) == .consume)
        _ = state.handle(.tabDown(reverse: false))
        #expect(state.handle(.overlayDelayElapsed) == .showOverlay)
        #expect(state.overlayVisible)
        #expect(state.handle(.overlayDelayElapsed) == .consume)
    }

    @Test("松开 Command 激活选中窗口")
    func releaseActivates() {
        var state = SwitcherState()
        _ = state.handle(.commandDown)
        _ = state.handle(.tabDown(reverse: false))
        #expect(state.handle(.commandUp) == .activate)
        #expect(!state.sessionActive)
        #expect(!state.commandHeld)
    }

    @Test("快速 Cmd+Tab 在浮层出现前松开也激活")
    func quickSwitchActivatesWithoutOverlay() {
        var state = SwitcherState()
        _ = state.handle(.commandDown)
        _ = state.handle(.tabDown(reverse: false))
        #expect(!state.overlayVisible)
        #expect(state.handle(.commandUp) == .activate)
        #expect(state.handle(.overlayDelayElapsed) == .consume)
    }

    @Test("Esc 取消会话且不影响后续快捷键")
    func escapeCancels() {
        var state = SwitcherState()
        _ = state.handle(.commandDown)
        _ = state.handle(.tabDown(reverse: false))
        #expect(state.handle(.escape) == .cancel)
        #expect(!state.sessionActive)
        #expect(state.handle(.escape) == .passThrough)
        #expect(state.handle(.commandUp) == .passThrough)
        #expect(state.handle(.tabDown(reverse: false)) == .beginSession(reverse: false))
    }

    @Test("Shift 引起的重复 flagsChanged 不破坏会话")
    func repeatedCommandDownIsIdempotent() {
        var state = SwitcherState()
        _ = state.handle(.commandDown)
        _ = state.handle(.tabDown(reverse: false))
        #expect(state.handle(.commandDown) == .passThrough)
        #expect(state.sessionActive)
        #expect(state.handle(.tabDown(reverse: true)) == .cycle(reverse: true))
    }

    @Test("强制结束会清空所有会话状态")
    func endResetsState() {
        var state = SwitcherState()
        _ = state.handle(.commandDown)
        _ = state.handle(.tabDown(reverse: false))
        _ = state.handle(.overlayDelayElapsed)
        state.end()
        #expect(!state.sessionActive)
        #expect(!state.commandHeld)
        #expect(!state.tabPressed)
        #expect(!state.overlayVisible)
        #expect(state.handle(.overlayDelayElapsed) == .consume)
    }
}
