import AppKit
import ApplicationServices
import CoreGraphics

/// 窗口发现原语：悬停预览与切换器共用的三个无状态步骤。
///
/// 这里只回答「哪些窗口存在、它们在哪」，不含会话编排、MRU、范围过滤或截图。
/// 两个消费端各自的生命周期与权限差异留在 controller 层。
enum WindowDiscovery {
    /// AX 读取到的单个窗口；`admitted == nil` 表示该元素未通过统一准入。
    /// 保留未准入元素，让调用方维护自己的已验证缓存（预览侧需要清除失效记录）。
    struct DiscoveredAXWindow: @unchecked Sendable {
        let element: AXUIElement
        let admitted: WindowAdmission.AdmittedWindow?
        let rejectedNumber: CGWindowID?
    }

    enum AXDiscoveryResult: @unchecked Sendable {
        /// AX 读取成功，数组可能为空。
        case read([DiscoveredAXWindow])
        /// 无辅助功能权限，或 AX 读取失败。
        case unavailable
    }

    /// 步骤一：读取单个应用的 AX 窗口，并用 `WindowAdmission.admit` 统一准入。
    /// `.noValue` 视为读取成功（该应用没有窗口），与预览侧原有行为一致。
    static func enumerateAX(pid: pid_t, timeout: Float = 0.15) -> AXDiscoveryResult {
        guard AXIsProcessTrusted() else { return .unavailable }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        guard error == .success || error == .noValue else { return .unavailable }
        let elements = (value as? [AXUIElement]) ?? []
        let displays = displayBounds()
        var reads: [DiscoveredAXWindow] = []
        for element in elements.prefix(100) {
            guard !Task.isCancelled else { return .unavailable }
            AXUIElementSetMessagingTimeout(element, timeout)
            switch WindowAdmission.inspect(element) {
            case .unknown:
                reads.append(DiscoveredAXWindow(element: element, admitted: nil, rejectedNumber: nil))
            case .rejected:
                reads.append(DiscoveredAXWindow(element: element, admitted: nil, rejectedNumber: AccessibilityService.windowNumber(element)))
            case .accepted(let window):
                let valid = window.isMinimized || isPlausibleFrame(window.frame, displays: displays)
                reads.append(DiscoveredAXWindow(element: element, admitted: valid ? window : nil, rejectedNumber: valid ? nil : window.windowNumber))
            }
        }
        return .read(reads)
    }

    static func displayBounds() -> [CGRect] {
        var displays = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success else { return [] }
        return displays.prefix(Int(count)).map(CGDisplayBounds)
    }

    static func isPlausibleFrame(_ frame: CGRect, displays: [CGRect]) -> Bool {
        guard frame.origin.x.isFinite, frame.origin.y.isFinite, frame.width.isFinite, frame.height.isFinite else { return false }
        return displays.isEmpty || displays.contains { $0.insetBy(dx: -$0.width, dy: -$0.height).intersects(frame) }
    }

    static func resolveNumbers(_ windows: [AccessibleWindow], from descriptors: [WindowDescriptor],
                               previous: [AccessibleWindow] = []) -> [AccessibleWindow] {
        guard windows.contains(where: { $0.windowNumber == nil }) else { return windows }
        let ax = windows.enumerated().map { index, window in
            WindowDescriptor(id: index, title: window.title, frame: window.frame, windowNumber: window.windowNumber)
        }
        let matches = WindowMatching.match(accessibility: ax, capture: descriptors)
        return windows.enumerated().map { index, window in
            guard window.windowNumber == nil, let match = matches[index], let number = CGWindowID(exactly: match) else { return window }
            var resolved = window
            resolved.windowNumber = number
            if let old = previous.first(where: { $0.windowNumber == number }) { resolved.id = old.id }
            return resolved
        }
    }

    /// 步骤二：从 SkyLight/CG 窗口描述补齐没有 AX element 的窗口（其他桌面/显示器）。
    /// 准入与构造只有这一份：`isSignificant`、尺寸门槛、有效标题、位置、去重、id 稳定。
    /// `allowedPIDs` 非 nil 时按 ownerPID 过滤，供切换器排除用户指定的应用。
    static func supplement(
        from descriptors: [WindowDescriptor],
        excluding numbers: Set<CGWindowID>,
        allowedPIDs: Set<pid_t>? = nil,
        previous: [AccessibleWindow] = []
    ) -> [AccessibleWindow] {
        let displays = displayBounds()
        var seen = numbers
        return descriptors.compactMap { descriptor in
            let fallbackNumber: CGWindowID? = descriptor.id > 0 ? CGWindowID(exactly: descriptor.id) : nil
            guard descriptor.isSignificant, isPlausibleFrame(descriptor.frame, displays: displays),
                  let number = descriptor.windowNumber ?? fallbackNumber,
                  number != 0, !seen.contains(number),
                  WindowDescriptor.minimalFrame(descriptor.frame) != nil else { return nil }
            if let allowedPIDs {
                guard let pid = descriptor.ownerPID, allowedPIDs.contains(pid) else { return nil }
            }
            let title = descriptor.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, title.lowercased() != "undefined" else { return nil }
            // 只补回其他桌面或屏幕上确实呈现的窗口，排除只有系统残留记录的幽灵窗口。
            guard descriptor.locationLabel != nil || descriptor.isOnScreen else { return nil }
            seen.insert(number)
            var window = AccessibleWindow(
                id: previous.first { $0.windowNumber == number }?.id ?? UUID(),
                element: nil, title: title, frame: descriptor.frame, windowNumber: number,
                isMinimized: false, canClose: false, canMinimize: false
            )
            window.isOnCurrentDesktop = descriptor.locationLabel == nil
            window.locationLabel = descriptor.locationLabel
            window.locationDisplayID = descriptor.locationDisplayID
            window.locationSpaceID = descriptor.locationSpaceID
            window.ownerPID = descriptor.ownerPID
            return window
        }
    }

    /// 步骤三：用位置描述给 AX 窗口打上桌面/显示器标签。
    /// 找不到位置时沿用上一次的桌面状态，避免跨桌面切换瞬间产生闪烁。
    static func applyLocations(
        _ windows: [AccessibleWindow],
        descriptors: [WindowDescriptor],
        previousDesktopStates: [UUID: Bool] = [:]
    ) -> [AccessibleWindow] {
        let byID = Dictionary(descriptors.map { ($0.id, $0) }, uniquingKeysWith: { current, _ in current })
        return windows.map { window in
            var updated = window
            if let number = window.windowNumber, let location = byID[Int(number)] {
                updated.locationLabel = location.locationLabel
                updated.locationDisplayID = location.locationDisplayID
                updated.locationSpaceID = location.locationSpaceID
                updated.isOnCurrentDesktop = location.locationLabel == nil
            } else {
                updated.isOnCurrentDesktop = previousDesktopStates[window.id] ?? true
            }
            return updated
        }
    }
}
