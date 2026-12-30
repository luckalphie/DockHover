import AppKit
import ApplicationServices
import os

enum WindowActionError: LocalizedError {
    case disappeared, unsupported, failed
    var errorDescription: String? {
        switch self {
        case .disappeared: return DockHoverLanguage.text("Window disappeared. Hover again to refresh.")
        case .unsupported: return DockHoverLanguage.text("This app does not support this window action.")
        case .failed: return DockHoverLanguage.text("Window action failed. Check Accessibility permission or try again.")
        }
    }
}

/// 窗口动作（关闭、最小化、是否存在）与桌面指示器入口。
/// 窗口激活（focus / 前置）在 `WindowCatalog+Focus.swift`；这里不涉及预览面板、悬停或切换器 UI。
extension WindowCatalog {
    /// 校验窗口仍属于目标应用；无 AX 元素时只要求还有窗口号。
    func validate(_ window: AccessibleWindow, application: NSRunningApplication) throws {
        guard AXIsProcessTrusted() else { throw WindowActionError.failed }
        guard !application.isTerminated else { throw WindowActionError.disappeared }
        guard let element = window.element else {
            guard window.windowNumber != nil else { throw WindowActionError.disappeared }
            return
        }
        let app = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard AccessibilityService.elements(app, kAXWindowsAttribute as CFString).contains(where: { CFEqual($0, element) }) else { throw WindowActionError.disappeared }
    }

    /// 桌面指示器：激活目标桌面或全屏 Space 上的一个窗口，复用统一的 `focus` 激活流程。
    func revealSpace(spaceID: UInt64, displayID: String, window: DisplaySpaces.SpaceWindow, intent: UUID) async -> Bool {
        guard navigation.isCurrent(intent), AXIsProcessTrusted(),
              let application = NSRunningApplication(processIdentifier: window.pid),
              !application.isTerminated else { return false }
        let target = spaceWindowTarget(spaceID: spaceID, displayID: displayID, window: window)
        do {
            try await focus(target, application: application, intent: intent)
            actionLogger.notice("reveal-space pid=\(window.pid, privacy: .public) wid=\(window.windowID, privacy: .public) space=\(spaceID, privacy: .public)")
            return true
        } catch {
            actionLogger.notice("reveal-space failed pid=\(window.pid, privacy: .public) wid=\(window.windowID, privacy: .public) error=\(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// 把 Space 窗口描述转成 `focus` 需要的 `AccessibleWindow`（跨桌面窗口没有 AX element）。
    private func spaceWindowTarget(spaceID: UInt64, displayID: String, window: DisplaySpaces.SpaceWindow) -> AccessibleWindow {
        let cached = verifiedWindows[window.pid]?[window.windowID]
        var target = AccessibleWindow(
            id: cached?.id ?? UUID(),
            element: cached?.element,
            title: cached?.title ?? "",
            frame: cached?.frame ?? .zero,
            windowNumber: window.windowID,
            isMinimized: cached?.isMinimized ?? false,
            canClose: cached?.canClose ?? false,
            canMinimize: cached?.canMinimize ?? false
        )
        target.isOnCurrentDesktop = false
        target.locationSpaceID = spaceID
        target.locationDisplayID = displayID
        target.ownerPID = window.pid
        return target
    }

    enum Presence: Equatable {
        case gone, visible, hidden, unknown

        func confirmsClose(previous: Presence, invalidElement: Bool, listed: Bool?) -> Bool {
            self == .gone || (self == .hidden && previous == .visible && (invalidElement || listed == false))
        }

        static func resolve(_ descriptions: [[CFString: Any]]?, number: CGWindowID, pid: pid_t) -> Presence {
            guard let descriptions else { return .unknown }
            guard let record = descriptions.first(where: { ($0[kCGWindowNumber] as? NSNumber)?.uint32Value == number }) else {
                return descriptions.isEmpty ? .gone : .unknown
            }
            guard let owner = record[kCGWindowOwnerPID] as? NSNumber else { return .unknown }
            guard owner.int32Value == pid else { return .gone }
            let visible = (record[kCGWindowIsOnscreen] as? NSNumber)?.boolValue == true
            let alpha = (record[kCGWindowAlpha] as? NSNumber)?.doubleValue ?? 1
            return visible && alpha > 0.01 ? .visible : .hidden
        }
    }

    func presence(of window: AccessibleWindow, application: NSRunningApplication) -> Presence {
        guard !application.isTerminated else { return .gone }
        if let number = window.windowNumber {
            return Presence.resolve(WindowServerDescriptions.query([number]), number: number, pid: application.processIdentifier)
        }
        guard let element = window.element else { return .unknown }
        var role: CFTypeRef?
        switch AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) {
        case .invalidUIElement: return .gone
        case .success: return .visible
        default: return .unknown
        }
    }

    func confirmClose(_ window: AccessibleWindow, application: NSRunningApplication, previous: Presence, checkAX: Bool) -> Bool {
        let state = presence(of: window, application: application)
        if state == .gone { return true }
        guard checkAX, state == .hidden, previous == .visible, !application.isHidden,
              let element = window.element else { return false }
        var role: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        var listed: Bool?
        if result == .success {
            let app = AXUIElementCreateApplication(application.processIdentifier)
            AXUIElementSetMessagingTimeout(app, 0.08)
            if let windows = AccessibilityService.value(app, kAXWindowsAttribute as CFString) as? [AXUIElement] {
                listed = windows.contains { CFEqual($0, element) }
            }
        }
        return state.confirmsClose(previous: previous, invalidElement: result == .invalidUIElement, listed: listed)
    }

    func close(_ window: AccessibleWindow, application: NSRunningApplication) throws -> Presence {
        guard AXIsProcessTrusted() else { throw WindowActionError.failed }
        let previous = presence(of: window, application: application)
        guard previous != .gone else { return .gone }
        guard let element = window.element,
              let button = AccessibilityService.value(element, kAXCloseButtonAttribute as CFString),
              CFGetTypeID(button) == AXUIElementGetTypeID() else {
            if presence(of: window, application: application) == .gone { return .gone }
            throw WindowActionError.unsupported
        }
        let result = AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
        let state = presence(of: window, application: application)
        if state == .gone { return .gone }
        guard result == .success || result == .invalidUIElement else { throw WindowActionError.failed }
        if result == .success, state == .visible {
            _ = application.activate(from: .current, options: [])
        }
        return previous
    }

    func toggleMinimized(_ window: AccessibleWindow, application: NSRunningApplication, intent: UUID) async throws {
        if window.isMinimized { try await focus(window, application: application, intent: intent); return }
        try validate(window, application: application)
        guard let element = window.element else { throw WindowActionError.unsupported }
        guard window.canMinimize else { throw WindowActionError.unsupported }
        guard AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success else { throw WindowActionError.failed }
    }
}
