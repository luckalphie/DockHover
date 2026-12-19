import Testing
import Foundation
import AppKit
@testable import DockHover

@MainActor
@Test("补齐候选会跳过已有窗口、无效标题与小尺寸窗口")
func supplementFiltersCandidates() {
    let pid: pid_t = 37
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

    let result = WindowDiscovery.supplement(
        from: [valid, emptyTitle, tiny, duplicate],
        excluding: [671],
        allowedPIDs: [37]
    )
    #expect(result.count == 1)
    #expect(result.first?.title == "百度一下")
    #expect(result.first?.windowNumber == 668)
    #expect(result.first?.isOnCurrentDesktop == false)
    #expect(result.first?.element == nil)
}

@MainActor
@Test("补齐候选会排除被排除的进程与 bundle ID")
func supplementRespectsExclusions() {
    let bundleID = "example.app"
    func eligible(_ pids: Set<pid_t>, _ bundles: Set<String>) -> Bool {
        WindowFilter.isEligible(pid: 37, bundleID: bundleID, regular: true, terminated: false,
                                excludedPIDs: pids, excludedBundleIDs: bundles)
    }
    #expect(eligible([], []))
    #expect(!eligible([37], []))
    #expect(!eligible([], [bundleID]))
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
    let ghost = WindowDescriptor(id: 720, title: "幽灵窗口", frame: CGRect(x: 0, y: 0, width: 400, height: 300),
                                 windowNumber: 720, ownerPID: 37,
                                 isOnScreen: false, isSignificant: true, locationLabel: nil)
    let orphan = WindowDescriptor(id: 721, title: "无主窗口", frame: CGRect(x: 0, y: 0, width: 400, height: 300),
                                  windowNumber: 721, ownerPID: nil,
                                  isSignificant: true, locationLabel: "Desktop 2")
    let result = WindowDiscovery.supplement(
        from: [ghost, orphan], excluding: [],
        allowedPIDs: [37]
    )
    #expect(result.isEmpty)
}
