import Testing
import Foundation
import AppKit
@testable import DockHover

@MainActor
@Test("补齐候选会跳过已有窗口、无效标题与小尺寸窗口")
func supplementFiltersCandidates() {
    // 用真实运行中的常规应用作为样例；测试进程自身是 .undefined，无法通过 WindowFilter。
    guard let app = NSWorkspace.shared.runningApplications.first(where: {
        $0.activationPolicy == .regular && $0.bundleIdentifier != nil
    }) else { return }
    let pid = app.processIdentifier
    let valid = WindowDescriptor(id: 668, title: "百度一下", frame: CGRect(x: 0, y: 0, width: 1440, height: 809),
                                 windowNumber: 668, ownerPID: pid,
                                 isSignificant: true, locationLabel: "Desktop 2")
    let emptyTitle = WindowDescriptor(id: 669, title: "   ", frame: CGRect(x: 0, y: 0, width: 1440, height: 809),
                                      windowNumber: 669, ownerPID: pid,
                                      isSignificant: true, locationLabel: "Desktop 2")
    let tiny = WindowDescriptor(id: 670, title: "小窗", frame: CGRect(x: 0, y: 0, width: 1, height: 1),
                                windowNumber: 670, ownerPID: pid,
                                isSignificant: false, locationLabel: "Desktop 2")
    let duplicate = WindowDescriptor(id: 671, title: "已存在", frame: CGRect(x: 0, y: 0, width: 400, height: 300),
                                     windowNumber: 671, ownerPID: pid,
                                     isSignificant: true, locationLabel: "Desktop 2")

    let result = SwitcherWindowEnumerator.supplement(
        from: [valid, emptyTitle, tiny, duplicate],
        excluding: [671],
        excludedPIDs: [],
        excludedBundleIDs: [],
        runningApps: [app]
    )
    #expect(result.count == 1)
    #expect(result.first?.title == "百度一下")
    #expect(result.first?.window.windowNumber == 668)
    #expect(result.first?.window.isOnCurrentDesktop == false)
    #expect(result.first?.window.element == nil)
}

@MainActor
@Test("补齐候选会排除被排除的进程与 bundle ID")
func supplementRespectsExclusions() {
    guard let app = NSWorkspace.shared.runningApplications.first(where: {
        $0.activationPolicy == .regular && $0.bundleIdentifier != nil
    }) else { return }
    let descriptor = WindowDescriptor(id: 700, title: "目标窗口", frame: CGRect(x: 0, y: 0, width: 400, height: 300),
                                      windowNumber: 700, ownerPID: app.processIdentifier,
                                      isSignificant: true, locationLabel: "Desktop 2")
    let byPID = SwitcherWindowEnumerator.supplement(from: [descriptor], excluding: [],
                                                    excludedPIDs: [app.processIdentifier],
                                                    excludedBundleIDs: [], runningApps: [app])
    #expect(byPID.isEmpty)
    if let bundleID = app.bundleIdentifier {
        let byBundle = SwitcherWindowEnumerator.supplement(from: [descriptor], excluding: [],
                                                           excludedPIDs: [], excludedBundleIDs: [bundleID],
                                                           runningApps: [app])
        #expect(byBundle.isEmpty)
    }
}

@Test("补齐候选的几何门槛与标准窗口一致")
func supplementGeometryGate() {
    #expect(WindowDescriptor.minimalFrame(CGRect(x: 0, y: 0, width: 1440, height: 809)) != nil)
    #expect(WindowDescriptor.minimalFrame(CGRect(x: 0, y: 0, width: 80, height: 50)) == nil)
    #expect(WindowDescriptor.minimalFrame(.zero) == nil)
}

@MainActor
@Test("补齐候选会过滤幽灵窗口与缺少 ownerPID 的窗口")
func supplementFiltersGhostAndOrphanWindows() {
    guard let app = NSWorkspace.shared.runningApplications.first(where: {
        $0.activationPolicy == .regular && $0.bundleIdentifier != nil
    }) else { return }
    let ghost = WindowDescriptor(id: 720, title: "幽灵窗口", frame: CGRect(x: 0, y: 0, width: 400, height: 300),
                                 windowNumber: 720, ownerPID: app.processIdentifier,
                                 isOnScreen: false, isSignificant: true, locationLabel: nil)
    let orphan = WindowDescriptor(id: 721, title: "无主窗口", frame: CGRect(x: 0, y: 0, width: 400, height: 300),
                                  windowNumber: 721, ownerPID: nil,
                                  isSignificant: true, locationLabel: "Desktop 2")
    let result = SwitcherWindowEnumerator.supplement(
        from: [ghost, orphan], excluding: [],
        excludedPIDs: [], excludedBundleIDs: [],
        runningApps: [app]
    )
    #expect(result.isEmpty)
}
