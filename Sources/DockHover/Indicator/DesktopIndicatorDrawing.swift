import AppKit

/// 右下角固定编号角标的定位规则。坐标使用 AppKit 的屏幕坐标系（原点在左下角）。
enum DesktopIndicatorGeometry {
    static let cornerMargin: CGFloat = 18
    /// 角标窗口位于壁纸之上、桌面图标和普通窗口之下，看起来像嵌在桌面背景里。
    static let cornerWindowLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))

    static func cornerFrame(badgeSize: CGSize, visibleFrame: CGRect, screenFrame: CGRect,
                            margin: CGFloat = cornerMargin) -> CGRect {
        // visibleFrame 已排除菜单栏和 Dock；屏幕极小时缩小边距，避免角标被推出可见区域。
        let horizontalInset = min(margin, max(0, (visibleFrame.width - badgeSize.width) / 2))
        // 底部 Dock 会压缩 visibleFrame.minY。此时把角标垂直居中到 Dock 所占的条带里，
        // 而不是悬在 Dock 上方；Dock 在侧面或自动隐藏时仍按可见区域右下角定位。
        let bottomDockInset = max(0, visibleFrame.minY - screenFrame.minY)
        let y: CGFloat
        if bottomDockInset > 0 {
            y = screenFrame.minY + max(0, (bottomDockInset - badgeSize.height) / 2)
        } else {
            let verticalInset = min(margin, max(0, (visibleFrame.height - badgeSize.height) / 2))
            y = visibleFrame.minY + verticalInset
        }
        return CGRect(x: visibleFrame.maxX - badgeSize.width - horizontalInset,
                      y: y,
                      width: badgeSize.width,
                      height: badgeSize.height)
    }
}

/// 为菜单栏和右下角角标生成编号图像。按编号缓存位图，提前为所有桌面编号渲染，
/// 切换桌面时直接复用；应用外观变化时由控制器调用 invalidate 后重新预热。
@MainActor
final class DesktopBadgeRenderer {
    private enum Style: Hashable {
        case menuBar
        case corner
    }

    private struct Key: Hashable {
        let number: Int
        let style: Style
    }

    private struct BadgeMetrics {
        let fontSize: CGFloat
        let insetX: CGFloat
        let minWidth: CGFloat
        let minHeight: CGFloat
        let cornerRadius: CGFloat
        let borderWidth: CGFloat
        let borderInset: NSSize
        let verticalOffset: CGFloat
    }

    private struct BadgeColors {
        let background: NSColor
        let foreground: NSColor
        let border: NSColor
        let textStroke: NSColor?
        let textOutlineWidth: CGFloat?
    }

    private var cache: [Key: NSImage] = [:]
    var cachedImageCount: Int { cache.count }

    /// 带圆角矩形边框的菜单栏编号徽章。暗色主题白底黑字，浅色主题黑底白字，保证高对比。
    func menuBarImage(for number: Int) -> NSImage {
        image(for: number, style: .menuBar)
    }

    /// 右下角固定展示的编号角标：与菜单栏图标同款配色，但尺寸更大、更醒目。
    func cornerImage(for number: Int) -> NSImage {
        image(for: number, style: .corner)
    }

    /// 按当前所有显示器中最大的桌面数量，提前渲染 1...count 的全部编号。
    func prewarm(maxDesktopCount: Int) {
        guard maxDesktopCount > 0 else {
            cache.removeAll()
            return
        }
        cache = cache.filter { $0.key.number <= maxDesktopCount }
        for number in 1...maxDesktopCount {
            _ = menuBarImage(for: number)
            _ = cornerImage(for: number)
        }
    }

    func invalidate() {
        cache.removeAll()
    }

    private func image(for number: Int, style: Style) -> NSImage {
        let key = Key(number: number, style: style)
        if let cached = cache[key] { return cached }
        let rendered = render(number: number, style: style)
        cache[key] = rendered
        return rendered
    }

    private func render(number: Int, style: Style) -> NSImage {
        let metrics: BadgeMetrics
        switch style {
        case .menuBar:
            metrics = BadgeMetrics(fontSize: 12, insetX: 5, minWidth: 0, minHeight: 17,
                                   cornerRadius: 4, borderWidth: 1.5,
                                   borderInset: NSSize(width: 0.75, height: 1.5), verticalOffset: -0.5)
        case .corner:
            metrics = BadgeMetrics(fontSize: 16, insetX: 9, minWidth: 34, minHeight: 34,
                                   cornerRadius: 9, borderWidth: 1.75,
                                   borderInset: NSSize(width: 0.875, height: 0.875), verticalOffset: -1)
        }
        let text = "\(number)" as NSString
        let font = NSFont.monospacedDigitSystemFont(ofSize: metrics.fontSize, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let textSize = text.size(withAttributes: attributes)
        let width = max(metrics.minWidth, ceil(textSize.width) + metrics.insetX * 2)
        let height = max(ceil(textSize.height) + 4, metrics.minHeight)
        let size = NSSize(width: width, height: height)

        let colors = colors(for: style)

        let image = NSImage(size: size)
        image.isTemplate = false
        // 同时准备 1x 和 2x 位图，避免每次桌面切换或窗口重绘时重新排版、光栅化。
        for scale in [CGFloat(1), 2] {
            if let representation = bitmapRepresentation(size: size, scale: scale, metrics: metrics,
                                                         text: text, textSize: textSize, font: font,
                                                         colors: colors) {
                image.addRepresentation(representation)
            }
        }
        return image
    }

    private func bitmapRepresentation(size: NSSize, scale: CGFloat, metrics: BadgeMetrics,
                                      text: NSString, textSize: NSSize, font: NSFont,
                                      colors: BadgeColors) -> NSBitmapImageRep? {
        let pixelsWide = max(1, Int(ceil(size.width * scale)))
        let pixelsHigh = max(1, Int(ceil(size.height * scale)))
        guard let representation = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: representation) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.shouldAntialias = true
        context.cgContext.scaleBy(x: scale, y: scale)
        drawBadge(in: NSRect(origin: .zero, size: size), metrics: metrics, text: text,
                  textSize: textSize, font: font, colors: colors)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        representation.size = size
        return representation
    }

    private func drawBadge(in rect: NSRect, metrics: BadgeMetrics, text: NSString,
                           textSize: NSSize, font: NSFont, colors: BadgeColors) {
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: metrics.borderInset.width, dy: metrics.borderInset.height),
                                xRadius: metrics.cornerRadius, yRadius: metrics.cornerRadius)
        colors.background.setFill()
        path.fill()
        colors.border.setStroke()
        path.lineWidth = metrics.borderWidth
        path.stroke()

        let textRect = NSRect(x: (rect.width - textSize.width) / 2,
                              y: (rect.height - textSize.height) / 2 + metrics.verticalOffset,
                              width: textSize.width,
                              height: textSize.height)
        if let textStroke = colors.textStroke, let outlineWidth = colors.textOutlineWidth {
            // 先画黑色外轮廓，再用白色覆盖字形内部；避免描边吃掉白字，让数字保持完全不透明。
            let outlineAttributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textStroke,
                .strokeColor: textStroke,
                .strokeWidth: outlineWidth,
            ]
            text.draw(in: textRect, withAttributes: outlineAttributes)
        }
        text.draw(in: textRect, withAttributes: [.font: font, .foregroundColor: colors.foreground])
    }

    private func colors(for style: Style) -> BadgeColors {
        let dark = isDarkAppearance
        switch style {
        case .menuBar:
            return BadgeColors(
                background: dark ? .white : .black,
                foreground: dark ? .black : .white,
                border: dark ? NSColor.black.withAlphaComponent(0.35) : NSColor.white.withAlphaComponent(0.45),
                textStroke: nil,
                textOutlineWidth: nil
            )
        case .corner:
            // 桌面角标使用 70% 透明度（30% 不透明度）的黑色背景，数字保持完全不透明。
            return BadgeColors(
                background: NSColor.black.withAlphaComponent(0.3),
                foreground: .white,
                border: NSColor.white.withAlphaComponent(0.18),
                textStroke: .black,
                textOutlineWidth: 8
            )
        }
    }

    private var isDarkAppearance: Bool {
        // 测试进程可能尚未创建 NSApp；shared 会自动初始化，生产环境即当前应用外观。
        NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

extension DesktopIndicatorController {
    /// 菜单标题：普通桌面左侧是编号，全屏 App 不显示编号而显示应用名；图标跟在文字后。
    func menuTitle(number: Int?, icon: NSImage?, name: String? = nil) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
        ]
        if let number {
            result.append(NSAttributedString(string: "\(number)", attributes: textAttributes))
        } else {
            // 无编号时缩进到与桌面图标相同的位置。
            result.append(NSAttributedString(string: "  ", attributes: textAttributes))
        }
        if let icon {
            result.append(NSAttributedString(string: "  ", attributes: textAttributes))
            let attachment = NSTextAttachment()
            attachment.image = icon
            attachment.bounds = NSRect(x: 0, y: -2, width: icon.size.width, height: icon.size.height)
            result.append(NSAttributedString(attachment: attachment))
        }
        if let name, !name.isEmpty {
            result.append(NSAttributedString(string: "  " + name, attributes: [
                .font: NSFont.systemFont(ofSize: 13),
            ]))
        }
        return result
    }

    func addPlaceholder(to menu: NSMenu, text: String) {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    /// 把一个桌面上的运行应用图标合成到菜单项图片中，超过 6 个显示 "+N"。
    /// 调用方传入的应是和切换器同一套筛选后的应用；图标统一走切换器的回退逻辑，避免空白图标。
    func compositeIcon(for apps: [NSRunningApplication]) -> NSImage? {
        guard !apps.isEmpty else { return nil }
        let shown = Array(apps.prefix(6))
        let overflow = apps.count - shown.count
        let iconSize: CGFloat = 16
        let gap: CGFloat = 2
        let fontSize: CGFloat = 10
        let overflowText = overflow > 0 ? "+\(overflow)" as NSString : nil
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let overflowWidth = overflowText.map { ceil($0.size(withAttributes: textAttributes).width) } ?? 0
        let width = CGFloat(shown.count) * iconSize + CGFloat(max(0, shown.count - 1)) * gap
            + (overflowText != nil ? gap + overflowWidth : 0)
        let image = NSImage(size: NSSize(width: ceil(width), height: iconSize), flipped: false) { _ in
            var x: CGFloat = 0
            for app in shown {
                SwitcherWindowEnumerator.appIcon(for: app).draw(in: NSRect(x: x, y: 0, width: iconSize, height: iconSize))
                x += iconSize + gap
            }
            if let overflowText {
                overflowText.draw(at: NSPoint(x: x, y: (iconSize - fontSize) / 2 - 0.5), withAttributes: textAttributes)
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
