import AppKit
import ApplicationServices
import os

actor WindowCatalog {
    private(set) var verifiedWindows: [pid_t: [CGWindowID: AccessibleWindow]] = [:]
    nonisolated let navigation = NavigationIntent()
    let actionLogger = Logger(subsystem: "com.luckalphie.dockhover", category: "WindowAction")
    /// App 层注入：让本应用成为前台（跨桌面激活时先失活再重新激活目标应用）。
    /// Core 不直接引用 `NSApp`；未注入时返回 false，激活流程跳过等待。
    let ownApplicationActivator: @MainActor @Sendable () -> Bool
    /// 激活流程的轮询/重试参数；由 App 层按需注入，测试可传更短的参数。
    let focusTuning: FocusTuning
    /// 远程元素扫描未命中的短时缓存：避免同一窗口在每次刷新或聚焦时重复扫描。
    private var remoteElementMisses: [pid_t: [CGWindowID: Date]] = [:]
    private let remoteElementMissTTL: TimeInterval = 3
    private struct WindowSnapshotCacheEntry {
        let capturedAt: TimeInterval
        let result: (windows: [AccessibleWindow], rejected: Set<CGWindowID>)
    }
    private var windowSnapshotCache: [pid_t: WindowSnapshotCacheEntry] = [:]
    private let windowSnapshotCacheTTL: TimeInterval = 0.2

    init(ownApplicationActivator: (@MainActor @Sendable () -> Bool)? = nil,
         focusTuning: FocusTuning = FocusTuning()) {
        self.ownApplicationActivator = ownApplicationActivator ?? { false }
        self.focusTuning = focusTuning
    }

    nonisolated func groupedWindows(_ windows: [AccessibleWindow], for application: NSRunningApplication,
                        locations: [WindowDescriptor]) async -> [AccessibleWindow] {
        guard windows.count > 1, windows.contains(where: { $0.element != nil }), !Task.isCancelled else { return windows }
        let app = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.15)
        let focusedValue = AccessibilityService.value(app, kAXFocusedWindowAttribute as CFString)
            ?? AccessibilityService.value(app, kAXMainWindowAttribute as CFString)
        let focused = focusedValue.flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
        let locationByID = Dictionary(locations.map { (CGWindowID($0.id), $0) }, uniquingKeysWith: { first, _ in first })
        var groups = [AXUIElement]()
        let members = windows.map { window -> WindowTabGrouping.Member in
            let observation = Task.isCancelled ? nil : window.element.flatMap { WindowTabGrouping.observe($0) }
            var groupIndex: Int?
            if let observation {
                if let index = groups.firstIndex(where: { CFEqual($0, observation.element) }) {
                    groupIndex = index
                } else {
                    groupIndex = groups.count
                    groups.append(observation.element)
                }
            }
            let location = window.windowNumber.flatMap { locationByID[$0] }
            let isFocused = window.element.flatMap { element in focused.map { CFEqual(element, $0) } } ?? false
            return WindowTabGrouping.Member(number: window.windowNumber, title: window.title, group: groupIndex,
                                            tabTitles: observation?.titles ?? [], selectedTitle: observation?.selectedTitle,
                                            spaceID: location?.locationSpaceID, isOnScreen: location?.isOnScreen ?? false,
                                            isFocused: isFocused, isMinimized: window.isMinimized)
        }
        let representatives = WindowTabGrouping.representatives(members)
        return windows.enumerated().compactMap { representatives.contains($0.offset) ? $0.element : nil }
    }

    func focusedWindow(for application: NSRunningApplication) -> (CGWindowID, CGRect)? {
        guard !application.isTerminated, AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.15)
        let value = AccessibilityService.value(app, kAXFocusedWindowAttribute as CFString)
            ?? AccessibilityService.value(app, kAXMainWindowAttribute as CFString)
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        guard let admitted = WindowAdmission.admit(element), let number = admitted.windowNumber,
              !admitted.isMinimized else { return nil }
        _ = recordWindow(element, admitted: admitted, pid: application.processIdentifier, previous: [])
        return (number, admitted.frame)
    }

    func windows(for application: NSRunningApplication, previous: [AccessibleWindow]) -> (windows: [AccessibleWindow], rejected: Set<CGWindowID>) {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = windowSnapshotCache[application.processIdentifier],
           now - cached.capturedAt < windowSnapshotCacheTTL {
            return cached.result
        }
        // AX 读取与准入走共用原语；这里只保留本端特有的 id 稳定与超时兜底。
        guard case .read(let discovered) = WindowDiscovery.enumerateAX(pid: application.processIdentifier) else {
            // AX 超时或无权限期间只保留 WindowServer 仍能确认属于该进程的窗口。
            let retained = previous.filter { window in
                guard window.element != nil, let number = window.windowNumber else { return false }
                var rawNumber = UnsafeRawPointer(bitPattern: UInt(number))
                let numbers = CFArrayCreate(nil, &rawNumber, 1, nil)
                let descriptions = CGWindowListCreateDescriptionFromArray(numbers) as? [[CFString: Any]]
                return descriptions?.contains { ($0[kCGWindowOwnerPID] as? NSNumber)?.int32Value == application.processIdentifier } == true
            }
            let result = (retained, Set<CGWindowID>())
            windowSnapshotCache[application.processIdentifier] = WindowSnapshotCacheEntry(capturedAt: now, result: result)
            return result
        }
        var rejected = Set<CGWindowID>()
        var windows = [AccessibleWindow]()
        for read in discovered {
            guard let admitted = read.admitted else {
                if let number = read.rejectedNumber {
                    rejected.insert(number)
                    verifiedWindows[application.processIdentifier]?[number] = nil
                }
                continue
            }
            windows.append(recordWindow(read.element, admitted: admitted, pid: application.processIdentifier, previous: previous))
        }
        let result = (Self.orderedByCreation(windows), rejected.subtracting(windows.compactMap(\.windowNumber)))
        windowSnapshotCache[application.processIdentifier] = WindowSnapshotCacheEntry(capturedAt: now, result: result)
        return result
    }

    /// 同应用窗口按窗口号稳定排序；窗口号缺失时沿用 AX 返回的当前顺序。
    static func orderedByCreation(_ windows: [AccessibleWindow]) -> [AccessibleWindow] {
        windows.enumerated().sorted { lhs, rhs in
            switch (lhs.element.windowNumber, rhs.element.windowNumber) {
            case let (left?, right?): return left < right
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    private func recordWindow(_ element: AXUIElement, admitted: WindowAdmission.AdmittedWindow,
                              pid: pid_t, previous: [AccessibleWindow]) -> AccessibleWindow {
        let number = Self.inheritedWindowNumber(admitted: admitted.windowNumber, element: element, previous: previous)
        let known = number.flatMap { verifiedWindows[pid]?[$0] }
        let id = previous.first { window in
            if let number, window.windowNumber == number { return true }
            return window.element.map { CFEqual($0, element) } ?? false
        }?.id ?? known?.id ?? UUID()
        let window = AccessibleWindow(id: id, element: element, title: admitted.title, frame: admitted.frame,
                                      windowNumber: number, isMinimized: admitted.isMinimized,
                                      canClose: admitted.canClose, canMinimize: admitted.canMinimize, ownerPID: pid)
        if let number { verifiedWindows[pid, default: [:]][number] = window }
        return window
    }

    nonisolated static func inheritedWindowNumber(admitted: CGWindowID?, element: AXUIElement,
                                                  previous: [AccessibleWindow]) -> CGWindowID? {
        if let admitted { return admitted }
        return previous.first { window in
            window.element.map { CFEqual($0, element) } ?? false
        }?.windowNumber
    }

    /// AX 可能只列出当前桌面。恢复其他桌面时重新读取原 AX 元素确认窗口仍有效。
    func windowsOnOtherDesktops(for pid: pid_t, locations: [WindowDescriptor], excluding numbers: Set<CGWindowID>) -> [AccessibleWindow] {
        guard let verified = verifiedWindows[pid] else { return [] }
        let locationNumbers = Set(locations.map { CGWindowID($0.id) })
        verifiedWindows[pid] = verified.filter { numbers.contains($0.key) || locationNumbers.contains($0.key) }
        return locations.compactMap { location in
            let number = CGWindowID(location.id)
            guard !numbers.contains(number), location.locationSpaceID != nil, location.locationLabel != nil,
                  location.isSignificant, let window = verified[number], let element = window.element,
                  // 跨 Space 的窗口 AX 可能读不到位置/尺寸，不能再用完整准入复验；
                  // 只确认这个 AX 引用仍指向同一个窗口号即可（引用跨 Space 依然有效）。
                  AccessibilityService.windowNumber(element) == number else { return nil }
            var restored = recordWindow(element, admitted: WindowAdmission.AdmittedWindow(
                title: window.title, frame: window.frame, windowNumber: number,
                isMinimized: window.isMinimized, canClose: window.canClose, canMinimize: window.canMinimize),
                pid: pid, previous: [window])
            restored.isOnCurrentDesktop = false
            restored.locationLabel = location.locationLabel
            restored.locationDisplayID = location.locationDisplayID
            restored.locationSpaceID = location.locationSpaceID
            return restored
        }
    }

    /// 为跨桌面补窗恢复真实 AX element：先查本地缓存（窗口曾在当前桌面出现过），
    /// 未命中再用远程 token 扫描 AX 元素 id（不依赖当前 Space），找到窗口号匹配的 AXWindow 元素。
    /// 都没有则原样返回，由 focus 的公开激活 + 桌面兜底处理。
    func restoreElement(for window: AccessibleWindow, pid: pid_t) async -> AccessibleWindow {
        await restoreElements(for: [window], pid: pid)[0]
    }

    /// 批量版 `restoreElement`：同一进程缺元素的窗口共用一次远程 token 扫描。
    func restoreElements(for windows: [AccessibleWindow], pid: pid_t) async -> [AccessibleWindow] {
        var result = windows
        var missing: [(index: Int, number: CGWindowID)] = []
        for (index, window) in windows.enumerated() where window.element == nil {
            guard let number = window.windowNumber else { continue }
            if let cached = verifiedWindows[pid]?[number], let element = cached.element,
               AccessibilityService.windowNumber(element) == number {
                // 跨 Space 的窗口读不到 kAXPosition/kAXSize，不能用 WindowAdmission 完整复验；
                // 窗口号匹配即视为有效，并把缓存里的窗口属性带过来。
                result[index] = window.withElement(element)
            } else {
                missing.append((index, number))
            }
        }
        guard !missing.isEmpty else { return result }
        let elements = await recoverRemoteElements(pid: pid, windowIDs: Set(missing.map(\.number)))
        for item in missing {
            guard let element = elements[item.number] else { continue }
            let restored = windows[item.index].withElement(element)
            verifiedWindows[pid, default: [:]][item.number] = restored
            result[item.index] = restored
        }
        return result
    }

    /// 通过远程 token 扫描恢复缺失的 AX 元素；最近未命中的窗口在短时间内不再重复扫描。
    func recoverRemoteElements(pid: pid_t, windowIDs: Set<CGWindowID>) async -> [CGWindowID: AXUIElement] {
        guard !windowIDs.isEmpty else { return [:] }
        let now = Date()
        let previousMisses = remoteElementMisses[pid] ?? [:]
        let activeMisses = previousMisses.filter { now.timeIntervalSince($0.value) < remoteElementMissTTL }
        let eligible = windowIDs.filter { activeMisses[$0] == nil }
        guard !eligible.isEmpty else {
            remoteElementMisses[pid] = activeMisses.isEmpty ? nil : activeMisses
            return [:]
        }
        let found = await AXRemoteElement.windowElements(pid: pid, windowIDs: eligible)
        // 取消的扫描只有部分结果，未扫描到的窗口不能记为未命中。
        guard !Task.isCancelled else { return [:] }
        var misses = activeMisses
        for id in eligible {
            if found[id] != nil {
                misses[id] = nil
            } else {
                misses[id] = now
            }
        }
        remoteElementMisses[pid] = misses.isEmpty ? nil : misses
        return found
    }

    func forgetApplication(_ pid: pid_t) {
        verifiedWindows[pid] = nil
        remoteElementMisses[pid] = nil
        windowSnapshotCache[pid] = nil
    }

    func invalidateWindowSnapshot(for pid: pid_t) {
        windowSnapshotCache[pid] = nil
    }

    func confirmsCaptureWindow(_ window: AccessibleWindow, number: CGWindowID) -> Bool {
        guard let element = window.element, AccessibilityService.windowNumber(element) == number else { return false }
        return AccessibilityService.value(element, kAXMinimizedAttribute as CFString) as? Bool != true
    }
}
