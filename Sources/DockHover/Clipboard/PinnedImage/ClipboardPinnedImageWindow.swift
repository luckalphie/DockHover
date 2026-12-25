import AppKit
import SwiftUI

/// 钉在桌面上的图片预览面板：不激活 DockHover、不成为 key 窗口，可接收点击、拖动与四边四角自由缩放。
/// 无边框且不可成为 key 的窗口无法靠系统 `isMovableByWindowBackground` / 系统边缘拖拽工作
/// （SwiftUI 宿主会吞掉背景拖动），因此直接接管鼠标事件：
/// - 拖过阈值后按指针位移移动窗口，松手不触发点击；
/// - 指针落在任意边缘或角部缩放区时按指针位移缩放窗口（宽高独立变化，图片在内部按比例自适应不变形），松手不触发点击；
/// - 右上角控件组区域的按下事件交回 SwiftUI，保持「更多」与关闭按钮点击正常。
final class PinnedImagePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    typealias ResizeEdges = ClipboardPreviewLayout.ResizeEdges

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .mouseMoved:
            super.sendEvent(event)
            // 光标直接由指针当前位置决定（不依赖进出跟踪区域的边界事件）：
            // 缩放过程中窗口尺寸变化或事件被吞掉都不会让光标卡在箭头状态。
            updateCursor(atWindowPoint: event.locationInWindow)
        case .leftMouseDown:
            resetInteraction()
            // 右上角控件组（图钉 / 更多 / 关闭）的点击交回 SwiftUI：不进入拖动或缩放，避免影响按钮点击。
            if isOverControls(event.locationInWindow) {
                super.sendEvent(event)
                return
            }
            dragStartMouse = NSEvent.mouseLocation
            dragStartFrame = frame
            let edges = Self.resizeEdges(atContentPoint: event.locationInWindow, contentSize: contentSize())
            if !edges.isEmpty {
                interaction = .resizing
                activeResizeEdges = edges
            } else {
                interaction = .pressing
            }
            updateCursor(atWindowPoint: event.locationInWindow)
            return
        case .leftMouseDragged:
            guard let startMouse = dragStartMouse, let startFrame = dragStartFrame else {
                super.sendEvent(event)
                return
            }
            let current = NSEvent.mouseLocation
            let dx = current.x - startMouse.x
            let dy = current.y - startMouse.y
            if interaction == .pressing, hypot(dx, dy) >= Self.dragThreshold {
                interaction = .dragging
            }
            switch interaction {
            case .dragging:
                setFrameOrigin(CGPoint(x: startFrame.origin.x + dx, y: startFrame.origin.y + dy))
                NSCursor.arrow.set()
                return
            case .resizing:
                resizeFrame(startFrame: startFrame, dx: dx, dy: dy, edges: activeResizeEdges)
                Self.cursor(for: activeResizeEdges).set()
                return
            case .pressing, .idle:
                super.sendEvent(event)
                return
            }
        case .leftMouseUp:
            let consumed = interaction == .dragging || interaction == .resizing
            resetInteraction()
            // 松手后立即按指针最终位置恢复光标（缩放/拖动事件被我们接管，AppKit 不会再代为刷新光标）。
            updateCursor(atWindowPoint: event.locationInWindow)
            if consumed { return }
            super.sendEvent(event)
            return
        default:
            super.sendEvent(event)
        }
    }

    // MARK: - Geometry

    /// 开始拖动所需的位移阈值（小于该值视为点击）。
    static let dragThreshold: CGFloat = 3

    /// 窗口内容坐标下的边缘缩放命中（四边各 10pt，角部自动命中相邻两边）。
    static func resizeEdges(atContentPoint point: NSPoint, contentSize: CGSize) -> ResizeEdges {
        ClipboardPreviewLayout.resizeEdges(atContentPoint: point, contentSize: contentSize)
    }

    /// 对应边缘的系统原生缩放光标：左右 ↔ 上下 ↕ 对角 ↘ / ↙；不在边缘上为普通箭头。
    /// 使用 macOS 15 公开的 `NSCursor.frameResize(position:directions:)`，不再依赖私有选择器。
    static func cursor(for edges: ResizeEdges) -> NSCursor {
        let horizontal = edges.intersection([.left, .right])
        let vertical = edges.intersection([.top, .bottom])
        guard !horizontal.isEmpty || !vertical.isEmpty else { return .arrow }

        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch (horizontal.isEmpty, vertical.isEmpty) {
            case (false, true):
                position = edges.contains(.left) ? .left : .right
            case (true, false):
                position = edges.contains(.top) ? .top : .bottom
            default:
                if edges.contains(.left) {
                    position = edges.contains(.top) ? .topLeft : .bottomLeft
                } else {
                    position = edges.contains(.top) ? .topRight : .bottomRight
                }
            }
            return NSCursor.frameResize(position: position, directions: .all)
        }

        // macOS 14 无公开窗口缩放光标，退回公开十字光标（不自绘、不用私有/废弃 API）。
        return .crosshair
    }

    /// 指定窗口内容坐标下的光标（右上角按钮组区域始终是普通箭头）。
    static func cursor(forContentPoint point: NSPoint, contentSize: CGSize) -> NSCursor {
        if controlsRect(contentSize: contentSize).contains(point) { return .arrow }
        return cursor(for: resizeEdges(atContentPoint: point, contentSize: contentSize))
    }

    /// 边缘缩放后的窗口 frame（纯几何计算见 `ClipboardPreviewLayout.resizedFrame`）。
    static func resizedFrame(startFrame: CGRect, dx: CGFloat, dy: CGFloat, edges: ResizeEdges,
                             visibleFrame: CGRect) -> CGRect {
        ClipboardPreviewLayout.resizedFrame(startFrame: startFrame, dx: dx, dy: dy, edges: edges, visibleFrame: visibleFrame)
    }

    private func contentSize() -> CGSize {
        contentRect(forFrameRect: frame).size
    }

    private func isOverControls(_ point: NSPoint) -> Bool {
        Self.controlsRect(contentSize: contentSize()).contains(point)
    }

    private func updateCursor(atWindowPoint point: NSPoint) {
        Self.cursor(forContentPoint: point, contentSize: contentSize()).set()
    }

    /// 右上角关闭按钮区域（按钮组最右是关闭，左侧依次是「更多」与图钉标记）。
    static func closeButtonRect(contentSize: CGSize) -> NSRect {
        ClipboardPreviewLayout.controlButtonRect(indexFromTrailing: 0, contentSize: contentSize)
    }

    /// 「更多」按钮区域（按钮组从右往左第 2 个）。
    static func moreButtonRect(contentSize: CGSize) -> NSRect {
        ClipboardPreviewLayout.controlButtonRect(indexFromTrailing: 1, contentSize: contentSize)
    }

    /// 右上角整组控件区域（图钉标记 / 更多 / 关闭），这一区域的点击交回 SwiftUI 处理。
    static func controlsRect(contentSize: CGSize) -> NSRect {
        ClipboardPreviewLayout.controlGroupRect(count: 3, contentSize: contentSize)
    }

    /// 指针位于窗口内容坐标中的关闭按钮区域。
    static func isOverCloseButton(_ point: NSPoint, contentSize: CGSize) -> Bool {
        closeButtonRect(contentSize: contentSize).contains(point)
    }

    private func resizeFrame(startFrame: CGRect, dx: CGFloat, dy: CGFloat, edges: ResizeEdges) {
        let visible = screen?.visibleFrame
            ?? NSScreen.screens.first(where: { $0.frame.intersects(startFrame) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? CGRect(origin: .zero, size: CGSize(width: 1280, height: 800))
        let target = Self.resizedFrame(startFrame: startFrame, dx: dx, dy: dy, edges: edges, visibleFrame: visible)
        setFrame(target, display: true)
    }

    // MARK: - State

    private enum Interaction {
        case idle, pressing, dragging, resizing
    }

    private var interaction: Interaction = .idle
    private var activeResizeEdges: ResizeEdges = []
    private var dragStartMouse: CGPoint?
    private var dragStartFrame: CGRect?

    private func resetInteraction() {
        interaction = .idle
        activeResizeEdges = []
        dragStartMouse = nil
        dragStartFrame = nil
    }
}

/// 固定窗口的宿主视图：通过 AppKit 原生 `addCursorRect` 托管八向缩放光标。
/// 相比手动在 `mouseMoved` 里 `NSCursor.set()`，Cursor Rects 由系统统一维护：
/// 窗口尺寸变化、鼠标停住不动而窗口移动、应用失焦再激活等场景下光标都不会丢失或被重置。
final class PinnedImageHostView<Content: View>: FirstMouseHostingView<Content> {
    override func resetCursorRects() {
        super.resetCursorRects()
        let size = bounds.size
        guard size.width > 0, size.height > 0, let window else { return }
        let contentSize = window.contentRect(forFrameRect: window.frame).size
        let zones = ClipboardPreviewLayout.cursorRectZones(contentSize: contentSize,
                                                           controlsExclusion: PinnedImagePanel.controlsRect(contentSize: contentSize))
        for (rect, edges) in zones where rect.width >= 1 && rect.height >= 1 {
            // rect 是窗口内容坐标（左下原点）；convert 自动处理 flipped 宿主视图的 Y 翻转。
            addCursorRect(convert(rect, from: nil), cursor: PinnedImagePanel.cursor(for: edges))
        }
    }
}

/// 单张固定图片窗口：内容为 `ClipboardPinnedImageView`，整块非边缘区域可拖动窗口，
/// 四边与四角可自由缩放（图片在内部按比例显示、不变形），右上角「更多」弹出操作菜单、关闭按钮移除窗口。
/// 每个固定窗口拥有独立的 ID 与面板，同一张图片的多个固定窗口互不影响。
@MainActor
final class PinnedImageWindow: NSObject, NSWindowDelegate {
    let id: UUID
    let panel: PinnedImagePanel
    /// 固定窗口自己的图片副本：条目快照 + 原始 PNG 文件（临时目录），与图片列表完全解耦。
    /// 列表删除/清空条目（会删除其 PNG）后，固定窗口的「更多」导出仍可用。
    let snapshot: PinnedImageSnapshot
    var onClose: ((UUID) -> Void)?

    init(id: UUID = UUID(), snapshot: PinnedImageSnapshot, image: NSImage, frame: CGRect,
         onClose: @escaping (UUID) -> Void,
         onMenuAction: @escaping (ClipboardImageMenuItem) -> Void) {
        self.id = id
        self.snapshot = snapshot
        self.onClose = onClose
        let panel = PinnedImagePanel(contentRect: frame,
                                     styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        // 固定在桌面：位于普通窗口之上，但低于剪贴板面板与切换器（statusBar）。
        panel.level = .floating
        // 跨桌面常驻；不使用 transient，避免随主面板隐藏而被系统收起。
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // 拖动与缩放由 PinnedImagePanel.sendEvent 接管；这里保留系统背景拖动作为兜底。
        panel.isMovableByWindowBackground = true
        panel.isMovable = true
        // 接收鼠标移动事件：各方向缩放光标按指针实时位置刷新（非 key 面板默认不接收 mouseMoved）。
        panel.acceptsMouseMovedEvents = true
        panel.title = DockHoverLanguage.text("Pinned Image")
        panel.identifier = NSUserInterfaceItemIdentifier("DockHoverPinnedImage")
        var closeHandler: ((UUID) -> Void)?
        // FirstMouseHostingView：固定窗口不可成为 key，仍能接收首次点击（更多 / 关闭按钮无需先激活窗口），
        // 并记录宿主视图供「更多」菜单相对按钮弹出。
        let host = PinnedImageHostView(rootView: ClipboardPinnedImageView(image: image, onClose: {
            closeHandler?(id)
        }, onMenuAction: onMenuAction))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        self.panel = panel
        super.init()
        closeHandler = { [weak self] windowID in self?.onClose?(windowID) }
        panel.delegate = self
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func close() {
        panel.orderOut(nil)
    }

    /// 窗口销毁时清理自己的 PNG 副本。
    func discardSnapshot() {
        snapshot.discard()
    }

    func windowWillClose(_ notification: Notification) {
        onClose?(id)
    }
}
