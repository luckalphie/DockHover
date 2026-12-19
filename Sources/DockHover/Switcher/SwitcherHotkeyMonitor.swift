import AppKit
import ApplicationServices
import CoreGraphics

/// 当前焦点窗口处于全屏（含远程桌面伪全屏）时把 Command+Tab 交还给系统，
/// 让按键透传给远端系统，而不是被切换器吞掉。原生全屏以 AXFullScreen 为准；
/// 远程桌面客户端的伪全屏常明确报告 false 或不提供该属性，因此仍用几何兜底。
enum ScreenSharingGuard {
    /// 纯判断逻辑，便于单测。
    /// - fullScreenFlag: AXFullScreen 的值；nil 表示应用未提供该属性。
    /// - frame: 焦点窗口的 AX frame。
    /// - displayBounds: 焦点窗口所在显示器的 bounds。
    static func isFullscreen(fullScreenFlag: NSNumber?, frame: CGRect?, displayBounds: CGRect?) -> Bool {
        if let flag = fullScreenFlag, flag.boolValue { return true }
        // 远程桌面客户端的伪全屏常明确报 false 或不提供该属性，必须继续用几何兜底，
        // 否则 Cmd+Tab 会被切换器吞掉而无法透传给远端系统。
        guard let frame = frame, let displayBounds = displayBounds else { return false }
        let tolerance: CGFloat = 8
        return abs(frame.minX - displayBounds.minX) <= tolerance &&
            abs(frame.minY - displayBounds.minY) <= tolerance &&
            abs(frame.width - displayBounds.width) <= tolerance &&
            abs(frame.height - displayBounds.height) <= tolerance
    }

    static func isFullscreen() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.1)
        guard let value = AccessibilityService.value(axApp, kAXFocusedWindowAttribute as CFString),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
        let window = value as! AXUIElement
        AXUIElementSetMessagingTimeout(window, 0.1)
        let flag = AccessibilityService.value(window, "AXFullScreen" as CFString) as? NSNumber
        let frame = AccessibilityService.frame(window)
        let bounds = frame.flatMap { displayBounds(containing: $0) }
        return isFullscreen(fullScreenFlag: flag, frame: frame, displayBounds: bounds)
    }

    /// 按窗口中心点找所在显示器，而不是鼠标位置：双屏下焦点窗口与鼠标可能不在同一屏。
    private static func displayBounds(containing frame: CGRect) -> CGRect? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        var count: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success else { return nil }
        for display in displays.prefix(Int(count)) {
            let bounds = CGDisplayBounds(display)
            if bounds.contains(center) { return bounds }
        }
        return CGDisplayBounds(CGMainDisplayID())
    }
}

@MainActor
final class SwitcherHotkeyMonitor {
    var onEvent: ((CGEventType, CGEvent) -> Bool)?
    var onTapDisabled: (() -> Void)?
    /// 鼠标点击发生在系统更新焦点之前：只让旧确认失效，顺序仍由焦点系统裁决。
    var onClick: (() -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    var isInstalled: Bool { tap != nil }

    @discardableResult
    func install() -> Bool {
        guard tap == nil else { return true }
        let mask = [CGEventType.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown]
            .reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<SwitcherHotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
                return MainActor.assumeIsolated { monitor.handle(type: type, event: event) }
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func uninstall() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            onTapDisabled?()
            return Unmanaged.passUnretained(event)
        }
        if type == .leftMouseDown || type == .rightMouseDown {
            onClick?()
            return Unmanaged.passUnretained(event)
        }
        let swallow = onEvent?(type, event) ?? false
        return swallow ? nil : Unmanaged.passUnretained(event)
    }
}
