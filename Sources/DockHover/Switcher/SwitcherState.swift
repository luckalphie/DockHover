import Foundation

/// 纯状态机：只描述 Command+Tab 会话的阶段与语义结果，不接触 CGEvent 或窗口。
struct SwitcherState: Equatable {
    enum Event: Equatable {
        case commandDown
        case commandUp
        case tabDown(reverse: Bool)
        case escape
        case overlayDelayElapsed
    }

    enum Outcome: Equatable {
        case passThrough
        case consume
        case beginSession(reverse: Bool)
        case cycle(reverse: Bool)
        case showOverlay
        case activate
        case cancel
    }

    private(set) var commandHeld = false
    private(set) var sessionActive = false
    private(set) var tabPressed = false
    private(set) var overlayVisible = false

    mutating func handle(_ event: Event) -> Outcome {
        switch event {
        case .commandDown:
            commandHeld = true
            return .passThrough
        case .commandUp:
            commandHeld = false
            guard sessionActive else { return .passThrough }
            reset()
            return .activate
        case .tabDown(let reverse):
            commandHeld = true
            if !sessionActive {
                sessionActive = true
                tabPressed = true
                overlayVisible = false
                return .beginSession(reverse: reverse)
            }
            tabPressed = true
            return .cycle(reverse: reverse)
        case .escape:
            guard sessionActive else { return .passThrough }
            reset()
            return .cancel
        case .overlayDelayElapsed:
            guard sessionActive, commandHeld, tabPressed, !overlayVisible else { return .consume }
            overlayVisible = true
            return .showOverlay
        }
    }

    mutating func end() {
        reset()
    }

    private mutating func reset() {
        commandHeld = false
        sessionActive = false
        tabPressed = false
        overlayVisible = false
    }
}
