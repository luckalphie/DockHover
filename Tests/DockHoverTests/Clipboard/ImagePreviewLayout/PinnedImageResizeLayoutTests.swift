import AppKit
import Testing
@testable import DockHover

@Suite("固定窗口四边四角自由缩放布局")
struct PinnedImageResizeLayoutTests {
    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test("四边与四角命中判定：边各 10pt，角命中相邻两边，中央与窗外不命中")
    func resizeEdgesDetectAllSidesAndCorners() {
        let size = CGSize(width: 400, height: 300)
        #expect(ClipboardPreviewLayout.resizeEdges(atContentPoint: CGPoint(x: 5, y: 150), contentSize: size) == [.left])
        #expect(ClipboardPreviewLayout.resizeEdges(atContentPoint: CGPoint(x: 395, y: 150), contentSize: size) == [.right])
        #expect(ClipboardPreviewLayout.resizeEdges(atContentPoint: CGPoint(x: 200, y: 5), contentSize: size) == [.bottom])
        #expect(ClipboardPreviewLayout.resizeEdges(atContentPoint: CGPoint(x: 200, y: 295), contentSize: size) == [.top])
        #expect(ClipboardPreviewLayout.resizeEdges(atContentPoint: CGPoint(x: 5, y: 5), contentSize: size) == [.left, .bottom])
        #expect(ClipboardPreviewLayout.resizeEdges(atContentPoint: CGPoint(x: 395, y: 5), contentSize: size) == [.right, .bottom])
        #expect(ClipboardPreviewLayout.resizeEdges(atContentPoint: CGPoint(x: 5, y: 295), contentSize: size) == [.left, .top])
        #expect(ClipboardPreviewLayout.resizeEdges(atContentPoint: CGPoint(x: 395, y: 295), contentSize: size) == [.right, .top])
        #expect(ClipboardPreviewLayout.resizeEdges(atContentPoint: CGPoint(x: 200, y: 150), contentSize: size).isEmpty)
        #expect(ClipboardPreviewLayout.resizeEdges(atContentPoint: CGPoint(x: -1, y: 150), contentSize: size).isEmpty)
    }

    @MainActor
    @Test("各方向缩放光标不同且非箭头：左右、上下、两组对角分别对应")
    func cursorForEachEdgeAndCorner() {
        let panelEW = PinnedImagePanel.cursor(for: [.left])
        let panelEWRight = PinnedImagePanel.cursor(for: [.right])
        let panelNS = PinnedImagePanel.cursor(for: [.top])
        let panelNSBottom = PinnedImagePanel.cursor(for: [.bottom])
        let panelNWSE = PinnedImagePanel.cursor(for: [.right, .bottom])
        let panelNESW = PinnedImagePanel.cursor(for: [.left, .bottom])

        #expect(panelEW === panelEWRight)
        #expect(panelNS === panelNSBottom)
        #expect(panelEW !== panelNS)
        #expect(panelEW !== NSCursor.arrow)
        #expect(panelNS !== NSCursor.arrow)
        // 右下(SE) 与 左上(NW) 同一对角光标；左下(SW) 与 右上(NE) 同一对角光标，且两组不同。
        #expect(panelNWSE === PinnedImagePanel.cursor(for: [.left, .top]))
        #expect(panelNESW === PinnedImagePanel.cursor(for: [.right, .top]))
        #expect(panelNWSE !== panelNESW)
        #expect(panelNWSE !== panelEW)
        // 非边缘区域为箭头。
        #expect(PinnedImagePanel.cursor(for: []) === NSCursor.arrow)
        #expect(PinnedImagePanel.cursor(forContentPoint: CGPoint(x: 200, y: 150), contentSize: CGSize(width: 400, height: 300)) === NSCursor.arrow)
    }

    @Test("宽高独立缩放（不保持窗口等比）：只改被拖动的边，图片在内部自适应不变形")
    func resizedFrameResizesOnlyDraggedEdges() {
        let start = CGRect(x: 100, y: 100, width: 400, height: 300)

        // 只拖右边：宽 +100，高完全不变（即使 y 也有位移）。
        let rightOnly = ClipboardPreviewLayout.resizedFrame(startFrame: start, dx: 100, dy: 80, edges: [.right], visibleFrame: visible)
        #expect(rightOnly.size == CGSize(width: 500, height: 300))
        #expect(rightOnly.origin == start.origin)

        // 只拖上边：高 +60，宽不变，底边不动。
        let topOnly = ClipboardPreviewLayout.resizedFrame(startFrame: start, dx: 30, dy: 60, edges: [.top], visibleFrame: visible)
        #expect(topOnly.size == CGSize(width: 400, height: 360))
        #expect(topOnly.origin == start.origin)

        // 拖左边（向右收 50）：宽 -50，右边缘不动，左边左移。
        let leftIn = ClipboardPreviewLayout.resizedFrame(startFrame: start, dx: 50, dy: 0, edges: [.left], visibleFrame: visible)
        #expect(leftIn.size == CGSize(width: 350, height: 300))
        #expect(leftIn.maxX == start.maxX)
        #expect(leftIn.minX == start.minX + 50)

        // 拖下边（向下拉 40）：高 +40，顶边不动。
        let bottomOut = ClipboardPreviewLayout.resizedFrame(startFrame: start, dx: 0, dy: -40, edges: [.bottom], visibleFrame: visible)
        #expect(bottomOut.size == CGSize(width: 400, height: 340))
        #expect(bottomOut.maxY == start.maxY)
        #expect(bottomOut.minY == start.minY - 40)

        // 右下角斜拉：宽 +50、高 +20 各自独立，左上不动。
        let corner = ClipboardPreviewLayout.resizedFrame(startFrame: start, dx: 50, dy: -20, edges: [.right, .bottom], visibleFrame: visible)
        #expect(corner.size == CGSize(width: 450, height: 320))
        #expect(corner.minX == start.minX)
        #expect(corner.maxY == start.maxY)
    }

    @Test("自由缩放限制在最小尺寸与屏幕可见区域内，锚定对侧保持不动")
    func resizedFrameClampsToLimits() {
        let start = CGRect(x: 300, y: 300, width: 400, height: 300)
        let tiny = ClipboardPreviewLayout.resizedFrame(startFrame: start, dx: 10_000, dy: -10_000,
                                                       edges: [.left, .top], visibleFrame: visible)
        #expect(tiny.width == ClipboardPreviewLayout.minPinnedWidth)
        #expect(tiny.height == ClipboardPreviewLayout.minPinnedHeight)
        #expect(tiny.maxX == start.maxX)
        #expect(tiny.minY == start.minY)

        let huge = ClipboardPreviewLayout.resizedFrame(startFrame: start, dx: 100_000, dy: -100_000,
                                                       edges: [.right, .bottom], visibleFrame: visible)
        #expect(huge.width <= visible.width)
        #expect(huge.height <= visible.height)
        #expect(huge.minX >= visible.minX)
        #expect(huge.maxY <= visible.maxY)
    }
}

@MainActor
@Suite("固定窗口交互逻辑")
struct PinnedImageInteractionTests {
    private let contentSize = CGSize(width: 400, height: 300)

    @Test("右上角控件组：关闭在最右、更多在左，命中区域互不重叠且不覆盖图钉图标")
    func controlButtonRectsDoNotOverlap() {
        let close = PinnedImagePanel.closeButtonRect(contentSize: contentSize)
        let more = PinnedImagePanel.moreButtonRect(contentSize: contentSize)
        let controls = PinnedImagePanel.controlsRect(contentSize: contentSize)
        // 关闭按钮在最右，右边距 8pt。
        #expect(close.maxX == contentSize.width - ClipboardPreviewLayout.pinButtonInset)
        #expect(close.maxY == contentSize.height - ClipboardPreviewLayout.pinButtonInset)
        // 更多按钮在关闭按钮左侧，间隔 pinButtonSpacing。
        #expect(more.maxX == close.minX - ClipboardPreviewLayout.pinButtonSpacing)
        #expect(more.minY == close.minY)
        #expect(!more.intersects(close))
        // 控件组覆盖图钉标记（最左）、更多、关闭三者，且右侧与关闭按钮对齐、宽度为三个按钮加两个间隔。
        #expect(controls.minX < more.minX)
        #expect(controls.maxX == close.maxX)
        #expect(controls.width == ClipboardPreviewLayout.controlGroupWidth(count: 3))
        #expect(controls.width == 3 * ClipboardPreviewLayout.pinButtonSize + 2 * ClipboardPreviewLayout.pinButtonSpacing)
        #expect(controls.contains(NSPoint(x: close.midX, y: close.midY)))
        #expect(controls.contains(NSPoint(x: more.midX, y: more.midY)))
        // 控件组内的图钉标记中心（最左侧按钮）也在命中区域内。
        let pinCenter = NSPoint(x: controls.minX + ClipboardPreviewLayout.pinButtonSize / 2, y: controls.midY)
        #expect(controls.contains(pinCenter))
        // 右上角控件组之外的区域不命中（窗口中央、左下角、右下角缩放区）。
        #expect(!controls.contains(NSPoint(x: contentSize.width / 2, y: contentSize.height / 2)))
        #expect(!controls.contains(NSPoint(x: 5, y: 5)))
        #expect(!controls.contains(NSPoint(x: contentSize.width - 5, y: 5)))
    }

    @Test("右上角关闭区只覆盖关闭按钮，不包含左侧图钉图标")
    func closeButtonRectDoesNotCoverPinIcon() {
        let close = PinnedImagePanel.closeButtonRect(contentSize: contentSize)
        // 关闭按钮：22pt，右边距 8pt。
        #expect(close.width == ClipboardPreviewLayout.pinButtonSize)
        #expect(close.maxX == contentSize.width - ClipboardPreviewLayout.pinButtonInset)
        #expect(close.maxY == contentSize.height - ClipboardPreviewLayout.pinButtonInset)

        // 关闭按钮中心命中关闭区。
        #expect(PinnedImagePanel.isOverCloseButton(NSPoint(x: close.midX, y: close.midY), contentSize: contentSize))
        // 左侧图钉图标中心（关闭按钮左侧 4 + 22/2 处）不命中关闭区。
        let pinCenter = NSPoint(x: close.minX - 4 - ClipboardPreviewLayout.pinButtonSize / 2, y: close.midY)
        #expect(!PinnedImagePanel.isOverCloseButton(pinCenter, contentSize: contentSize))
        // 窗口其余区域也不命中。
        #expect(!PinnedImagePanel.isOverCloseButton(NSPoint(x: 10, y: 10), contentSize: contentSize))
    }

    @Test("面板光标对每条边与每个角分别给出正确方向光标")
    func panelCursorForAllEdges() {
        let edges: [ClipboardPreviewLayout.ResizeEdges] = [
            [.left], [.right], [.top], [.bottom],
            [.left, .bottom], [.right, .bottom], [.left, .top], [.right, .top],
        ]
        for edge in edges {
            #expect(PinnedImagePanel.cursor(for: edge) !== NSCursor.arrow)
        }
        #expect(PinnedImagePanel.cursor(forContentPoint: CGPoint(x: 200, y: 150), contentSize: contentSize) === NSCursor.arrow)
    }
}
