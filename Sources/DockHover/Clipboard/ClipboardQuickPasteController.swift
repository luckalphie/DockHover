import AppKit
import ApplicationServices
import Carbon
import Combine
import CoreGraphics
import SwiftUI

/// 快速粘贴面板布局常量。
enum ClipboardQuickLayout {
    static let panelWidth: CGFloat = 340
    static let rowHeight: CGFloat = 26
    /// 搜索栏 + 分隔线 + 底部快捷键提示条。
    static let chromeHeight: CGFloat = 62
    static let maxVisibleRows: Int = 8
    static let screenMargin: CGFloat = 8
    /// 面板与聚焦输入框之间的间隙。
    static let anchorGap: CGFloat = 6

    /// 计算快速面板的 frame：有聚焦输入框（anchor 为其 Cocoa 全局坐标 frame）时贴在它下方，
    /// 屏幕下方放不下就翻到上方；没有锚点时出现在鼠标右下。各方向一律夹回屏幕可见区域。
    static func panelFrame(anchor: CGRect?, mouse: CGPoint, visibleFrame: NSRect, size: NSSize) -> NSRect {
        var origin: CGPoint
        if let anchor {
            origin = CGPoint(x: anchor.minX, y: anchor.minY - size.height - anchorGap)
            if origin.y < visibleFrame.minY + screenMargin {
                origin = CGPoint(x: anchor.minX, y: anchor.maxY + anchorGap)
            }
        } else {
            origin = CGPoint(x: mouse.x + 16, y: mouse.y - size.height - 16)
        }
        origin.x = max(visibleFrame.minX + screenMargin,
                       min(origin.x, visibleFrame.maxX - size.width - screenMargin))
        origin.y = max(visibleFrame.minY + screenMargin,
                       min(origin.y, visibleFrame.maxY - size.height - screenMargin))
        return NSRect(origin: origin, size: size)
    }
}

/// Carbon 全局快捷键（⌥V）：无需辅助功能或输入监控权限；被注册的按键不透传，
/// 正好把「再按一次 ⌥V」当关闭开关用。与启动器的 GlobalShortcut 同套路，目标不同故独立成类。
@MainActor
final class ClipboardQuickHotkey {
    var onToggle: (() -> Void)?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let hotkey = Unmanaged<ClipboardQuickHotkey>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { hotkey.onToggle?() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    @discardableResult
    func register() -> Bool {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        let identifier = EventHotKeyID(signature: OSType(0x514B5053), id: 1) // "QKPS"
        return RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(optionKey), identifier, GetApplicationEventTarget(), 0, &hotKey) == noErr
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }

    isolated deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}

/// 快速粘贴：⌥V 呼出精简面板（收藏在前、历史在后，支持过滤输入），↑↓ 选择、回车把选中条目
/// 直接粘贴进前台应用的输入框。面板为非激活式，全程不调用 NSApp.activate，保持前台应用不变。
/// 粘贴动作 = 写剪贴板（复用主控制器的防自记状态）→ 收起面板 → 注入 ⌘V。
/// 与主面板共用 ClipboardController 的数据层，自身不持有任何历史数据；图片不参与快速粘贴。
@MainActor
final class ClipboardQuickPasteController: NSObject, ObservableObject, NSWindowDelegate {
    private let clipboard: ClipboardController
    private let preferences: AppPreferences
    private let hotkey = ClipboardQuickHotkey()
    private var panel: ClipboardPanel?
    private var keyMonitor: Any?
    private var preferenceSink: AnyCancellable?
    private var pasteTask: Task<Void, Never>?
    private var isEnabled = false

    @Published var query: String = "" {
        didSet {
            guard oldValue != query else { return }
            selectedIndex = 0
            updatePanelFrame()
        }
    }
    @Published var selectedIndex: Int = 0

    init(preferences: AppPreferences, clipboard: ClipboardController) {
        self.preferences = preferences
        self.clipboard = clipboard
        super.init()
    }

    // MARK: - Lifecycle

    func start() {
        hotkey.onToggle = { [weak self] in self?.toggle() }
        preferenceSink = Publishers.CombineLatest(
            preferences.$clipboardHistoryEnabled,
            preferences.$clipboardQuickPasteEnabled
        )
        .removeDuplicates { $0 == $1 }
        .sink { [weak self] history, quick in
            Task { @MainActor in self?.applyEnabled(history && quick) }
        }
    }

    func stop() {
        applyEnabled(false)
        hotkey.onToggle = nil
        preferenceSink?.cancel()
        preferenceSink = nil
    }

    private func applyEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            hotkey.register()
        } else {
            hide()
            hotkey.unregister()
        }
    }

    // MARK: - Entries

    /// 面板列表：收藏在前、历史在后（收藏条目通常也在历史里，按文本去重），支持过滤。
    var entries: [ClipboardItem] {
        var combined: [ClipboardItem] = []
        var seen = Set<String>()
        for item in clipboard.pinned + clipboard.items where seen.insert(item.text).inserted {
            combined.append(item)
        }
        return ClipboardHistoryLogic.filtered(combined, query: query)
    }

    /// 面板高度随可见条目数自适应；至少留一行高度显示空态。
    var currentHeight: CGFloat {
        let rows = max(min(entries.count, ClipboardQuickLayout.maxVisibleRows), 1)
        return ClipboardQuickLayout.chromeHeight + CGFloat(rows) * ClipboardQuickLayout.rowHeight
    }

    // MARK: - Panel

    func toggle() {
        if panel?.isVisible == true { hide() } else { show() }
    }

    func show() {
        guard isEnabled, clipboard.isEnabled else { return }
        query = ""
        selectedIndex = 0
        let panel = ensurePanel()
        // 每次打开重建内容视图：面板窗口是复用的，不重建的话上一次的滚动位置和
        // 搜索框焦点状态会残留（打开时列表不在顶部）。
        let host = NSHostingView(rootView: ClipboardQuickPanelView(controller: self))
        host.frame = NSRect(x: 0, y: 0, width: ClipboardQuickLayout.panelWidth, height: currentHeight)
        panel.contentView = host
        positionPanel(panel)
        // 不调用 NSApp.activate：非激活面板成为 key window 即可接收输入，
        // 前台应用保持不变，回车后的 ⌘V 才能贴进用户正在输入的窗口。
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
    }

    func hide() {
        removeKeyMonitor()
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> ClipboardPanel {
        if let panel { return panel }
        let panel = ClipboardPanel(contentRect: CGRect(x: 0, y: 0,
                                                       width: ClipboardQuickLayout.panelWidth,
                                                       height: currentHeight),
                                    styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier("DockHoverClipboardQuick")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = .statusBar
        // 不带 .transient：transient 窗口只在应用激活时显示，而快速面板全程不抢激活。
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self
        self.panel = panel
        return panel
    }

    /// 面板出现位置：优先贴近前台应用当前聚焦的输入框（正要粘贴的地方），拿不到退回鼠标位置。
    private func positionPanel(_ panel: NSPanel) {
        let size = NSSize(width: ClipboardQuickLayout.panelWidth, height: currentHeight)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = ClipboardQuickLayout.panelFrame(anchor: focusedElementFrame(),
                                                    mouse: mouse, visibleFrame: visibleFrame, size: size)
        panel.setFrame(frame, display: true)
    }

    /// 通过辅助功能 API 取前台应用聚焦元素（输入框/文本区）的 frame，换算为 Cocoa 全局坐标。
    /// 无权限、无聚焦元素或元素不暴露位置时返回 nil，由鼠标定位兜底。
    private func focusedElementFrame() -> CGRect? {
        let systemWide = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused else { return nil }
        var positionRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element as! AXUIElement, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSizeAttribute as CFString, &sizeRef) == .success else { return nil }
        var point = CGPoint.zero
        var cgSize = CGSize.zero
        guard AXValueGetValue(positionRef as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &cgSize) else { return nil }
        // AX 坐标以主屏左上角为原点、向下为正；换成 Cocoa 全局坐标（左下原点、向上为正）。
        let globalTop = NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(x: point.x, y: globalTop - point.y - cgSize.height, width: cgSize.width, height: cgSize.height)
    }

    private func updatePanelFrame() {
        guard let panel, panel.isVisible else { return }
        var frame = panel.frame
        frame.origin.y += frame.height - currentHeight
        frame.size.height = currentHeight
        panel.setFrame(frame, display: true)
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    // MARK: - Keyboard

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let handled = MainActor.assumeIsolated { self.handleKey(event.keyCode) }
            return handled ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }

    private func handleKey(_ keyCode: UInt16) -> Bool {
        guard panel?.isVisible == true else { return false }
        // 输入法组合期间（如拼音候选）回车 / Esc 属于输入法，不能当成粘贴或关闭。
        if let editor = panel?.firstResponder as? NSTextView, editor.hasMarkedText() {
            return false
        }
        switch keyCode {
        case 125: // ↓
            moveSelection(1)
            return true
        case 126: // ↑
            moveSelection(-1)
            return true
        case 36, 76: // Return / Enter
            pasteSelected()
            return true
        case 53: // Esc
            hide()
            return true
        default:
            return false
        }
    }

    func moveSelection(_ delta: Int) {
        let count = entries.count
        guard count > 0 else { selectedIndex = 0; return }
        selectedIndex = max(0, min(count - 1, selectedIndex + delta))
    }

    func pasteSelected() {
        let visible = entries
        guard visible.indices.contains(selectedIndex) else { return }
        paste(visible[selectedIndex])
    }

    /// 回车动作：写剪贴板 → 收起面板 → 等前台应用恢复聚焦窗口后注入 ⌘V。
    /// 面板收起后系统把键焦点还给目标应用的耗时不固定，固定延时注入时快时慢会落空；
    /// 用 AX 轮询（只读）确认对方已有聚焦窗口再注入，最多等 600ms 兜底。
    func paste(_ item: ClipboardItem) {
        clipboard.writeToPasteboard(item)
        hide()
        pasteTask?.cancel()
        pasteTask = Task { [weak self] in
            await self?.waitForTargetFocus()
            guard !Task.isCancelled else { return }
            self?.injectCommandV()
        }
    }

    /// 轮询前台应用是否已恢复聚焦窗口（面板收起 → 键焦点归还）。
    private func waitForTargetFocus() async {
        let deadline = Date().addingTimeInterval(0.6)
        while Date() < deadline {
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            if Self.targetAppHasFocusedWindow() { return }
        }
    }

    /// 前台应用（非 DockHover 自身）当前是否持有聚焦窗口。
    private static func targetAppHasFocusedWindow() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var window: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window)
        return result == .success && window != nil
    }

    private func injectCommandV() {
        // DockHover 自己在前台时不注入，避免把内容贴进自己的设置窗口。
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return }
        down.flags = [.maskCommand]
        up.flags = [.maskCommand]
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        // 显式释放 Command：keyUp 带着 .maskCommand 时修饰键可能卡在 HID 流里，
        // 之后用户的普通打字会被系统当成 Cmd+字母快捷键。
        if let release = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: false) {
            release.flags = []
            release.post(tap: .cghidEventTap)
        }
    }
}
