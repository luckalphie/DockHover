import AppKit
import ApplicationServices
import os

/// 记录空标题 / undefined 标题窗口的出现情况（同窗口只记一次），便于后续决定如何处理。
private enum WindowTitleLog {
    static let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "WindowAdmission")
    private static let entries = OSAllocatedUnfairLock(initialState: Set<String>())

    static func record(pid: pid_t, number: CGWindowID?, frame: CGRect, reason: String) {
        let key = "\(pid)-\(number ?? 0)-\(reason)"
        let first = entries.withLock { logged in
            if logged.count >= 512 { logged.removeAll(keepingCapacity: true) }
            return logged.insert(key).inserted
        }
        guard first else { return }
        logger.notice("window title fallback pid=\(pid, privacy: .public) number=\(number ?? 0, privacy: .public) reason=\(reason, privacy: .public) size=\(Int(frame.width), privacy: .public)x\(Int(frame.height), privacy: .public)")
    }
}

// AX 引用可跨线程使用；所有窗口查询和动作由 WindowCatalog actor 串行执行。
struct AccessibleWindow: Identifiable, @unchecked Sendable {
    var id: UUID
    let element: AXUIElement?
    let title: String
    let frame: CGRect
    var windowNumber: CGWindowID?
    let isMinimized: Bool
    let canClose: Bool
    let canMinimize: Bool
    var isOnCurrentDesktop = true
    var locationLabel: String? = nil
    var locationDisplayID: String? = nil
    var locationSpaceID: UInt64? = nil
    /// 所属进程；AX 侧由调用方按应用填写，SkyLight 补窗从描述带入，切换器据此关联应用。
    var ownerPID: pid_t? = nil
}

enum WindowAdmission {
    /// 通过准入的窗口属性。预览与切换器都只使用 `admit(_:)` 的结果，筛选规则完全一致。
    struct AdmittedWindow {
        let title: String
        let frame: CGRect
        let windowNumber: CGWindowID?
        let isMinimized: Bool
        let canClose: Bool
        let canMinimize: Bool
    }

    /// 与 WindowSwitcher 一致，排除模态框和未正确标记的默认操作对话框。
    static func isStandardWindow(subrole: String, isModal: Bool, hasDefaultButton: Bool,
                                 hasFullScreenButton: Bool, frame: CGRect) -> Bool {
        subrole == (kAXStandardWindowSubrole as String) && !isModal &&
            !(hasDefaultButton && !hasFullScreenButton) &&
            !frame.isEmpty && frame.width > 80 && frame.height > 50
    }

    enum Decision {
        case accepted(AdmittedWindow)
        case rejected
        case unknown
    }

    static func windowTitle(_ title: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.lowercased() == "undefined" ? nil : trimmed
    }

    /// 预览与切换器共用的窗口准入：标准窗口 + 有效标题，并一次性读出后续需要的属性。
    static func admit(_ element: AXUIElement) -> AdmittedWindow? {
        guard case .accepted(let accepted) = inspect(element) else { return nil }
        return accepted
    }

    static func inspect(_ element: AXUIElement) -> Decision {
        guard AccessibilityService.string(element, kAXRoleAttribute as CFString) == (kAXWindowRole as String) else { return .unknown }
        let subrole = AccessibilityService.string(element, kAXSubroleAttribute as CFString)
        let modal = AccessibilityService.value(element, kAXModalAttribute as CFString) as? Bool ?? false
        guard !modal else { return .rejected }
        guard !subrole.isEmpty else { return .unknown }
        guard subrole == kAXStandardWindowSubrole else { return .rejected }
        guard let frame = AccessibilityService.frame(element) else { return .unknown }
        let hasDefaultButton = AccessibilityService.value(element, kAXDefaultButtonAttribute as CFString) != nil
        let hasFullScreenButton = hasDefaultButton && AccessibilityService.value(element, kAXFullScreenButtonAttribute as CFString) != nil
        guard isStandardWindow(subrole: subrole, isModal: modal, hasDefaultButton: hasDefaultButton,
                               hasFullScreenButton: hasFullScreenButton, frame: frame) else { return .rejected }
        let number = AccessibilityService.windowNumber(element)
        let rawTitle = AccessibilityService.string(element, kAXTitleAttribute as CFString)
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "undefined" {
            var pid: pid_t = 0
            AXUIElementGetPid(element, &pid)
            WindowTitleLog.record(pid: pid, number: number,
                                  frame: frame, reason: trimmed.isEmpty ? "empty" : "undefined")
        }
        guard let title = windowTitle(rawTitle) else { return .rejected }
        var settable = DarwinBoolean(false)
        let canMinimize = AXUIElementIsAttributeSettable(element, kAXMinimizedAttribute as CFString, &settable) == .success && settable.boolValue
        let minimized = AccessibilityService.value(element, kAXMinimizedAttribute as CFString) as? Bool ?? false
        return .accepted(AdmittedWindow(
            title: title, frame: frame, windowNumber: number,
            isMinimized: minimized,
            canClose: AccessibilityService.value(element, kAXCloseButtonAttribute as CFString) != nil,
            canMinimize: canMinimize
        ))
    }
}

extension AccessibleWindow {
    /// 只替换 AX 元素的副本（其余字段保持不变）。
    func withElement(_ element: AXUIElement?) -> AccessibleWindow {
        var copy = AccessibleWindow(id: id, element: element, title: title, frame: frame, windowNumber: windowNumber,
                                    isMinimized: isMinimized, canClose: canClose, canMinimize: canMinimize)
        copy.isOnCurrentDesktop = isOnCurrentDesktop
        copy.locationLabel = locationLabel
        copy.locationDisplayID = locationDisplayID
        copy.locationSpaceID = locationSpaceID
        copy.ownerPID = ownerPID
        return copy
    }
}
