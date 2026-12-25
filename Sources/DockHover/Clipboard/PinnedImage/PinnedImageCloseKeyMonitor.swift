import AppKit
import CoreGraphics

/// 固定图片窗口的「鼠标悬停按 ⌘W 关闭」快捷键监听。
/// 固定窗本身不可成为 key window（不抢焦点），因此 ⌘W 默认会发给其他正在激活的 App。
/// 这里通过 CGEvent tap 在系统分发前拦截：仅当鼠标指针位于某个可见固定窗内且按下纯 ⌘W 时，
/// 调用 `onShouldCloseAt` 关闭该固定窗并吞掉事件（不影响其他 App 的 ⌘W）；其余按键一律原样透传。
@MainActor
final class PinnedImageCloseKeyMonitor {
    enum KeyKind {
        case keyDown, keyUp, flagsChanged
    }

    static let wKeyCode: UInt16 = 13

    /// 给定屏幕坐标（AppKit 左下原点），若命中固定窗则关闭并返回 true（表示应吞掉事件）。
    var onShouldCloseAt: ((CGPoint) -> Bool)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// 无辅助功能权限导致 CGEvent tap 创建失败时的兜底：仅在 DockHover 自身激活时生效的本地监听。
    private var localMonitor: Any?
    /// 本次 ⌘W 已被我们接管：持续吞掉长按重复事件直到松开 W，避免一次长按把重叠的多个固定窗全部关掉。
    private(set) var isConsumingChord = false

    var isInstalled: Bool { tap != nil || localMonitor != nil }

    deinit {
        // tap 与 source 由 install/uninstall 在主线程成对管理；这里只做兜底关闭。
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
    }

    /// 安装监听。优先使用会话级 CGEvent tap（DockHover 未激活、鼠标悬停固定窗时也能拦截）；
    /// 没有辅助功能权限时退回本地监听（DockHover 自身成为前台时生效）。
    @discardableResult
    func install() -> Bool {
        if tap != nil { return true }
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged]
            .reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        if let createdTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<PinnedImageCloseKeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
                return MainActor.assumeIsolated { monitor.handle(type: type, event: event) }
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) {
            tap = createdTap
            let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, createdTap, 0)
            source = runLoopSource
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            CGEvent.tapEnable(tap: createdTap, enable: true)
            return true
        }
        installLocalMonitorFallback()
        return false
    }

    func uninstall() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
        isConsumingChord = false
    }

    /// 纯快捷键判定：只认单独 ⌘W（排除 ⌘⇧W、⌃⌘W、⌥⌘W）。
    static func isPlainCommandW(keyCode: UInt16, flags: CGEventFlags) -> Bool {
        guard keyCode == wKeyCode, flags.contains(.maskCommand) else { return false }
        return flags.intersection([.maskControl, .maskAlternate, .maskShift]).isEmpty
    }

    /// 纯状态机逻辑，便于脱离真实键盘事件与事件 tap 进行单元测试。
    /// 返回值表示是否吞掉该事件（true 时不再向下游应用分发）。
    @discardableResult
    func handle(keyKind: KeyKind, keyCode: UInt16, flags: CGEventFlags,
                isAutorepeat: Bool, mouseLocation: CGPoint) -> Bool {
        switch keyKind {
        case .flagsChanged:
            if !flags.contains(.maskCommand) { isConsumingChord = false }
            return false
        case .keyUp:
            guard keyCode == Self.wKeyCode, isConsumingChord else { return false }
            isConsumingChord = false
            return true
        case .keyDown:
            if isConsumingChord {
                // 长按自动重复期间只吞掉事件，不连续关闭多个固定窗口。
                if keyCode == Self.wKeyCode { return true }
                isConsumingChord = false
            }
            guard isAutorepeat == false, Self.isPlainCommandW(keyCode: keyCode, flags: flags) else { return false }
            let closed = onShouldCloseAt?(mouseLocation) ?? false
            guard closed else { return false }
            isConsumingChord = true
            return true
        }
    }

    private func installLocalMonitorFallback() {
        guard localMonitor == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            let kind: KeyKind = switch event.type {
            case .keyDown: .keyDown
            case .keyUp: .keyUp
            default: .flagsChanged
            }
            let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
            let consume = MainActor.assumeIsolated {
                self.handle(keyKind: kind, keyCode: event.keyCode, flags: flags,
                            isAutorepeat: event.isARepeat, mouseLocation: NSEvent.mouseLocation)
            }
            return consume ? nil : event
        }
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let kind: KeyKind = switch type {
        case .keyDown: .keyDown
        case .keyUp: .keyUp
        default: .flagsChanged
        }
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let consume = handle(keyKind: kind, keyCode: keyCode, flags: event.flags,
                             isAutorepeat: isAutorepeat, mouseLocation: NSEvent.mouseLocation)
        return consume ? nil : Unmanaged.passUnretained(event)
    }
}
