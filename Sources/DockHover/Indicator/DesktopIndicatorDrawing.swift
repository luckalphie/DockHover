import AppKit

extension DesktopIndicatorController {
    /// 带圆角矩形边框的桌面编号徽章。暗色主题白底黑字，浅色主题黑底白字，保证高对比。
    func badgeImage(for number: Int) -> NSImage {
        let text = "\(number)" as NSString
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let textSize = text.size(withAttributes: attributes)
        let insetX: CGFloat = 5
        let minHeight: CGFloat = 17
        let width = ceil(textSize.width) + insetX * 2
        let height = max(ceil(textSize.height) + 4, minHeight)
        let size = NSSize(width: width, height: height)

        let dark = isDarkAppearance
        let background: NSColor = dark ? .white : .black
        let foreground: NSColor = dark ? .black : .white
        let border: NSColor = dark
            ? NSColor.black.withAlphaComponent(0.35)
            : NSColor.white.withAlphaComponent(0.45)

        let image = NSImage(size: size, flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 1.5),
                                    xRadius: 4, yRadius: 4)
            background.setFill()
            path.fill()
            border.setStroke()
            path.lineWidth = 1.5
            path.stroke()

            let textRect = NSRect(x: insetX,
                                  y: (rect.height - textSize.height) / 2 - 0.5,
                                  width: textSize.width,
                                  height: textSize.height)
            let drawAttributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: foreground,
            ]
            text.draw(in: textRect, withAttributes: drawAttributes)
            return true
        }
        image.isTemplate = false
        return image
    }

    private var isDarkAppearance: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// 菜单标题：左侧桌面编号，右侧该桌面的运行 app 图标（文本附件保证图标跟在文字后）。
    func menuTitle(number: Int, icon: NSImage?) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
        ]
        result.append(NSAttributedString(string: "\(number)", attributes: textAttributes))
        if let icon {
            result.append(NSAttributedString(string: "  ", attributes: textAttributes))
            let attachment = NSTextAttachment()
            attachment.image = icon
            attachment.bounds = NSRect(x: 0, y: -2, width: icon.size.width, height: icon.size.height)
            result.append(NSAttributedString(attachment: attachment))
        }
        return result
    }

    func addPlaceholder(to menu: NSMenu, text: String) {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    /// 把一个桌面上的运行应用图标合成到菜单项图片中，超过 6 个显示 "+N"。
    func compositeIcon(for pids: [pid_t]) -> NSImage? {
        let apps = pids.compactMap { NSRunningApplication(processIdentifier: $0) }
            .filter { !$0.isTerminated && $0.activationPolicy != .prohibited && $0.icon != nil }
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
                app.icon?.draw(in: NSRect(x: x, y: 0, width: iconSize, height: iconSize))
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
