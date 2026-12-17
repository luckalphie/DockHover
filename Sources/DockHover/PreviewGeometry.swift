import Foundation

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
        let width = min(size.width, max(1, screen.width - margin * 2))
        let height = min(size.height, max(1, screen.height - margin * 2))
        let origin: CGPoint
        switch edge {
        case .bottom: origin = CGPoint(x: anchor.midX - width / 2, y: anchor.maxY + gap)
        case .left: origin = CGPoint(x: anchor.maxX + gap, y: anchor.midY - height / 2)
        case .right: origin = CGPoint(x: anchor.minX - width - gap, y: anchor.midY - height / 2)
        }
        return CGRect(x: min(max(origin.x, screen.minX + margin), screen.maxX - width - margin),
                      y: min(max(origin.y, screen.minY + margin), screen.maxY - height - margin), width: width, height: height)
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
    var isOnScreen: Bool = true
}

enum WindowMatching {
    /// 优先标题和位置，再按唯一标题匹配。仅标题缺失时允许用唯一几何补齐。
    static func match(accessibility: [WindowDescriptor], capture: [WindowDescriptor]) -> [Int: Int] {
        var result: [Int: Int] = [:]
        var used = Set<Int>()

        func geometricallyEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
            abs(lhs.minX - rhs.minX) < 3 && abs(lhs.minY - rhs.minY) < 3 &&
            abs(lhs.width - rhs.width) < 3 && abs(lhs.height - rhs.height) < 3
        }

        enum MatchRule { case exact, title, missingTitle }
        for rule in [MatchRule.exact, .title, .missingTitle] {
            let remainingAX = accessibility.filter { result[$0.id] == nil }
            let remainingCapture = capture.filter { !used.contains($0.id) }
            var proposals: [Int: [Int]] = [:]
            for window in remainingAX {
                proposals[window.id] = remainingCapture.filter { candidate in
                    switch rule {
                    case .exact:
                        return candidate.title == window.title && geometricallyEqual(window.frame, candidate.frame)
                    case .title:
                        return !window.title.isEmpty && candidate.title == window.title
                    case .missingTitle:
                        return (candidate.title.isEmpty || window.title.isEmpty) &&
                            !window.frame.isEmpty && geometricallyEqual(window.frame, candidate.frame)
                    }
                }.map(\.id)
            }
            for window in remainingAX {
                guard let candidates = proposals[window.id], candidates.count == 1, let candidate = candidates.first,
                      proposals.values.filter({ $0.contains(candidate) }).count == 1 else { continue }
                result[window.id] = candidate
                used.insert(candidate)
            }
        }
        return result
    }

    /// 返回辅助功能窗口是否位于当前可见空间；最小化窗口不参与判断。
    static func currentSpaceStates(accessibility: [WindowDescriptor], system: [WindowDescriptor]) -> [Int: Bool] {
        let matches = match(accessibility: accessibility, capture: system)
        let systemByID = Dictionary(system.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        return matches.compactMapValues { systemByID[$0]?.isOnScreen }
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
