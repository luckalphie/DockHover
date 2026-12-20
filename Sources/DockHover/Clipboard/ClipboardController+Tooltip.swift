import AppKit

/// 完整内容悬浮提示窗：显示在列表左侧并紧贴列表，不遮挡列表。
@MainActor
extension ClipboardController {
    /// 文本在列表中会被截断时，悬停一段时间后显示完整内容。
    func scheduleTooltip(_ text: String) {
        tooltipTask?.cancel()
        tooltipTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled, let self else { return }
            self.showTooltip(text)
        }
    }

    func cancelTooltip() {
        tooltipTask?.cancel()
        tooltipTask = nil
        tooltipPanel?.orderOut(nil)
    }

    private func showTooltip(_ text: String) {
        guard panel?.isVisible == true else { return }
        let maxWidth: CGFloat = 360
        let gap: CGFloat = 6
        let mouse = NSEvent.mouseLocation
        let listFrame: CGRect
        if let flyout = flyoutPanel, flyout.isVisible {
            listFrame = flyout.frame
        } else {
            listFrame = panel?.frame ?? .zero
        }
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(listFrame) })
            ?? NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        var leftSpace = maxWidth
        if let screen, !listFrame.isEmpty {
            leftSpace = max(0, listFrame.minX - gap - (screen.visibleFrame.minX + 8))
        }
        let widthLimit = leftSpace >= 180 ? min(maxWidth, leftSpace) : maxWidth
        let font = NSFont.systemFont(ofSize: 12)
        // 保留换行与 Tab：按原文本排版，Tab 按固定宽度对齐。
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.defaultTabInterval = 24
        paragraph.tabStops = []
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let bounds = attributed.boundingRect(with: CGSize(width: widthLimit - 16, height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin, .usesFontLeading])
        let size = CGSize(width: min(widthLimit, ceil(bounds.width) + 16),
                          height: min(360, ceil(bounds.height) + 16))
        let tooltip = ensureTooltipPanel()
        guard let effect = tooltip.contentView as? NSVisualEffectView,
              let label = effect.subviews.first as? NSTextField else { return }
        label.attributedStringValue = attributed
        label.frame = NSRect(x: 8, y: 8, width: size.width - 16, height: size.height - 16)
        var origin = CGPoint.zero
        if let screen, !listFrame.isEmpty {
            let visible = screen.visibleFrame
            if size.width <= leftSpace {
                origin.x = listFrame.minX - gap - size.width
            } else {
                let rightSpace = (visible.maxX - 8) - (listFrame.maxX + gap)
                if rightSpace >= min(size.width, 180) {
                    origin.x = listFrame.maxX + gap
                } else {
                    origin.x = listFrame.minX - gap - size.width
                }
            }
            origin.x = max(visible.minX + 8, min(origin.x, visible.maxX - size.width - 8))
            // 垂直方向与悬停的行对齐（鼠标所在行高约 22）。
            origin.y = mouse.y + 11 - size.height
            origin.y = max(visible.minY + 8, min(origin.y, visible.maxY - size.height - 8))
        } else {
            origin = CGPoint(x: mouse.x + 12, y: mouse.y - size.height - 18)
        }
        tooltip.setFrame(CGRect(origin: origin, size: size), display: true)
        tooltip.orderFrontRegardless()
    }

    private func ensureTooltipPanel() -> NSPanel {
        if let tooltipPanel { return tooltipPanel }
        let tooltip = Self.makeOverlayPanel(level: .popUpMenu, ignoresMouseEvents: true)
        let effect = NSVisualEffectView(frame: .zero)
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 8
        effect.layer?.masksToBounds = true
        let label = NSTextField(frame: .zero)
        label.isEditable = false
        label.isSelectable = false
        label.drawsBackground = false
        label.isBezeled = false
        label.isBordered = false
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        label.usesSingleLineMode = false
        label.cell?.wraps = true
        label.cell?.isScrollable = false
        effect.addSubview(label)
        tooltip.contentView = effect
        tooltipPanel = tooltip
        return tooltip
    }
}
