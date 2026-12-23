import AppKit

/// 菜单栏系统指标视图的双行绘制：上行为数值，下行为标签，块之间用竖线分隔。
/// 图像使用 template 模式，由系统按菜单栏前景色着色，自动适配浅色 / 深色菜单栏。
@MainActor
enum MetricsStatusDrawing {
    private static let topFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    private static let bottomFont = NSFont.systemFont(ofSize: 8.5, weight: .medium)
    /// 网络块使用等宽数字字体，保证固定字符宽度的数字不会因字形不同而左右晃动。
    private static let networkFont = NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .medium)
    private static let horizontalPadding: CGFloat = 3
    private static let separatorGap: CGFloat = 4
    private static let separatorWidth: CGFloat = 1
    private static let separatorInset: CGFloat = 3
    private static let networkGap: CGFloat = 2

    // MARK: - Network columns

    private static let networkArrowColumn: CGFloat = {
        let widths = ["↑", "↓"].map { ceil(textWidth($0, font: networkFont)) }
        return widths.max() ?? 0
    }()

    private static let networkValueColumn: CGFloat = {
        let widths = ["999.9", "—"].map { ceil(textWidth($0, font: networkFont)) }
        return widths.max() ?? 0
    }()

    private static let networkUnitColumn: CGFloat = {
        let widths = ["B/s", "K/s", "M/s", "G/s"].map { ceil(textWidth($0, font: networkFont)) }
        return widths.max() ?? 0
    }()

    private static let networkBlockWidth = networkArrowColumn + networkGap
        + networkValueColumn + networkGap + networkUnitColumn

    private struct BlockLayout {
        let block: MetricsStatusBlock
        let width: CGFloat
        let topFont: NSFont
        let bottomFont: NSFont
        let topSize: NSSize
        let bottomSize: NSSize
        let topHeight: CGFloat
        let bottomHeight: CGFloat
        var contentHeight: CGFloat { topHeight + bottomHeight }
    }

    private static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    private static func textSize(_ text: String, font: NSFont) -> NSSize {
        let size = (text as NSString).size(withAttributes: [.font: font])
        return NSSize(width: ceil(size.width), height: ceil(size.height))
    }

    private static func lineHeight(for font: NSFont) -> CGFloat {
        ceil(font.ascender - font.descender)
    }

    private static func scaledFont(_ font: NSFont, factor: CGFloat) -> NSFont {
        let size = max(1, font.pointSize * min(1, max(0.2, factor)))
        return NSFont(descriptor: font.fontDescriptor, size: size) ?? font
    }

    private static func prepare(_ block: MetricsStatusBlock) -> BlockLayout {
        if block.isNetwork {
            let height = lineHeight(for: networkFont)
            return BlockLayout(block: block, width: networkBlockWidth,
                               topFont: networkFont, bottomFont: networkFont,
                               topSize: textSize(block.top, font: networkFont),
                               bottomSize: textSize(block.bottom, font: networkFont),
                               topHeight: height, bottomHeight: height)
        }

        let baseTopSize = textSize(block.top, font: topFont)
        let baseBottomSize = textSize(block.bottom, font: bottomFont)
        let topTemplateWidth = block.topTemplate.map { ceil(textWidth($0, font: topFont)) } ?? baseTopSize.width
        let bottomTemplateWidth = block.bottomTemplate.map { ceil(textWidth($0, font: bottomFont)) } ?? baseBottomSize.width
        // 预留宽度由模板和最宽标签决定；非常见的超宽数值在块内缩小字号，不改变块宽。
        let reservedWidth = max(topTemplateWidth, bottomTemplateWidth, baseBottomSize.width)

        var top = topFont
        var topSize = baseTopSize
        if baseTopSize.width > reservedWidth {
            top = scaledFont(topFont, factor: reservedWidth / baseTopSize.width)
            topSize = textSize(block.top, font: top)
        }
        var bottom = bottomFont
        var bottomSize = baseBottomSize
        if baseBottomSize.width > reservedWidth {
            bottom = scaledFont(bottomFont, factor: reservedWidth / baseBottomSize.width)
            bottomSize = textSize(block.bottom, font: bottom)
        }
        return BlockLayout(block: block, width: reservedWidth,
                           topFont: top, bottomFont: bottom,
                           topSize: topSize, bottomSize: bottomSize,
                           topHeight: lineHeight(for: top), bottomHeight: lineHeight(for: bottom))
    }

    static func image(for blocks: [MetricsStatusBlock]) -> NSImage? {
        guard !blocks.isEmpty else { return nil }
        let layouts = blocks.map { prepare($0) }

        let contentHeight = layouts.map(\.contentHeight).max() ?? 0
        let separatorTotal = CGFloat(max(0, blocks.count - 1)) * (separatorGap * 2 + separatorWidth)
        let totalWidth = horizontalPadding * 2 + layouts.map(\.width).reduce(0, +) + separatorTotal
        let size = NSSize(width: ceil(totalWidth), height: ceil(contentHeight))

        let image = NSImage(size: size, flipped: false) { rect in
            var x = horizontalPadding
            for (index, layout) in layouts.enumerated() {
                if layout.block.isNetwork {
                    drawNetworkBlock(layout, x: x, rect: rect)
                } else {
                    drawRegularBlock(layout, x: x, rect: rect)
                }
                x += layout.width
                if index < layouts.count - 1 {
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

    // MARK: - Drawing

    private static func drawRegularBlock(_ layout: BlockLayout, x: CGFloat, rect: NSRect) {
        let verticalOffset = (rect.height - layout.contentHeight) / 2
        let topX = x + (layout.width - layout.topSize.width) / 2
        let bottomX = x + (layout.width - layout.bottomSize.width) / 2
        let topRect = NSRect(x: topX,
                             y: verticalOffset + layout.bottomHeight + (layout.topHeight - layout.topSize.height) / 2,
                             width: layout.topSize.width, height: layout.topSize.height)
        (layout.block.top as NSString).draw(in: topRect, withAttributes: [.font: layout.topFont])

        let bottomRect = NSRect(x: bottomX,
                                y: verticalOffset + (layout.bottomHeight - layout.bottomSize.height) / 2,
                                width: layout.bottomSize.width, height: layout.bottomSize.height)
        (layout.block.bottom as NSString).draw(in: bottomRect, withAttributes: [.font: layout.bottomFont])
    }

    private struct NetworkParts {
        let arrow: String
        let value: String
        let unit: String?
    }

    private static func splitNetwork(_ text: String) -> NetworkParts {
        let parts = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard let arrow = parts.first else { return NetworkParts(arrow: "", value: "", unit: nil) }
        let value = parts.count > 1 ? parts[1] : ""
        let unit = parts.count > 2 ? parts[2] : nil
        return NetworkParts(arrow: arrow, value: value, unit: unit)
    }

    private static func drawNetworkBlock(_ layout: BlockLayout, x: CGFloat, rect: NSRect) {
        let verticalOffset = (rect.height - layout.contentHeight) / 2
        drawNetworkLine(layout.block.top, x: x, lineY: verticalOffset + layout.bottomHeight,
                        lineHeight: layout.topHeight, textHeight: layout.topSize.height)
        drawNetworkLine(layout.block.bottom, x: x, lineY: verticalOffset,
                        lineHeight: layout.bottomHeight, textHeight: layout.bottomSize.height)
    }

    private static func drawNetworkLine(_ text: String, x: CGFloat, lineY: CGFloat,
                                        lineHeight: CGFloat, textHeight: CGFloat) {
        let parts = splitNetwork(text)
        let y = lineY + (lineHeight - textHeight) / 2

        // 箭头：在固定列内居中。
        let arrowSize = textSize(parts.arrow, font: networkFont)
        let arrowX = x + (networkArrowColumn - arrowSize.width) / 2
        (parts.arrow as NSString).draw(in: NSRect(x: arrowX, y: y, width: arrowSize.width, height: arrowSize.height),
                                       withAttributes: [.font: networkFont])

        // 数值：等宽数字在固定数值列内右对齐；超宽时缩小字号。
        var valueFont = networkFont
        var valueSize = textSize(parts.value, font: valueFont)
        if valueSize.width > networkValueColumn {
            valueFont = scaledFont(networkFont, factor: networkValueColumn / valueSize.width)
            valueSize = textSize(parts.value, font: valueFont)
        }
        let valueRight = x + networkArrowColumn + networkGap + networkValueColumn
        (parts.value as NSString).draw(in: NSRect(x: valueRight - valueSize.width, y: y,
                                                  width: valueSize.width, height: valueSize.height),
                                       withAttributes: [.font: valueFont])

        // 单位：起点固定，字母宽度差异只影响右侧留白，不移动块内其他内容。
        guard let unit = parts.unit else { return }
        let unitSize = textSize(unit, font: networkFont)
        let unitX = valueRight + networkGap
        (unit as NSString).draw(in: NSRect(x: unitX, y: y, width: unitSize.width, height: unitSize.height),
                                withAttributes: [.font: networkFont])
    }
}
