import AppKit
import ApplicationServices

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
        guard let context = dockContext(at: point) else { return nil }
        let quartzPoint = CGPoint(x: point.x, y: context.mainHeight - point.y)

        // 系统命中结果已包含最上层元素。仅在查询失败或返回容器时再查 Dock。
        if let top = hitTest(system, at: quartzPoint) {
            var owner: pid_t = 0
            if AXUIElementGetPid(top, &owner) == .success, owner != dockPID { return nil }
            if let item = applicationItem(containing: top) {
                return resolveItem(item, screen: context.screen, mainHeight: context.mainHeight)
            }
        }
        if let hit = hitTest(context.element, at: quartzPoint), let item = applicationItem(containing: hit),
           let frame = AccessibilityService.frame(item), frame.contains(quartzPoint) {
            return resolveItem(item, screen: context.screen, mainHeight: context.mainHeight)
        }

        // 部分系统版本 Dock 的坐标命中不稳定，回退到 AX 子元素；每次使用当前几何，兼容图标放大。
        if now - lastScan > 0.6 {
            cachedItems = findDockItems(context.element, depth: 0)
            lastScan = now
        }
        for item in cachedItems {
            guard let rect = AccessibilityService.frame(item), rect.contains(quartzPoint),
                  let target = resolveItem(item, screen: context.screen, mainHeight: context.mainHeight) else { continue }
            return target
        }
        return nil
    }

    /// 指针是否落在 Dock 自身的元素上（应用图标、废纸篓、分隔线或 Dock 背景）。
    /// Dock 的右键菜单只会在这些位置弹出，所以用它判断右键是否需要冻结悬停，
    /// 避免在桌面或其它应用里右键也被当成「菜单已打开」。
    func containsDockElement(at point: CGPoint) -> Bool {
        guard let context = dockContext(at: point) else { return false }
        let quartzPoint = CGPoint(x: point.x, y: context.mainHeight - point.y)
        if let top = hitTest(system, at: quartzPoint) {
            var owner: pid_t = 0
            if AXUIElementGetPid(top, &owner) == .success { return owner == dockPID }
        }
        if hitTest(context.element, at: quartzPoint) != nil { return true }
        return cachedItems.contains { AccessibilityService.frame($0)?.contains(quartzPoint) == true }
    }

    /// 查找指针附近 Dock 的 AX 元素，并处理 Dock 重启后的缓存失效。
    private func dockContext(at point: CGPoint) -> (element: AXUIElement, screen: NSScreen, mainHeight: CGFloat)? {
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
        return (dockElement, screen, mainHeight)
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
