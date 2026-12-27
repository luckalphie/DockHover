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

    /// 窗口是否仍然存在，用于关闭动作后的结果确认。
    /// 有窗口号时只查 WindowServer：只要窗口不再可见（关闭、orderOut 隐藏、透明），就视为已关闭，
    /// 不再等 AX 窗口列表确认，避免关闭后继续显示 loading 或卡在 AX 调用上。
    /// 无窗口号时退回 AX 元素判断。
    func isWindowPresent(_ window: AccessibleWindow, application: NSRunningApplication) -> Bool {
        guard !application.isTerminated else { return false }
        if let number = window.windowNumber {
            var raw = UnsafeRawPointer(bitPattern: UInt(number))
            let array = CFArrayCreate(nil, &raw, 1, nil)
            let descriptions = CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]]
            let pid = application.processIdentifier
            guard let description = descriptions?.first(where: { (info: [CFString: Any]) -> Bool in
                guard let owner = info[kCGWindowOwnerPID] as? NSNumber else { return false }
                return owner.int32Value == pid
            }) else { return false }
            let onscreen = (description[kCGWindowIsOnscreen] as? NSNumber)?.boolValue == true
            let alpha = (description[kCGWindowAlpha] as? NSNumber)?.doubleValue ?? 1
            return onscreen && alpha > 0.01
        }
        guard let element = window.element else { return false }
        let app = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.3)
        return AccessibilityService.elements(app, kAXWindowsAttribute as CFString).contains { CFEqual($0, element) }
    }

    /// 关闭窗口。窗口正在消失（element 已失效）时视为已关闭，不抛错，
    /// 由调用方通过 `isWindowPresent` 确认最终状态并移除卡片。
    func close(_ window: AccessibleWindow, application: NSRunningApplication) throws {
        guard AXIsProcessTrusted() else { throw WindowActionError.failed }
        guard !application.isTerminated else { return }
        guard let element = window.element,
              let button = AccessibilityService.value(element, kAXCloseButtonAttribute as CFString),
              CFGetTypeID(button) == AXUIElementGetTypeID() else {
            // 没有可用的关闭按钮（element 已失效 / 补窗无 element）：
            // 若窗口已不在 WindowServer 中，视为已关闭。
            if !isWindowPresent(window, application: application) { return }
            throw WindowActionError.unsupported
        }
        let result = AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
        // 窗口已经看不见（真关闭或 orderOut 隐藏）时直接返回，不再激活应用，省掉一次无谓的等待。
        let stillVisible = isWindowPresent(window, application: application)
        // 按压返回失败但窗口可能已经关闭（例如应用立即释放了 element），不在此处判定，
        // 交由调用方确认。只有明确失败且窗口仍在时才抛错。
        if result != .success, stillVisible {
            throw WindowActionError.failed
        }
        // 窗口仍可见说明可能弹出了未保存提示，激活原应用让提示进入前台；不强制结束进程。
        if stillVisible {
            _ = application.activate(from: .current, options: [])
        }
    }

    func toggleMinimized(_ window: AccessibleWindow, application: NSRunningApplication, intent: UUID) async throws {
        if window.isMinimized { try await focus(window, application: application, intent: intent); return }
        try validate(window, application: application)
        guard let element = window.element else { throw WindowActionError.unsupported }
        guard window.canMinimize else { throw WindowActionError.unsupported }
        guard AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success else { throw WindowActionError.failed }
    }
}
