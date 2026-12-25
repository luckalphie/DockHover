import AppKit
import Testing
@testable import DockHover

@Suite("剪贴板图片预览与固定窗口布局")
struct ClipboardPreviewLayoutTests {
    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test("展示尺寸保持比例且不放大")
    func fittedSizeKeepsAspectAndNeverUpscales() {
        let small = ClipboardPreviewLayout.fittedSize(pixelWidth: 100, pixelHeight: 50, maxWidth: 600, maxHeight: 600)
        #expect(small == CGSize(width: 100, height: 50))

        let large = ClipboardPreviewLayout.fittedSize(pixelWidth: 4000, pixelHeight: 2000, maxWidth: 600, maxHeight: 600)
        #expect(large == CGSize(width: 600, height: 300))

        let tall = ClipboardPreviewLayout.fittedSize(pixelWidth: 1000, pixelHeight: 4000, maxWidth: 600, maxHeight: 600)
        #expect(tall == CGSize(width: 150, height: 600))

        // 极端宽高比也不会得到 0 宽或 0 高。
        let strip = ClipboardPreviewLayout.fittedSize(pixelWidth: 100000, pixelHeight: 1, maxWidth: 600, maxHeight: 600)
        #expect(strip.width == 600)
        #expect(strip.height == 1)
    }

    @Test("悬停预览尺寸上限为屏幕可见区域的 55% × 70%，且不超过 640")
    func previewImageSizeLimits() {
        let size = ClipboardPreviewLayout.previewImageSize(pixelWidth: 4000, pixelHeight: 4000, visibleSize: visible.size)
        let limit = min(640, visible.width * 0.55, visible.height * 0.7)
        #expect(size == CGSize(width: floor(limit), height: floor(limit)))

        // 小图保持原尺寸。
        let small = ClipboardPreviewLayout.previewImageSize(pixelWidth: 300, pixelHeight: 200, visibleSize: visible.size)
        #expect(small == CGSize(width: 300, height: 200))
    }

    @Test("固定窗口紧贴图片（无内边距宽边框），小图不小于最小窗口尺寸")
    func pinnedWindowSize() {
        let visibleSize = visible.size
        let pinned = ClipboardPreviewLayout.pinnedWindowSize(pixelWidth: 4000, pixelHeight: 3000, visibleSize: visibleSize)
        let image = ClipboardPreviewLayout.pinnedImageSize(pixelWidth: 4000, pixelHeight: 3000, visibleSize: visibleSize)
        #expect(pinned == image)
        // 小图也保证至少能放下右上角按钮组。
        let tiny = ClipboardPreviewLayout.pinnedWindowSize(pixelWidth: 40, pixelHeight: 20, visibleSize: visibleSize)
        #expect(tiny.width >= ClipboardPreviewLayout.minPinnedWidth)
        #expect(tiny.height >= ClipboardPreviewLayout.minPinnedHeight)
        #expect(pinned.width > 0 && pinned.height > 0)
        #expect(pinned.width <= visibleSize.width && pinned.height <= visibleSize.height)

        // 比例保持。
        let ratio = image.width / image.height
        #expect(abs(ratio - 4000.0 / 3000.0) < 0.01)
    }

    @Test("悬停预览优先放在列表面板左侧，空间不足改放右侧")
    func previewOriginPrefersLeftSide() {
        let list = CGRect(x: 600, y: 200, width: 320, height: 400)
        let size = CGSize(width: 200, height: 150)
        let left = ClipboardPreviewLayout.previewOrigin(listFrame: list, size: size,
                                                        mouse: CGPoint(x: 640, y: 400), visibleFrame: visible)
        #expect(left.x == list.minX - ClipboardPreviewLayout.gap - size.width)
        #expect(left.y == 400 - size.height / 2)

        // 列表贴近左边缘，左侧放不下 → 放右侧。
        let edgeList = CGRect(x: 20, y: 200, width: 320, height: 400)
        let right = ClipboardPreviewLayout.previewOrigin(listFrame: edgeList, size: size,
                                                         mouse: CGPoint(x: 100, y: 400), visibleFrame: visible)
        #expect(right.x == edgeList.maxX + ClipboardPreviewLayout.gap)
    }

    @Test("窗口原点收在屏幕可见区域内")
    func originClampedToVisibleFrame() {
        let size = CGSize(width: 300, height: 200)
        let clamped = ClipboardPreviewLayout.clampedOrigin(CGPoint(x: -500, y: 5000), size: size, visibleFrame: visible)
        #expect(clamped.x == visible.minX + ClipboardPreviewLayout.screenInset)
        #expect(clamped.y == visible.maxY - size.height - ClipboardPreviewLayout.screenInset)

        let inside = CGPoint(x: 100, y: 100)
        #expect(ClipboardPreviewLayout.clampedOrigin(inside, size: size, visibleFrame: visible) == inside)
    }

    @Test("固定窗口原点位于原预览附近且不超出屏幕")
    func pinnedOriginNearPreview() {
        let previewOrigin = CGPoint(x: 100, y: 200)
        let previewSize = CGSize(width: 400, height: 300)
        let pinnedSize = CGSize(width: 300, height: 200)
        let origin = ClipboardPreviewLayout.pinnedOrigin(near: previewOrigin, previewSize: previewSize,
                                                         pinnedSize: pinnedSize, visibleFrame: visible)
        #expect(origin == CGPoint(x: 200, y: 300))

        // 靠近屏幕右下角时被收回可见区域。
        let corner = ClipboardPreviewLayout.pinnedOrigin(near: CGPoint(x: 1200, y: 700), previewSize: previewSize,
                                                         pinnedSize: pinnedSize, visibleFrame: visible)
        #expect(corner.x == visible.maxX - pinnedSize.width - ClipboardPreviewLayout.screenInset)
        #expect(corner.y == visible.maxY - pinnedSize.height - ClipboardPreviewLayout.screenInset)
    }
}
