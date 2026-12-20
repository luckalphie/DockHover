import Foundation
import CoreGraphics

enum DockEdge: String {
    case bottom, left, right
}

enum PreviewGeometry {
    static let margin: CGFloat = 10
    static let inset: CGFloat = 6
    static let spacing: CGFloat = 4
    static let headerHeight: CGFloat = 32
    static let pagerHeight: CGFloat = 28
    static let maxColumns = 6
    /// 靠近 Dock 一侧的留白比其余边距少 2.5 点，使面板整体下移遮住系统浮窗提示。
    static let dockInset: CGFloat = 7.5

    static func columns(screenWidth: CGFloat, cardWidth: CGFloat) -> Int {
        let available = screenWidth - 2 * (margin + inset)
        return min(maxColumns, max(1, Int((available + spacing) / (cardWidth + spacing))))
    }

    // 图标和预览之间有一段空隙，鼠标缓慢穿过时也应保持面板打开。
    static func inTransit(_ point: CGPoint, anchor: CGRect, panel: CGRect, edge: DockEdge) -> Bool {
        switch edge {
        case .bottom:
            return point.y >= anchor.maxY && point.y <= panel.minY &&
                point.x >= anchor.minX - 12 && point.x <= anchor.maxX + 12
        case .left:
            return point.x >= anchor.maxX && point.x <= panel.minX &&
                point.y >= anchor.minY - 12 && point.y <= anchor.maxY + 12
        case .right:
            return point.x <= anchor.minX && point.x >= panel.maxX &&
                point.y >= anchor.minY - 12 && point.y <= anchor.maxY + 12
        }
    }

    /// 图片和预览框使用同一个缩放比例，留白而不拉伸。尺寸单位均为点或均为像素。
    static func aspectFit(_ source: CGSize, inside bounds: CGSize) -> CGSize {
        guard source.width.isFinite, source.height.isFinite, bounds.width.isFinite, bounds.height.isFinite,
              source.width > 0, source.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let scale = min(bounds.width / source.width, bounds.height / source.height)
        return CGSize(width: source.width * scale, height: source.height * scale)
    }

    static func panelFrame(size: CGSize, anchor: CGRect, edge: DockEdge, screen: CGRect) -> CGRect {
        let gap: CGFloat = 8
        let facingDock = edge == .bottom
        let width = min(size.width, max(1, screen.width - (facingDock ? margin * 2 : margin + dockInset)))
        let height = min(size.height, max(1, screen.height - (facingDock ? margin + dockInset : margin * 2)))
        var origin: CGPoint
        switch edge {
        case .bottom: origin = CGPoint(x: anchor.midX - width / 2, y: anchor.maxY + gap)
        case .left: origin = CGPoint(x: anchor.maxX + gap, y: anchor.midY - height / 2)
        case .right: origin = CGPoint(x: anchor.minX - width - gap, y: anchor.midY - height / 2)
        }
        let minX = screen.minX + (edge == .left ? dockInset : margin)
        let maxX = screen.maxX - width - (edge == .right ? dockInset : margin)
        let minY = screen.minY + (edge == .bottom ? dockInset : margin)
        return CGRect(x: min(max(origin.x, minX), maxX),
                      y: min(max(origin.y, minY), screen.maxY - height - margin),
                      width: width, height: height)
    }

    /// AX/Quartz 原点在主屏左上角，AppKit 原点在主屏左下角；副屏坐标可为负数。
    static func appKitRect(from quartzRect: CGRect, mainDisplayHeight: CGFloat) -> CGRect {
        CGRect(x: quartzRect.minX, y: mainDisplayHeight - quartzRect.maxY, width: quartzRect.width, height: quartzRect.height)
    }
}

struct WindowDescriptor: Equatable {
    let id: Int
    let title: String
    let frame: CGRect
    var windowNumber: CGWindowID? = nil
    var ownerPID: pid_t? = nil
    var isOnScreen: Bool = true
    var isSignificant: Bool = true
    var locationLabel: String? = nil
    var locationDisplayID: String? = nil
    var locationSpaceID: UInt64? = nil

    /// 切换器补齐窗口时使用的几何准入，与 WindowAdmission.isStandardWindow 的尺寸门槛一致。
    static func minimalFrame(_ frame: CGRect) -> CGRect? {
        guard !frame.isEmpty, frame.width > 80, frame.height > 50 else { return nil }
        return frame
    }
}

enum WindowMatching {
    /// ScreenCaptureKit 已按 PID 过滤；只在多个有效窗口间用标题和几何消歧。
    static func match(accessibility: [WindowDescriptor], capture: [WindowDescriptor]) -> [Int: Int] {
        let candidates = capture.filter(\.isSignificant)
        guard !candidates.isEmpty else { return [:] }
        guard let firstWindow = accessibility.first else { return [:] }

        var result: [Int: Int] = [:]
        var used = Set<Int>()
        for window in accessibility {
            guard let number = window.windowNumber,
                  candidates.contains(where: { CGWindowID($0.id) == number }) else { continue }
            result[window.id] = Int(number)
            used.insert(Int(number))
        }

        guard accessibility.count > 1 else {
            if let match = result[firstWindow.id] {
                return [firstWindow.id: match]
            }
            guard firstWindow.windowNumber == nil else { return [:] }
            if !firstWindow.title.isEmpty {
                let titleMatches = candidates.filter { $0.title == firstWindow.title }
                if titleMatches.count == 1, let match = titleMatches.first {
                    return [firstWindow.id: match.id]
                }
            }
            let geometryMatches = candidates.filter { geometricallyEqual($0.frame, firstWindow.frame) }
            if geometryMatches.count == 1, let match = geometryMatches.first {
                return [firstWindow.id: match.id]
            }
            return [:]
        }

        func matchesGeometry(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
            abs(lhs.minX - rhs.minX) < 3 && abs(lhs.minY - rhs.minY) < 3 &&
            abs(lhs.width - rhs.width) < 3 && abs(lhs.height - rhs.height) < 3
        }

        enum MatchRule { case exact, title, missingTitle }
        for rule in [MatchRule.exact, .title, .missingTitle] {
            // AX 已提供窗口号时，缺少截图不能改配到同名的其他窗口。
            let remainingAX = accessibility.filter { result[$0.id] == nil && $0.windowNumber == nil }
            let remainingCapture = candidates.filter { !used.contains($0.id) }
            var proposals: [Int: [Int]] = [:]
            for window in remainingAX {
                proposals[window.id] = remainingCapture.filter { candidate in
                    if rule == .exact {
                        return candidate.title == window.title && matchesGeometry(window.frame, candidate.frame)
                    }
                    if rule == .title {
                        return !window.title.isEmpty && candidate.title == window.title
                    }
                    return (candidate.title.isEmpty || window.title.isEmpty) &&
                        !window.frame.isEmpty && matchesGeometry(window.frame, candidate.frame)
                }.map(\.id)
            }
            for window in remainingAX {
                guard let matches = proposals[window.id], matches.count == 1, let candidate = matches.first,
                      proposals.values.filter({ $0.contains(candidate) }).count == 1 else { continue }
                result[window.id] = candidate
                used.insert(candidate)
            }
        }

        return result
    }

    private static func geometricallyEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) < 3 && abs(lhs.minY - rhs.minY) < 3 &&
        abs(lhs.width - rhs.width) < 3 && abs(lhs.height - rhs.height) < 3
    }

}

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
