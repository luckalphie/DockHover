import AppKit
import SwiftUI

/// 主面板：创建、定位、显示/隐藏、高度自适应与键盘事件。
@MainActor
extension ClipboardController {
    /// 通用无边框浮层窗口配置。
    static func makeOverlayPanel(level: NSWindow.Level, ignoresMouseEvents: Bool = false) -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        // 关闭 NSPanel 默认的「工具窗口」出现动画，弹出时直接显示、不缩放跳动。
        panel.animationBehavior = .none
        panel.level = level
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.ignoresMouseEvents = ignoresMouseEvents
        return panel
    }

    func resizePanelIfNeeded() {
        guard let panel, panel.isVisible else { return }
        let height = currentPanelHeight
        guard abs(panel.frame.height - height) > 0.5 else { return }
        var frame = panel.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        panel.setFrame(frame, display: true)
    }

    @objc func togglePanel() {
        if panel?.isVisible == true {
            hidePanel()
        } else if Date().timeIntervalSince(lastHiddenAt) > 0.25 {
            showPanel()
        }
    }

    func showPanel() {
        let screen = panelScreen()
        updateMaximumPanelHeight(for: screen)
        prepareForPresentation()
        let panel = ensurePanel()
        positionPanel(panel, on: screen)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
    }

    func hidePanel() {
        lastHiddenAt = Date()
        cancelEditingNote()
        removeKeyMonitor()
        cancelTooltip()
        cancelImagePreview()
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> ClipboardPanel {
        if let panel { return panel }
        let panel = ClipboardPanel(contentRect: CGRect(x: 0, y: 0,
                                                       width: ClipboardLayout.panelWidth,
                                                       height: currentPanelHeight),
                                   styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        panel.title = DockHoverLanguage.text("Clipboard History")
        panel.identifier = NSUserInterfaceItemIdentifier("DockHoverClipboard")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        // 关闭 NSPanel 默认的「工具窗口」出现动画，弹出时直接显示、不缩放跳动。
        panel.animationBehavior = .none
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.delegate = self
        let host = NSHostingView(rootView: ClipboardPanelView(controller: self))
        host.frame = NSRect(x: 0, y: 0, width: ClipboardLayout.panelWidth, height: currentPanelHeight)
        panel.contentView = host
        self.panel = panel
        return panel
    }

    private func panelScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func positionPanel(_ panel: NSPanel, on screen: NSScreen?) {
        let size = NSSize(width: ClipboardLayout.panelWidth, height: currentPanelHeight)
        var origin = CGPoint.zero
        if let button = statusItem?.button, let window = button.window {
            let frame = window.frame
            origin = CGPoint(x: frame.minX, y: frame.minY - size.height - 6)
        } else if let screen {
            origin = CGPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2)
        }
        if let screen {
            let margin = ClipboardLayout.screenMargin
            origin.x = max(screen.visibleFrame.minX + margin, min(origin.x, screen.visibleFrame.maxX - size.width - margin))
            origin.y = max(screen.visibleFrame.minY + margin, min(origin.y, screen.visibleFrame.maxY - size.height - margin))
        }
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
    }

    func windowDidResignKey(_ notification: Notification) {
        hidePanel()
    }

    // MARK: - Keyboard

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard let self else { return event }
            let handled = MainActor.assumeIsolated { self.handleKey(keyCode, modifiers: flags) }
            return handled ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }

    private func handleKey(_ keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard panel?.isVisible == true else { return false }
        // 备注编辑中：只接管回车保存与 Esc 取消，其余按键（方向、删除、输入法）交给文本框。
        // 输入法组合期间（如拼音候选）回车 / Esc 属于输入法，不能当成保存或取消。
        if editingNoteID != nil {
            if let editor = panel?.firstResponder as? NSTextView, editor.hasMarkedText() {
                return false
            }
            switch keyCode {
            case 53: // Esc
                cancelEditingNote()
                return true
            case 36, 76: // Return / Enter
                commitNoteDraft()
                return true
            default:
                return false
            }
        }
        cancelImagePreview()
        let command = modifiers.contains(.command)
        if command && keyCode == 3 { // ⌘F 收藏/取消收藏
            toggleFavoriteForSelection()
            return true
        }
        if keyCode == 51 { // Delete / ⌘⌫
            if command || query.isEmpty {
                deleteSelected()
                return true
            }
            return false
        }
        if keyCode == 117 { // Forward Delete
            deleteSelected()
            return true
        }
        switch keyCode {
        case 125: // ↓
            moveSelection(1)
            return true
        case 126: // ↑
            moveSelection(-1)
            return true
        case 36, 76: // Return / Enter
            copySelected()
            return true
        case 53: // Esc
            hidePanel()
            return true
        default:
            return false
        }
    }
}
