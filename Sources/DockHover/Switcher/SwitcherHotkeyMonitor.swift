import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics

/// 与 WindowSwitcher v1.1.0 一致：当前焦点窗口处于全屏（含远程桌面全屏）时
/// 把 Command+Tab 交还给系统，避免吞掉系统的全屏切换。
enum ScreenSharingGuard {
    static func isFullscreen() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.05)
        guard let value = AccessibilityService.value(axApp, kAXFocusedWindowAttribute as CFString),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
        let window = value as! AXUIElement
        AXUIElementSetMessagingTimeout(window, 0.05)
        if let flag = AccessibilityService.value(window, "AXFullScreen" as CFString) as? NSNumber,
           flag.boolValue {
            return true
        }
        guard let display = currentDisplayBounds(), let frame = AccessibilityService.frame(window) else { return false }
        let tolerance: CGFloat = 8
        return abs(frame.minX - display.minX) <= tolerance &&
            abs(frame.minY - display.minY) <= tolerance &&
            abs(frame.width - display.width) <= tolerance &&
            abs(frame.height - display.height) <= tolerance
    }

    static var isSecureInputEnabled: Bool {
        IsSecureEventInputEnabled()
    }

    static func currentDisplayBounds() -> CGRect? {
        let mouse = CGEvent(source: nil)?.location ?? .zero
        var count: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success else { return nil }
        for display in displays.prefix(Int(count)) {
            let bounds = CGDisplayBounds(display)
            if bounds.contains(mouse) { return bounds }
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
