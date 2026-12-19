import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import os

/// 记录空标题 / undefined 标题窗口的出现情况（同窗口只记一次），便于后续决定如何处理。
private enum WindowTitleLog {
    static let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "WindowAdmission")
    private static let lock = NSLock()
    private static var logged = Set<String>()

    static func record(pid: pid_t, number: CGWindowID?, frame: CGRect, reason: String) {
        let key = "\(pid)-\(number ?? 0)-\(reason)"
        lock.lock()
        let first = logged.insert(key).inserted
        lock.unlock()
        guard first else { return }
        logger.notice("window title fallback pid=\(pid, privacy: .public) number=\(number ?? 0, privacy: .public) reason=\(reason, privacy: .public) size=\(Int(frame.width), privacy: .public)x\(Int(frame.height), privacy: .public)")
    }
}

@_silgen_name("_AXUIElementGetWindow")
private func axWindowNumber(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

private typealias SetFrontProcessWindowFunction = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> CGError
private typealias PostEventRecordFunction = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> CGError
private let setFrontProcessWindowFunction: SetFrontProcessWindowFunction? = {
    guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
          let symbol = dlsym(skyLight, "_SLPSSetFrontProcessWithOptions") else { return nil }
    return unsafeBitCast(symbol, to: SetFrontProcessWindowFunction.self)
}()
private let postEventRecordFunction: PostEventRecordFunction? = {
    guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
          let symbol = dlsym(skyLight, "SLPSPostEventRecordTo") else { return nil }
    return unsafeBitCast(symbol, to: PostEventRecordFunction.self)
}()

private func setFrontProcessWindow(_ processSerialNumber: UnsafeMutablePointer<ProcessSerialNumber>, _ windowID: CGWindowID, _ mode: UInt32) -> CGError? {
    setFrontProcessWindowFunction?(processSerialNumber, windowID, mode)
}

/// 通过窗口内容外的合成 mouse down/up 让目标成为 key window，不点击窗口内部。
private func makeKeyWindow(_ processSerialNumber: inout ProcessSerialNumber, windowID: CGWindowID) {
    guard let postEventRecord = postEventRecordFunction else { return }
    var windowID = windowID
    var point = CGPoint(x: 300_000, y: 300_000)
    // 缓冲区比记录声明的 0xF8 更大，兼容系统读取尾部字段。
    var bytes = [UInt8](repeating: 0, count: 0x100)
    bytes[0x04] = 0xF8
    bytes[0x3A] = 0x10
    bytes[0xC4] = 0x01
    memcpy(&bytes[0x10], &point, MemoryLayout<CGPoint>.size)
    memcpy(&bytes[0x20], &point, MemoryLayout<CGPoint>.size)
    memcpy(&bytes[0x3C], &windowID, MemoryLayout<CGWindowID>.size)
    bytes.withUnsafeMutableBufferPointer { buffer in
        guard let baseAddress = buffer.baseAddress else { return }
        baseAddress[0x08] = 0x01
        _ = postEventRecord(&processSerialNumber, baseAddress)
        baseAddress[0x08] = 0x02
        baseAddress[0xC4] = 0x00
        _ = postEventRecord(&processSerialNumber, baseAddress)
    }
}

@_silgen_name("GetProcessForPID")
@discardableResult
private func dockHoverProcessSerialNumber(for pid: pid_t, _ processSerialNumber: UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus

enum AccessibilityService {
    static func value(_ element: AXUIElement, _ attribute: CFString) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &result) == .success else { return nil }
        return result
    }

    static func elements(_ element: AXUIElement, _ attribute: CFString) -> [AXUIElement] {
        value(element, attribute) as? [AXUIElement] ?? []
    }

    static func string(_ element: AXUIElement, _ attribute: CFString) -> String {
        value(element, attribute) as? String ?? ""
    }

    static func windowNumber(_ element: AXUIElement) -> CGWindowID? {
        var windowID: CGWindowID = 0
        guard axWindowNumber(element, &windowID) == .success, windowID != 0 else { return nil }
        return windowID
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = value(element, kAXPositionAttribute as CFString),
              let size = value(element, kAXSizeAttribute as CFString),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }
}

struct DockTarget {
    let application: NSRunningApplication
    let anchor: CGRect
    let screenFrame: CGRect
    let edge: DockEdge
    let displayID: String?
    var pid: pid_t { application.processIdentifier }
}

extension NSScreen {
    var dockDisplayID: String? {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(number.uint32Value)) else { return nil }
        return (CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String?)?.uppercased()
    }
}

@MainActor
final class DockObserver {
    private let system = AXUIElementCreateSystemWide()
    private var dockPID: pid_t = 0
    private var dockElement: AXUIElement?
    private var cachedItems: [AXUIElement] = []
    private var lastItem: AXUIElement?
    private var lastApplication: NSRunningApplication?
    private var lastScan: TimeInterval = 0

    init() {
        AXUIElementSetMessagingTimeout(system, 0.08)
    }

    func target(at point: CGPoint, now: TimeInterval) -> DockTarget? {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }),
              min(point.x - screen.frame.minX, screen.frame.maxX - point.x, point.y - screen.frame.minY) < 240,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        if dockPID != dock.processIdentifier {
            dockPID = dock.processIdentifier
            dockElement = AXUIElementCreateApplication(dockPID)
            if let dockElement { AXUIElementSetMessagingTimeout(dockElement, 0.08) }
            cachedItems = []
            lastItem = nil
            lastApplication = nil
            lastScan = 0
        }
        guard let dockElement else { return nil }
        let mainHeight = NSScreen.screens.first?.frame.maxY ?? CGDisplayBounds(CGMainDisplayID()).height
        let quartzPoint = CGPoint(x: point.x, y: mainHeight - point.y)

        // 系统命中结果已包含最上层元素。仅在查询失败或返回容器时再查 Dock。
        if let top = hitTest(system, at: quartzPoint) {
            var owner: pid_t = 0
            if AXUIElementGetPid(top, &owner) == .success, owner != dockPID { return nil }
            if let item = applicationItem(containing: top) {
                return resolveItem(item, screen: screen, mainHeight: mainHeight)
            }
        }
        if let hit = hitTest(dockElement, at: quartzPoint), let item = applicationItem(containing: hit),
           let frame = AccessibilityService.frame(item), frame.contains(quartzPoint) {
            return resolveItem(item, screen: screen, mainHeight: mainHeight)
        }

        // 部分系统版本 Dock 的坐标命中不稳定，回退到 AX 子元素；每次使用当前几何，兼容图标放大。
        if now - lastScan > 0.6 {
            cachedItems = findDockItems(dockElement, depth: 0)
            lastScan = now
        }
        for item in cachedItems {
            guard let rect = AccessibilityService.frame(item), rect.contains(quartzPoint),
                  let target = resolveItem(item, screen: screen, mainHeight: mainHeight) else { continue }
            return target
        }
        return nil
    }

    private func findDockItems(_ element: AXUIElement, depth: Int) -> [AXUIElement] {
        guard depth < 5 else { return [] }
        if AccessibilityService.string(element, kAXSubroleAttribute as CFString) == (kAXApplicationDockItemSubrole as String) { return [element] }
        return AccessibilityService.elements(element, kAXChildrenAttribute as CFString).prefix(160).flatMap { findDockItems($0, depth: depth + 1) }
    }

    private func hitTest(_ root: AXUIElement, at point: CGPoint) -> AXUIElement? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) == .success else { return nil }
        return hit
    }

    private func applicationItem(containing hit: AXUIElement) -> AXUIElement? {
        var item = hit
        for _ in 0..<3 {
            if AccessibilityService.string(item, kAXSubroleAttribute as CFString) == (kAXApplicationDockItemSubrole as String) { return item }
            guard let parent = AccessibilityService.value(item, kAXParentAttribute as CFString), CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            item = parent as! AXUIElement
        }
        return nil
    }

    private func runningApplication(for item: AXUIElement) -> NSRunningApplication? {
        // AX 引用可能每次都重新创建，使用 CFEqual 判断是否仍是同一个图标。
        if let lastItem, CFEqual(item, lastItem), let lastApplication, !lastApplication.isTerminated {
            return lastApplication
        }
        let running = NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
        let value = AccessibilityService.value(item, kAXURLAttribute as CFString)
        if let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:)), url.isFileURL {
            let matches = running.filter { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
            if matches.count == 1 { return matches[0] }
            if let bundleID = Bundle(url: url)?.bundleIdentifier {
                let candidates = running.filter { $0.bundleIdentifier == bundleID }
                return candidates.count == 1 ? candidates[0] : nil
            }
        }
        let title = AccessibilityService.string(item, kAXTitleAttribute as CFString)
        guard !title.isEmpty else { return nil }
        let candidates = running.filter { $0.localizedName == title }
        return candidates.count == 1 ? candidates[0] : nil
    }

    private func resolveItem(_ item: AXUIElement, screen: NSScreen, mainHeight: CGFloat) -> DockTarget? {
        guard let frame = AccessibilityService.frame(item), !frame.isEmpty,
              let application = runningApplication(for: item) else { return nil }
        lastItem = item
        lastApplication = application
        let anchor = PreviewGeometry.appKitRect(from: frame, mainDisplayHeight: mainHeight)
        let distances: [(DockEdge, CGFloat)] = [(.bottom, anchor.midY - screen.frame.minY), (.left, anchor.midX - screen.frame.minX), (.right, screen.frame.maxX - anchor.midX)]
        let edge = distances.min(by: { $0.1 < $1.1 })?.0 ?? .bottom
        return DockTarget(application: application, anchor: anchor, screenFrame: screen.visibleFrame, edge: edge,
                          displayID: screen.dockDisplayID)
    }
}

// AX 引用可跨线程使用；所有窗口查询和动作由 WindowCatalog actor 串行执行。
struct AccessibleWindow: Identifiable, @unchecked Sendable {
    let id: UUID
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

    static func standardFrame(of element: AXUIElement) -> CGRect? {
        guard AccessibilityService.string(element, kAXRoleAttribute as CFString) == (kAXWindowRole as String),
              let frame = AccessibilityService.frame(element) else { return nil }
        let subrole = AccessibilityService.string(element, kAXSubroleAttribute as CFString)
        let isModal = AccessibilityService.value(element, kAXModalAttribute as CFString) as? Bool ?? false
        let hasDefaultButton = AccessibilityService.value(element, kAXDefaultButtonAttribute as CFString) != nil
        let hasFullScreenButton = AccessibilityService.value(element, kAXFullScreenButtonAttribute as CFString) != nil
        return isStandardWindow(subrole: subrole, isModal: isModal, hasDefaultButton: hasDefaultButton,
                                hasFullScreenButton: hasFullScreenButton, frame: frame) ? frame : nil
    }

    static func windowTitle(_ title: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.lowercased() == "undefined" ? nil : trimmed
    }

    /// 预览与切换器共用的窗口准入：标准窗口 + 有效标题，并一次性读出后续需要的属性。
    static func admit(_ element: AXUIElement) -> AdmittedWindow? {
        guard let frame = standardFrame(of: element) else { return nil }
        let rawTitle = AccessibilityService.string(element, kAXTitleAttribute as CFString)
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "undefined" {
            var pid: pid_t = 0
            AXUIElementGetPid(element, &pid)
            WindowTitleLog.record(pid: pid, number: AccessibilityService.windowNumber(element),
                                  frame: frame, reason: trimmed.isEmpty ? "empty" : "undefined")
        }
        guard let title = windowTitle(rawTitle) else { return nil }
        var settable = DarwinBoolean(false)
        let canMinimize = AXUIElementIsAttributeSettable(element, kAXMinimizedAttribute as CFString, &settable) == .success && settable.boolValue
        let minimized = AccessibilityService.value(element, kAXMinimizedAttribute as CFString) as? Bool ?? false
        return AdmittedWindow(
            title: title, frame: frame, windowNumber: AccessibilityService.windowNumber(element),
            isMinimized: minimized,
            canClose: AccessibilityService.value(element, kAXCloseButtonAttribute as CFString) != nil,
            canMinimize: canMinimize
        )
    }
}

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

actor WindowCatalog {
    private var verifiedWindows: [pid_t: [CGWindowID: AccessibleWindow]] = [:]
    private let actionLogger = Logger(subsystem: "com.luckalphie.dockhover", category: "WindowAction")

    func groupedWindows(_ windows: [AccessibleWindow], for application: NSRunningApplication,
                        locations: [WindowDescriptor]) -> [AccessibleWindow] {
        guard windows.count > 1 else { return windows }
        let app = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.15)
        let focusedValue = AccessibilityService.value(app, kAXFocusedWindowAttribute as CFString)
            ?? AccessibilityService.value(app, kAXMainWindowAttribute as CFString)
        let focused = focusedValue.flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
        let locationByID = Dictionary(locations.map { (CGWindowID($0.id), $0) }, uniquingKeysWith: { first, _ in first })
        var groups = [AXUIElement]()
        let members = windows.map { window -> WindowTabGrouping.Member in
            let observation = window.element.flatMap { WindowTabGrouping.observe($0) }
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
        guard let number = AccessibilityService.windowNumber(element), let frame = WindowAdmission.standardFrame(of: element),
              !(AccessibilityService.value(element, kAXMinimizedAttribute as CFString) as? Bool ?? false) else { return nil }
        guard let title = WindowAdmission.windowTitle(AccessibilityService.string(element, kAXTitleAttribute as CFString)) else { return nil }
        _ = recordWindow(element, number: number, title: title, frame: frame,
                         pid: application.processIdentifier, previous: [])
        return (number, frame)
    }

    func windows(for application: NSRunningApplication, previous: [AccessibleWindow]) -> [AccessibleWindow] {
        // AX 读取与准入走共用原语；这里只保留本端特有的 id 稳定与超时兜底。
        guard case .read(let discovered) = WindowDiscovery.enumerateAX(pid: application.processIdentifier) else {
            // AX 超时或无权限期间只保留 WindowServer 仍能确认属于该进程的窗口。
            return previous.filter { window in
                guard window.element != nil, let number = window.windowNumber else { return false }
                var rawNumber = UnsafeRawPointer(bitPattern: UInt(number))
                let numbers = CFArrayCreate(nil, &rawNumber, 1, nil)
                let descriptions = CGWindowListCreateDescriptionFromArray(numbers) as? [[CFString: Any]]
                return descriptions?.contains { ($0[kCGWindowOwnerPID] as? NSNumber)?.int32Value == application.processIdentifier } == true
            }
        }
        var windows = [AccessibleWindow]()
        for read in discovered {
            guard let admitted = read.admitted else {
                if let number = AccessibilityService.windowNumber(read.element) {
                    verifiedWindows[application.processIdentifier]?[number] = nil
                }
                continue
            }
            windows.append(recordWindow(read.element, number: admitted.windowNumber, title: admitted.title,
                                        frame: admitted.frame, minimized: admitted.isMinimized,
                                        pid: application.processIdentifier, previous: previous))
        }
        return Self.orderedByCreation(windows)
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

    private func recordWindow(_ element: AXUIElement, number: CGWindowID?, title: String, frame: CGRect,
                              minimized: Bool = false, pid: pid_t, previous: [AccessibleWindow]) -> AccessibleWindow {
        let known = number.flatMap { verifiedWindows[pid]?[$0] }
        let id = (previous + [known].compactMap { $0 }).first { window in
            guard let oldElement = window.element else { return false }
            return CFEqual(oldElement, element)
        }?.id ?? UUID()
        var settable = DarwinBoolean(false)
        let canMinimize = AXUIElementIsAttributeSettable(element, kAXMinimizedAttribute as CFString, &settable) == .success && settable.boolValue
        let window = AccessibleWindow(id: id, element: element, title: title, frame: frame, windowNumber: number,
                                      isMinimized: minimized, canClose: AccessibilityService.value(element, kAXCloseButtonAttribute as CFString) != nil,
                                      canMinimize: canMinimize)
        if let number { verifiedWindows[pid, default: [:]][number] = window }
        return window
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
                  AccessibilityService.windowNumber(element) == number,
                  let frame = WindowAdmission.standardFrame(of: element),
                  let title = WindowAdmission.windowTitle(AccessibilityService.string(element, kAXTitleAttribute as CFString)) else { return nil }
            var restored = recordWindow(element, number: number, title: title, frame: frame, minimized: window.isMinimized,
                                        pid: pid, previous: [window])
            restored.isOnCurrentDesktop = false
            restored.locationLabel = location.locationLabel
            restored.locationDisplayID = location.locationDisplayID
            restored.locationSpaceID = location.locationSpaceID
            return restored
        }
    }

    /// 为跨桌面补窗恢复真实 AX element。缓存只覆盖此前被 AX 枚举过的窗口——
    /// 若该窗口曾在当前桌面出现（或被预览确认过），element 仍在，激活即可走 AXRaise 路径，
    /// 与预览行为一致；未命中则原样返回，由 focus 的 activate 兜底处理。
    func restoreElement(for window: AccessibleWindow, pid: pid_t) -> AccessibleWindow {
        guard window.element == nil, let number = window.windowNumber,
              let cached = verifiedWindows[pid]?[number], let element = cached.element,
              AccessibilityService.windowNumber(element) == number,
              let frame = WindowAdmission.standardFrame(of: element),
              let title = WindowAdmission.windowTitle(AccessibilityService.string(element, kAXTitleAttribute as CFString)) else {
            return window
        }
        var restored = recordWindow(element, number: number, title: title, frame: frame,
                                    minimized: cached.isMinimized, pid: pid, previous: [window])
        restored.isOnCurrentDesktop = window.isOnCurrentDesktop
        restored.locationLabel = window.locationLabel
        restored.locationDisplayID = window.locationDisplayID
        restored.locationSpaceID = window.locationSpaceID
        return restored
    }

    func forgetApplication(_ pid: pid_t) {
        verifiedWindows[pid] = nil
    }

    func confirmsCaptureWindow(_ window: AccessibleWindow, number: CGWindowID) -> Bool {
        guard let element = window.element, AccessibilityService.windowNumber(element) == number else { return false }
        return AccessibilityService.value(element, kAXMinimizedAttribute as CFString) as? Bool != true
    }

    private func validate(_ window: AccessibleWindow, application: NSRunningApplication) throws {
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

    func focus(_ window: AccessibleWindow, application: NSRunningApplication) throws {
        guard AXIsProcessTrusted() else { throw WindowActionError.failed }
        guard !application.isTerminated else { throw WindowActionError.disappeared }
        if !window.isOnCurrentDesktop, let windowNumber = window.windowNumber {
            if let element = window.element, window.isMinimized {
                _ = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            var processSerialNumber = ProcessSerialNumber()
            if dockHoverProcessSerialNumber(for: application.processIdentifier, &processSerialNumber) == noErr,
               setFrontProcessWindow(&processSerialNumber, windowNumber, 0x200) == .success {
                makeKeyWindow(&processSerialNumber, windowID: windowNumber)
                var usedAXRaise = false
                if let element = window.element {
                    usedAXRaise = AXUIElementPerformAction(element, kAXRaiseAction as CFString) == .success
                    _ = AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
                    _ = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                } else {
                    // 跨桌面补窗没有 AX element，窗口级私有 API 只提交请求、不保证把应用带到前台。
                    // 显式激活目标应用（含其全部窗口），补上预览路径里 AXRaise 所起的激活作用。
                    _ = application.activate(options: [.activateAllWindows])
                }
                actionLogger.notice("cross-desktop focus pid=\(application.processIdentifier, privacy: .public) wid=\(windowNumber, privacy: .public) path=\(usedAXRaise ? "axraise" : "activate-fallback", privacy: .public)")
                return
            }
        }
        try validate(window, application: application)
        guard let element = window.element else {
            guard let windowNumber = window.windowNumber else { throw WindowActionError.unsupported }
            var processSerialNumber = ProcessSerialNumber()
            guard dockHoverProcessSerialNumber(for: application.processIdentifier, &processSerialNumber) == noErr,
                  setFrontProcessWindow(&processSerialNumber, windowNumber, 0x200) == .success else { throw WindowActionError.failed }
            makeKeyWindow(&processSerialNumber, windowID: windowNumber)
            return
        }
        if window.isMinimized {
            guard AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success else { throw WindowActionError.failed }
        }
        // 跨空间切换时请求激活该应用的窗口，再由 AXRaise 选中目标窗口。
        let needsActivation = !application.isActive || !window.isOnCurrentDesktop
        let activated = !needsActivation || application.activate(options: window.isOnCurrentDesktop ? [] : [.activateAllWindows])
        let raised = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        let main = AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        let focused = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        guard activated || raised == .success || main == .success || focused == .success else { throw WindowActionError.failed }
    }

    /// 通过激活目标桌面上的一个窗口，借助「把窗口带到前台」流程让系统带原生动画切换到该桌面。
    /// 仅使用项目已在切换器跨桌面路径验证过的私有 API，返回是否成功提交激活。
    func revealSpace(spaceID: UInt64, window: DisplaySpaces.SpaceWindow) -> Bool {
        guard AXIsProcessTrusted(),
              let application = NSRunningApplication(processIdentifier: window.pid),
              !application.isTerminated else { return false }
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
        target.ownerPID = window.pid
        do {
            try focus(target, application: application)
            actionLogger.notice("reveal-space pid=\(window.pid, privacy: .public) wid=\(window.windowID, privacy: .public) space=\(spaceID, privacy: .public)")
            return true
        } catch {
            actionLogger.notice("reveal-space failed pid=\(window.pid, privacy: .public) wid=\(window.windowID, privacy: .public) error=\(String(describing: error), privacy: .public)")
            return false
        }
    }

    func close(_ window: AccessibleWindow, application: NSRunningApplication) throws {
        try validate(window, application: application)
        guard let element = window.element, let button = AccessibilityService.value(element, kAXCloseButtonAttribute as CFString), CFGetTypeID(button) == AXUIElementGetTypeID() else { throw WindowActionError.unsupported }
        guard AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString) == .success else { throw WindowActionError.failed }
        // 正常关闭可能触发原应用的未保存提示，让该提示进入前台；不强制结束进程。
        _ = application.activate(from: .current, options: [])
    }

    func toggleMinimized(_ window: AccessibleWindow, application: NSRunningApplication) throws {
        if window.isMinimized { try focus(window, application: application); return }
        try validate(window, application: application)
        guard let element = window.element else { throw WindowActionError.unsupported }
        guard window.canMinimize else { throw WindowActionError.unsupported }
        guard AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success else { throw WindowActionError.failed }
    }
}
