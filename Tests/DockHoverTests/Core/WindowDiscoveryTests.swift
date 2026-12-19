import Testing
import Foundation
import AppKit
@testable import DockHover

@Test("补齐原语在没有 windowNumber 时用 id 当窗口号")
func discoverySupplementUsesIDAsFallback() {
    // ScreenCaptureKit 来源的描述只有 id（即窗口号），没有 windowNumber 字段。
    let descriptor = WindowDescriptor(id: 812, title: "截图窗口", frame: CGRect(x: 0, y: 0, width: 900, height: 600),
                                      isOnScreen: true, isSignificant: true, locationLabel: "桌面 2")
    let result = WindowDiscovery.supplement(from: [descriptor], excluding: [])
    #expect(result.count == 1)
    #expect(result.first?.windowNumber == 812)
    #expect(result.first?.element == nil)
    #expect(result.first?.isOnCurrentDesktop == false)
    #expect(result.first?.locationLabel == "桌面 2")
}

@Test("补齐原语复用上一次的窗口 id 保持稳定")
func discoverySupplementReusesStableID() {
    let descriptor = WindowDescriptor(id: 820, title: "稳定窗口", frame: CGRect(x: 0, y: 0, width: 500, height: 400),
                                      windowNumber: 820, isSignificant: true, locationLabel: nil)
    let previousID = UUID()
    let previous = AccessibleWindow(id: previousID, element: nil, title: "旧标题",
                                    frame: .zero, windowNumber: 820, isMinimized: false,
                                    canClose: false, canMinimize: false)
    let result = WindowDiscovery.supplement(from: [descriptor], excluding: [], previous: [previous])
    #expect(result.first?.id == previousID)
    #expect(result.first?.isOnCurrentDesktop == true)
}

@Test("补齐原语过滤幽灵窗口与重复窗口")
func discoverySupplementFiltersGhosts() {
    let ghost = WindowDescriptor(id: 830, title: "幽灵", frame: CGRect(x: 0, y: 0, width: 400, height: 300),
                                 windowNumber: 830, isOnScreen: false, isSignificant: true, locationLabel: nil)
    let duplicate = WindowDescriptor(id: 831, title: "重复", frame: CGRect(x: 0, y: 0, width: 400, height: 300),
                                     windowNumber: 831, isOnScreen: true, isSignificant: true, locationLabel: "桌面 2")
    let result = WindowDiscovery.supplement(from: [ghost, duplicate], excluding: [831])
    #expect(result.isEmpty)
}

@Test("位置打标原语写入桌面标签并在缺失时沿用上次状态")
func discoveryApplyLocations() {
    let previousID = UUID()
    let located = AccessibleWindow(id: UUID(), element: nil, title: "跨桌面", frame: .zero,
                                   windowNumber: 900, isMinimized: false, canClose: false, canMinimize: false)
    let unknown = AccessibleWindow(id: previousID, element: nil, title: "未知", frame: .zero,
                                   windowNumber: 901, isMinimized: false, canClose: false, canMinimize: false)
    let descriptor = WindowDescriptor(id: 900, title: "跨桌面", frame: .zero, windowNumber: 900,
                                      locationLabel: "桌面 2", locationDisplayID: "D1", locationSpaceID: 42)
    let result = WindowDiscovery.applyLocations([located, unknown], descriptors: [descriptor],
                                                previousDesktopStates: [previousID: false])
    #expect(result[0].locationLabel == "桌面 2")
    #expect(result[0].locationDisplayID == "D1")
    #expect(result[0].locationSpaceID == 42)
    #expect(result[0].isOnCurrentDesktop == false)
    #expect(result[1].isOnCurrentDesktop == false)
}
