import AppKit
import SwiftUI

/// 预览与切换器共用的浮层面板：不抢焦点、不成为主窗口，可跟随所有桌面显示。
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 不激活 DockHover 也能接收首次点击的宿主视图。
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
