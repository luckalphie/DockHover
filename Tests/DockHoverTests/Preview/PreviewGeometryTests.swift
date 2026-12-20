import Foundation
import Testing
@testable import DockHover

@Suite("预览尺寸和屏幕坐标")
struct PreviewGeometryTests {
    @Test("横向、纵向和超宽窗口始终等比", arguments: [CGSize(width: 1600, height: 900), CGSize(width: 600, height: 1400), CGSize(width: 3200, height: 700)])
    func aspectRatio(source: CGSize) {
        let result = PreviewGeometry.aspectFit(source, inside: CGSize(width: 240, height: 150))
        #expect(abs(result.width / result.height - source.width / source.height) < 0.0001)
        #expect(result.width <= 240 && result.height <= 150)
    }

    @Test("无效尺寸不会传入捕获配置")
    func invalidDimensions() {
        #expect(PreviewGeometry.aspectFit(.zero, inside: CGSize(width: 240, height: 150)) == .zero)
        #expect(PreviewGeometry.aspectFit(CGSize(width: CGFloat.infinity, height: 50), inside: CGSize(width: 240, height: 150)) == .zero)
    }

    @Test("三种 Dock 位置和负坐标副屏均不越界", arguments: [DockEdge.bottom, .left, .right])
    func staysWithinScreen(edge: DockEdge) {
        let screen = CGRect(x: -1440, y: 120, width: 1440, height: 900)
        let anchor = CGRect(x: -1420, y: 130, width: 50, height: 50)
        let frame = PreviewGeometry.panelFrame(size: CGSize(width: 780, height: 290), anchor: anchor, edge: edge, screen: screen)
        #expect(screen.contains(frame))
    }

    @Test("小屏幕限制面板尺寸")
    func oversizedPanel() {
        let screen = CGRect(x: 0, y: 0, width: 600, height: 400)
        let frame = PreviewGeometry.panelFrame(size: CGSize(width: 1000, height: 800), anchor: CGRect(x: 260, y: 0, width: 50, height: 50), edge: .bottom, screen: screen)
        #expect(screen.contains(frame))
        // 最大高度为 400 - 10(上边距) - 7.5(靠近 Dock 一侧留白) = 382.5。
        #expect(frame.width == 580 && abs(frame.height - 382.5) < 0.001)
        #expect(frame.minY == 7.5)
    }

    @Test("底部面板贴近 Dock 下移并保持在可见区域内")
    func bottomPanelSitsCloserToDock() {
        let screen = CGRect(x: 0, y: 60, width: 1440, height: 809)
        let anchor = CGRect(x: 700, y: 2, width: 40, height: 56)
        let frame = PreviewGeometry.panelFrame(size: CGSize(width: 496, height: 194), anchor: anchor, edge: .bottom, screen: screen)
        #expect(frame.minY == screen.minY + PreviewGeometry.dockInset)
        #expect(frame.midX == anchor.midX)
    }

    @Test("AX 坐标转换保留副屏负坐标")
    func coordinateConversion() {
        let result = PreviewGeometry.appKitRect(from: CGRect(x: -500, y: -300, width: 60, height: 60), mainDisplayHeight: 900)
        #expect(result == CGRect(x: -500, y: 1140, width: 60, height: 60))
    }

    @Test("每页列数随屏幕宽度变化并限制上限")
    func columnCount() {
        #expect(PreviewGeometry.columns(screenWidth: 600, cardWidth: 240) == 2)
        #expect(PreviewGeometry.columns(screenWidth: 1440, cardWidth: 240) == 5)
        #expect(PreviewGeometry.columns(screenWidth: 2400, cardWidth: 240) == PreviewGeometry.maxColumns)
        #expect(PreviewGeometry.columns(screenWidth: 120, cardWidth: 240) == 1)
    }

    @Test("鼠标穿过图标与面板之间的空隙时保持显示", arguments: [DockEdge.bottom, .left, .right])
    func panelTransit(edge: DockEdge) {
        let anchor: CGRect
        let panel: CGRect
        let transit: CGPoint
        switch edge {
        case .bottom:
            anchor = CGRect(x: 500, y: 20, width: 60, height: 60)
            panel = CGRect(x: 400, y: 88, width: 260, height: 190)
            transit = CGPoint(x: 530, y: 84)
        case .left:
            anchor = CGRect(x: 20, y: 200, width: 60, height: 60)
            panel = CGRect(x: 88, y: 200, width: 260, height: 190)
            transit = CGPoint(x: 84, y: 230)
        case .right:
            anchor = CGRect(x: 580, y: 200, width: 60, height: 60)
            panel = CGRect(x: 300, y: 200, width: 260, height: 190)
            transit = CGPoint(x: 564, y: 230)
        }
        #expect(PreviewGeometry.inTransit(transit, anchor: anchor, panel: panel, edge: edge))
        #expect(!PreviewGeometry.inTransit(CGPoint(x: 100, y: 100), anchor: anchor, panel: panel, edge: edge))
    }
}
