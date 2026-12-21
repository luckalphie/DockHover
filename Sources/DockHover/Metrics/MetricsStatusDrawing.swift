import AppKit

/// 菜单栏系统指标视图的双行绘制：上行为数值，下行为标签，块之间用竖线分隔。
/// 图像使用 template 模式，由系统按菜单栏前景色着色，自动适配浅色 / 深色菜单栏。
@MainActor
enum MetricsStatusDrawing {
    private static let topFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    private static let bottomFont = NSFont.systemFont(ofSize: 8.5, weight: .medium)
    /// 网络块上下两行与下方分类标签（CPU / MEM / SEN）同字号，并使用固定宽度，
    /// 避免数值位数变化把菜单栏挤来挤去。
    private static let networkFont = bottomFont
    private static let networkTemplateWidth: CGFloat = {
        let attributes: [NSAttributedString.Key: Any] = [.font: networkFont]
        let top = ("↑ 1024.0 K/s" as NSString).size(withAttributes: attributes).width
        let bottom = ("↓ 1024.0 K/s" as NSString).size(withAttributes: attributes).width
        return ceil(max(top, bottom))
    }()
    private static let horizontalPadding: CGFloat = 4
    private static let separatorGap: CGFloat = 5
    private static let separatorWidth: CGFloat = 1
    private static let separatorInset: CGFloat = 3

    static func image(for blocks: [MetricsStatusBlock]) -> NSImage? {
        guard !blocks.isEmpty else { return nil }
        let topFonts = blocks.map { $0.isNetwork ? networkFont : topFont }
        let bottomFonts = blocks.map { $0.isNetwork ? networkFont : bottomFont }
        let topAttributes = topFonts.map { [NSAttributedString.Key.font: $0] }
        let bottomAttributes = bottomFonts.map { [NSAttributedString.Key.font: $0] }

        let topSizes = blocks.enumerated().map { index, block in
            (block.top as NSString).size(withAttributes: topAttributes[index])
        }
        let bottomSizes = blocks.enumerated().map { index, block in
            (block.bottom as NSString).size(withAttributes: bottomAttributes[index])
        }
        var widths: [CGFloat] = zip(topSizes, bottomSizes).map { ceil(max($0.width, $1.width)) }
        for index in blocks.indices where blocks[index].isNetwork {
            widths[index] = max(widths[index], networkTemplateWidth)
        }

        let topHeights = topFonts.map { ceil($0.ascender - $0.descender) }
        let bottomHeights = bottomFonts.map { ceil($0.ascender - $0.descender) }
        let contentHeights = zip(topHeights, bottomHeights).map { $0 + $1 }
        let contentHeight = contentHeights.max() ?? 0

        let separatorTotal = CGFloat(max(0, blocks.count - 1)) * (separatorGap * 2 + separatorWidth)
        let totalWidth = horizontalPadding * 2 + widths.reduce(0, +) + separatorTotal
        let size = NSSize(width: ceil(totalWidth), height: ceil(contentHeight))

        let image = NSImage(size: size, flipped: false) { rect in
            var x = horizontalPadding
            for (index, block) in blocks.enumerated() {
                let topSize = topSizes[index]
                let bottomSize = bottomSizes[index]
                let blockWidth = widths[index]
                let topHeight = topHeights[index]
                let bottomHeight = bottomHeights[index]
                let verticalOffset = (rect.height - contentHeights[index]) / 2

                // 网络块固定宽度并用左对齐（上下箭头起点一致）；其余块在块宽内居中。
                let topX = block.isNetwork ? x : x + (blockWidth - topSize.width) / 2
                let bottomX = block.isNetwork ? x : x + (blockWidth - bottomSize.width) / 2
                let topRect = NSRect(x: topX,
                                     y: verticalOffset + bottomHeight + (topHeight - topSize.height) / 2,
                                     width: topSize.width, height: topSize.height)
                (block.top as NSString).draw(in: topRect, withAttributes: topAttributes[index])

                let bottomRect = NSRect(x: bottomX,
                                        y: verticalOffset + (bottomHeight - bottomSize.height) / 2,
                                        width: bottomSize.width, height: bottomSize.height)
                (block.bottom as NSString).draw(in: bottomRect, withAttributes: bottomAttributes[index])

                x += blockWidth
                if index < blocks.count - 1 {
                    let separatorX = x + separatorGap + separatorWidth / 2
                    let path = NSBezierPath()
                    path.move(to: NSPoint(x: separatorX, y: separatorInset))
                    path.line(to: NSPoint(x: separatorX, y: rect.height - separatorInset))
                    path.lineWidth = separatorWidth
                    NSColor.black.withAlphaComponent(0.45).setStroke()
                    path.stroke()
                    x += separatorGap * 2 + separatorWidth
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
