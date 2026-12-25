import CoreGraphics

/// 剪贴板图片悬停预览 / 固定图片窗口共用的纯布局计算，便于单测。
enum ClipboardPreviewLayout {
    /// 悬停预览相对屏幕可见区域的最大比例与绝对上限（与原有悬停预览一致）。
    static let previewMaxWidth: CGFloat = 640
    static let previewMaxHeight: CGFloat = 640
    static let previewWidthRatio: CGFloat = 0.55
    static let previewHeightRatio: CGFloat = 0.7
    /// 固定窗口相对屏幕可见区域的最大比例与绝对上限，比悬停预览略大。
    static let pinnedWidthRatio: CGFloat = 0.7
    static let pinnedHeightRatio: CGFloat = 0.8
    static let gap: CGFloat = 8
    /// 固定窗口的最小尺寸，避免缩得太小后按钮挤在一起。
    static let minPinnedWidth: CGFloat = 120
    static let minPinnedHeight: CGFloat = 120
    /// 右上角悬浮按钮（图钉 / 更多 / 关闭）距窗口边缘的间距、按钮边长与按钮间距。
    static let pinButtonInset: CGFloat = 8
    static let pinButtonSize: CGFloat = 22
    static let pinButtonSpacing: CGFloat = 4
    /// 窗口与屏幕可见区域边缘的最小距离。
    static let screenInset: CGFloat = 8

    /// 右上角悬浮按钮组（从右往左排列）的总宽度：`count` 个按钮加上按钮间 `pinButtonSpacing` 的间隔。
    static func controlGroupWidth(count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * pinButtonSize + CGFloat(count - 1) * pinButtonSpacing
    }

    /// 右上角悬浮按钮组中第 `index` 个按钮（从右往左数，0 为最右侧）的矩形，窗口内容坐标（原点在左下角）。
    /// 预览窗与固定窗的按钮组都从右上角开始、按钮间以 `pinButtonSpacing` 间隔排列，命中区域与 SwiftUI 布局共用此计算。
    static func controlButtonRect(indexFromTrailing index: Int, contentSize: CGSize) -> CGRect {
        let trailing = CGFloat(index) * (pinButtonSize + pinButtonSpacing)
        return CGRect(x: contentSize.width - pinButtonInset - pinButtonSize - trailing,
                      y: contentSize.height - pinButtonInset - pinButtonSize,
                      width: pinButtonSize, height: pinButtonSize)
    }

    /// 右上角整组按钮的区域（`count` 个按钮，含按钮间间隔），窗口内容坐标。
    static func controlGroupRect(count: Int, contentSize: CGSize) -> CGRect {
        let width = controlGroupWidth(count: count)
        return CGRect(x: contentSize.width - pinButtonInset - width,
                      y: contentSize.height - pinButtonInset - pinButtonSize,
                      width: width, height: pinButtonSize)
    }

    /// 按像素尺寸计算展示尺寸：保持比例、不放大，并收在 `maxWidth × maxHeight` 内。
    static func fittedSize(pixelWidth: Int, pixelHeight: Int, maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        let pixelSize = CGSize(width: CGFloat(max(1, pixelWidth)), height: CGFloat(max(1, pixelHeight)))
        let scale = min(1, maxWidth / pixelSize.width, maxHeight / pixelSize.height)
        return CGSize(width: max(1, floor(pixelSize.width * scale)), height: max(1, floor(pixelSize.height * scale)))
    }

    /// 悬停预览的图片展示尺寸。
    static func previewImageSize(pixelWidth: Int, pixelHeight: Int, visibleSize: CGSize) -> CGSize {
        let maxWidth = min(previewMaxWidth, visibleSize.width * previewWidthRatio)
        let maxHeight = min(previewMaxHeight, visibleSize.height * previewHeightRatio)
        return fittedSize(pixelWidth: pixelWidth, pixelHeight: pixelHeight, maxWidth: maxWidth, maxHeight: maxHeight)
    }

    /// 固定窗口的图片展示尺寸。
    static func pinnedImageSize(pixelWidth: Int, pixelHeight: Int, visibleSize: CGSize) -> CGSize {
        let maxWidth = max(minPinnedWidth, min(previewMaxWidth, visibleSize.width * pinnedWidthRatio))
        let maxHeight = max(minPinnedHeight, min(previewMaxHeight, visibleSize.height * pinnedHeightRatio))
        return fittedSize(pixelWidth: pixelWidth, pixelHeight: pixelHeight, maxWidth: maxWidth, maxHeight: maxHeight)
    }

    /// 固定窗口整体尺寸：紧贴图片（不留内边距），最小不小于 minPinnedWidth × minPinnedHeight 以便容纳右上角按钮。
    static func pinnedWindowSize(pixelWidth: Int, pixelHeight: Int, visibleSize: CGSize) -> CGSize {
        let image = pinnedImageSize(pixelWidth: pixelWidth, pixelHeight: pixelHeight, visibleSize: visibleSize)
        return CGSize(width: max(minPinnedWidth, image.width), height: max(minPinnedHeight, image.height))
    }

    /// 缩放手柄命中的边缘（四边与四角可组合）：内容坐标以左下为原点。
    struct ResizeEdges: OptionSet, Equatable {
        let rawValue: Int
        static let left = ResizeEdges(rawValue: 1 << 0)
        static let right = ResizeEdges(rawValue: 1 << 1)
        static let top = ResizeEdges(rawValue: 1 << 2)
        static let bottom = ResizeEdges(rawValue: 1 << 3)
    }

    /// 边缘缩放手柄的宽度（四条边各 `resizeEdgeInset` pt，角上自然相交成角部区域）。
    static let resizeEdgeInset: CGFloat = 10

    /// 判断窗口内容坐标下的点落在哪条（些）边缘上；窗口正中央或窗口外返回空集。
    static func resizeEdges(atContentPoint point: CGPoint, contentSize: CGSize) -> ResizeEdges {
        guard contentSize.width > 0, contentSize.height > 0,
              point.x >= 0, point.x <= contentSize.width, point.y >= 0, point.y <= contentSize.height else { return [] }
        var edges: ResizeEdges = []
        if point.x < resizeEdgeInset { edges.insert(.left) }
        else if point.x > contentSize.width - resizeEdgeInset { edges.insert(.right) }
        if point.y < resizeEdgeInset { edges.insert(.bottom) }
        else if point.y > contentSize.height - resizeEdgeInset { edges.insert(.top) }
        return edges
    }

    /// 八向 Cursor Rects 区域（内容坐标，左下原点）：四条边 + 四个角。
    /// 顶边与右上角角部会避开右上角控件组（width 可能为 0，由调用方过滤）。
    static func cursorRectZones(contentSize: CGSize, controlsExclusion: CGRect?) -> [(rect: CGRect, edges: ResizeEdges)] {
        guard contentSize.width > 0, contentSize.height > 0 else { return [] }
        let t = resizeEdgeInset
        let w = contentSize.width, h = contentSize.height
        let exclusion = controlsExclusion ?? .zero
        let topRightCornerMinX = exclusion.width > 0 ? max(w - t, exclusion.maxX) : w - t
        let topStripMaxX = exclusion.width > 0 ? min(w - t, exclusion.minX) : w - t
        return [
            (CGRect(x: 0, y: t, width: t, height: max(0, h - t * 2)), [.left]),
            (CGRect(x: w - t, y: t, width: t, height: max(0, h - t * 2)), [.right]),
            (CGRect(x: t, y: 0, width: max(0, w - t * 2), height: t), [.bottom]),
            (CGRect(x: t, y: h - t, width: max(0, topStripMaxX - t), height: t), [.top]),
            (CGRect(x: 0, y: 0, width: t, height: t), [.left, .bottom]),
            (CGRect(x: w - t, y: 0, width: t, height: t), [.right, .bottom]),
            (CGRect(x: 0, y: h - t, width: t, height: t), [.left, .top]),
            (CGRect(x: topRightCornerMinX, y: h - t, width: max(0, w - topRightCornerMinX), height: t), [.right, .top]),
        ]
    }

    /// 自由边缘缩放（不要求窗口保持原宽高比，图片在窗口内按原比例自适应留白）：
    /// - 只缩放 `edges` 指定的边，拖左边/下边时保持对侧（右/上）边缘不动；
    /// - 宽高各自限制在最小尺寸与屏幕可见区域之间，最后把原点收进可见区域。
    static func resizedFrame(startFrame: CGRect, dx: CGFloat, dy: CGFloat, edges: ResizeEdges,
                             visibleFrame: CGRect) -> CGRect {
        guard startFrame.width > 0, startFrame.height > 0, !edges.isEmpty else { return startFrame }
        var width = startFrame.width
        var height = startFrame.height
        if edges.contains(.right) { width = startFrame.width + dx }
        else if edges.contains(.left) { width = startFrame.width - dx }
        if edges.contains(.bottom) { height = startFrame.height - dy }
        else if edges.contains(.top) { height = startFrame.height + dy }

        let maxWidth = max(minPinnedWidth, visibleFrame.width - screenInset * 2)
        let maxHeight = max(minPinnedHeight, visibleFrame.height - screenInset * 2)
        width = min(max(width, minPinnedWidth), maxWidth)
        height = min(max(height, minPinnedHeight), maxHeight)

        var origin = startFrame.origin
        if edges.contains(.left) { origin.x = startFrame.maxX - width }
        if edges.contains(.bottom) { origin.y = startFrame.maxY - height }
        let newSize = CGSize(width: width, height: height)
        origin = clampedOrigin(origin, size: newSize, visibleFrame: visibleFrame)
        return CGRect(origin: origin, size: newSize)
    }

    /// 把窗口原点收在屏幕可见区域内。
    static func clampedOrigin(_ origin: CGPoint, size: CGSize, visibleFrame: CGRect) -> CGPoint {
        let minX = visibleFrame.minX + screenInset
        let maxX = max(minX, visibleFrame.maxX - size.width - screenInset)
        let minY = visibleFrame.minY + screenInset
        let maxY = max(minY, visibleFrame.maxY - size.height - screenInset)
        return CGPoint(x: min(max(origin.x, minX), maxX), y: min(max(origin.y, minY), maxY))
    }

    /// 悬停预览原点：优先列表面板左侧，空间不足再放右侧；垂直方向以鼠标所在行为中心并收在屏幕内。
    static func previewOrigin(listFrame: CGRect, size: CGSize, mouse: CGPoint, visibleFrame: CGRect) -> CGPoint {
        var origin = CGPoint.zero
        if listFrame.isEmpty {
            origin = CGPoint(x: mouse.x + 12, y: mouse.y - size.height / 2)
        } else {
            let leftSpace = listFrame.minX - gap - (visibleFrame.minX + screenInset)
            let rightSpace = (visibleFrame.maxX - screenInset) - (listFrame.maxX + gap)
            if leftSpace >= size.width {
                origin.x = listFrame.minX - gap - size.width
            } else if rightSpace >= size.width {
                origin.x = listFrame.maxX + gap
            } else if leftSpace >= rightSpace {
                origin.x = listFrame.minX - gap - size.width
            } else {
                origin.x = listFrame.maxX + gap
            }
        }
        origin.y = mouse.y - size.height / 2
        return clampedOrigin(origin, size: size, visibleFrame: visibleFrame)
    }

    /// 固定窗口原点：以原预览的位置为准（原位置固定），只做屏幕可见区域内的收边，不与已有窗口做错开处理。
    static func pinnedOrigin(near previewOrigin: CGPoint, previewSize: CGSize, pinnedSize: CGSize,
                             visibleFrame: CGRect) -> CGPoint {
        let candidate = CGPoint(x: previewOrigin.x + previewSize.width - pinnedSize.width,
                                y: previewOrigin.y + previewSize.height - pinnedSize.height)
        return clampedOrigin(candidate, size: pinnedSize, visibleFrame: visibleFrame)
    }
}
