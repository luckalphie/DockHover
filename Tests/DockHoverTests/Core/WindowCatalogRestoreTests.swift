import Testing
import Foundation
import AppKit
@testable import DockHover

@MainActor
@Test("恢复 element 在缓存未命中时原样返回补窗并保留位置标记")
func restoreElementKeepsWindowWhenCacheMisses() async {
    let catalog = WindowCatalog()
    var window = AccessibleWindow(id: UUID(), element: nil, title: "跨桌面窗口",
                                  frame: CGRect(x: 0, y: 0, width: 900, height: 600),
                                  windowNumber: 99001, isMinimized: false,
                                  canClose: false, canMinimize: false)
    window.isOnCurrentDesktop = false
    window.locationLabel = "桌面 2"
    window.locationDisplayID = "1"
    window.locationSpaceID = 42

    let restored = await catalog.restoreElement(for: window, pid: 20042)

    #expect(restored.id == window.id)
    #expect(restored.element == nil)
    #expect(restored.windowNumber == 99001)
    #expect(restored.isOnCurrentDesktop == false)
    #expect(restored.locationLabel == "桌面 2")
    #expect(restored.locationDisplayID == "1")
    #expect(restored.locationSpaceID == 42)
}

@MainActor
@Test("恢复 element 不会改动已带 AX element 的窗口")
func restoreElementLeavesRealElementUntouched() async {
    let catalog = WindowCatalog()
    // 用系统里任意一个真实窗口的 AX element 做样本；没有则跳过断言，只验证不崩溃。
    guard let app = NSWorkspace.shared.runningApplications.first(where: {
        $0.activationPolicy == .regular && !$0.isTerminated
    }) else { return }
    let axApp = AXUIElementCreateApplication(app.processIdentifier)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value) == .success,
          let elements = value as? [AXUIElement], let element = elements.first else { return }

    let window = AccessibleWindow(id: UUID(), element: element, title: "已有 element",
                                  frame: .zero, windowNumber: nil, isMinimized: false,
                                  canClose: false, canMinimize: false)
    let restored = await catalog.restoreElement(for: window, pid: app.processIdentifier)
    #expect(restored.element != nil)
    #expect(restored.id == window.id)
}
