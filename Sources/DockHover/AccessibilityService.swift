import AppKit
import ApplicationServices
import CoreGraphics
import Darwin

@_silgen_name("_AXUIElementGetWindow")
private func axWindowNumber(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

private typealias SetFrontProcessWindowFunction = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> CGError
private typealias PostEventRecordFunction = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> CGError
private typealias CGSMainConnectionFunction = @convention(c) () -> UInt32
private typealias SetCurrentSpaceFunction = @convention(c) (UInt32, CFString, UInt64) -> CGError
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
private let cgsMainConnectionFunction: CGSMainConnectionFunction? = {
    guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
          let symbol = dlsym(skyLight, "CGSMainConnectionID") else { return nil }
    return unsafeBitCast(symbol, to: CGSMainConnectionFunction.self)
}()
private let setCurrentSpaceFunction: SetCurrentSpaceFunction? = {
    guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
          let symbol = dlsym(skyLight, "SLSManagedDisplaySetCurrentSpace") else { return nil }
    return unsafeBitCast(symbol, to: SetCurrentSpaceFunction.self)
}()

private func setFrontProcessWindow(_ processSerialNumber: UnsafeMutablePointer<ProcessSerialNumber>, _ windowID: CGWindowID, _ mode: UInt32) -> CGError? {
    setFrontProcessWindowFunction?(processSerialNumber, windowID, mode)
}

/// macOS 27 上仅前台进程不足以切换桌面，需要先切目标显示器当前 Space。
private func switchToSpace(displayID: String, spaceID: UInt64) -> CGError? {
    guard let connection = cgsMainConnectionFunction?(),
          let setCurrentSpace = setCurrentSpaceFunction else { return nil }
    return setCurrentSpace(connection, displayID as CFString, spaceID)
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
}

enum WindowActionError: LocalizedError {
    case disappeared, unsupported, failed
    var errorDescription: String? {
        switch self {
        case .disappeared: return "窗口已关闭，请重新悬停刷新。"
        case .unsupported: return "此应用不支持这项窗口操作。"
        case .failed: return "窗口操作未完成，请检查辅助功能权限或重试。"
        }
    }
}

actor WindowCatalog {
    func windows(for application: NSRunningApplication, previous: [AccessibleWindow]) throws -> [AccessibleWindow] {
        let app = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var result: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &result)
        guard error == .success || error == .noValue else { return previous }
        let elements = result as? [AXUIElement] ?? []
        return elements.prefix(100).compactMap { element in
            let role = AccessibilityService.string(element, kAXRoleAttribute as CFString)
            let subrole = AccessibilityService.string(element, kAXSubroleAttribute as CFString)
            guard role == (kAXWindowRole as String), subrole != (kAXSystemDialogSubrole as String) else { return nil }
            let minimized = AccessibilityService.value(element, kAXMinimizedAttribute as CFString) as? Bool ?? false
            let frame = AccessibilityService.frame(element) ?? .zero
            guard minimized || (frame.width > 60 && frame.height > 40) else { return nil }
            var settable = DarwinBoolean(false)
            let canMinimize = AXUIElementIsAttributeSettable(element, kAXMinimizedAttribute as CFString, &settable) == .success && settable.boolValue
            return AccessibleWindow(id: previous.first(where: { CFEqual($0.element, element) })?.id ?? UUID(), element: element,
                                    title: AccessibilityService.string(element, kAXTitleAttribute as CFString), frame: frame,
                                    windowNumber: AccessibilityService.windowNumber(element), isMinimized: minimized,
                                    canClose: AccessibilityService.value(element, kAXCloseButtonAttribute as CFString) != nil, canMinimize: canMinimize)
        }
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
        if !window.isOnCurrentDesktop,
           let displayID = window.locationDisplayID,
           let spaceID = window.locationSpaceID {
            _ = switchToSpace(displayID: displayID, spaceID: spaceID)
        }
        if !window.isOnCurrentDesktop, let windowNumber = window.windowNumber {
            if let element = window.element, window.isMinimized {
                _ = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            var processSerialNumber = ProcessSerialNumber()
            if dockHoverProcessSerialNumber(for: application.processIdentifier, &processSerialNumber) == noErr,
               setFrontProcessWindow(&processSerialNumber, windowNumber, 0x200) == .success {
                makeKeyWindow(&processSerialNumber, windowID: windowNumber)
                if let element = window.element {
                    _ = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
                    _ = AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
                    _ = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                }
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
