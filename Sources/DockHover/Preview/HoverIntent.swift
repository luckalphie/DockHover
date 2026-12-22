import CoreGraphics
import Foundation

struct HoverIntent {
    private(set) var candidate: Int32?
    private(set) var enteredAt: TimeInterval = 0
    private(set) var lastInsideAt: TimeInterval = 0
    private(set) var suppressed: Int32?

    mutating func update(candidate newCandidate: Int32?, insidePanel: Bool, now: TimeInterval) {
        if insidePanel {
            lastInsideAt = now
            return
        }
        if newCandidate != suppressed { suppressed = nil }
        if newCandidate != candidate {
            candidate = newCandidate
            enteredAt = now
        }
        if newCandidate != nil { lastInsideAt = now }
    }

    func isReady(now: TimeInterval, delay: TimeInterval) -> Bool {
        candidate != nil && candidate != suppressed && now - enteredAt >= delay
    }

    func shouldDismiss(now: TimeInterval, grace: TimeInterval = 0.32) -> Bool {
        now - lastInsideAt >= grace
    }

    mutating func suppressUntilExit() { suppressed = candidate }
    mutating func reset() { self = HoverIntent() }
}
