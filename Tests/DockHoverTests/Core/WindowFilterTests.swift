import Testing
import Foundation
import AppKit
@testable import DockHover

@Test("排除应用文本解析为 bundle ID 集合")
func excludedBundleIDsParsing() {
    let set = WindowFilter.excludedBundleIDs(from: "com.apple.Safari\n com.foo.Bar  \n\n")
    #expect(set == ["com.apple.Safari", "com.foo.Bar"])
    #expect(WindowFilter.excludedBundleIDs(from: "").isEmpty)
}

@MainActor
@Test("切换器默认排除便签，且用户清空后不会被重新写回")
func defaultSwitcherExcludedApplications() {
    let suite = "DefaultSwitcherExcludedApps"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    let prefs = AppPreferences(defaults: defaults)
    #expect(prefs.switcherExcludedApplications == WindowFilter.defaultSwitcherExcludedApplications)
    #expect(prefs.isSwitcherExcluded(WindowFilter.defaultSwitcherExcludedApplications))
    prefs.switcherExcludedApplications = ""
    #expect(AppPreferences(defaults: defaults).switcherExcludedApplications.isEmpty)
    defaults.removePersistentDomain(forName: suite)
}

@Test("本进程 PID 被排除时不会进入候选")
func excludedPIDIsRejected() {
    let app = NSRunningApplication.current
    #expect(!WindowFilter.isEligibleApplication(app, excludedPIDs: [app.processIdentifier]))
}

@Test("切换器允许有标准窗口的 accessory 应用，仍排除后台与排除项")
func switcherAllowsAccessoryApplications() {
    func eligible(_ bundleID: String, supportsWindows: Bool, excludedPIDs: Set<pid_t> = [],
                  excludedBundleIDs: Set<String> = []) -> Bool {
        WindowFilter.isSwitcherEligible(pid: 37, bundleID: bundleID, supportsWindows: supportsWindows,
                                        terminated: false, excludedPIDs: excludedPIDs,
                                        excludedBundleIDs: excludedBundleIDs)
    }
    #expect(eligible("com.example.accessory", supportsWindows: true))
    #expect(!eligible("com.example.accessory", supportsWindows: false))
    #expect(!eligible("com.example.accessory", supportsWindows: true, excludedPIDs: [37]))
    #expect(!eligible("com.example.accessory", supportsWindows: true, excludedBundleIDs: ["com.example.accessory"]))
}

@Test("切换器桌面范围：已知其他桌面排除，未知窗口保留")
func desktopWindowFilterScope() {
    let filter = DesktopWindowFilter(allowed: [1, 2], known: [1, 2, 3], current: [1])
    #expect(filter.includes(1))
    #expect(filter.includes(2))
    #expect(!filter.includes(3))     // 已知不在允许范围
    #expect(filter.includes(99))     // 空间信息未知，保留
    #expect(filter.includes(nil))    // 无窗口号，保留
    #expect(filter.isOnCurrentDesktop(1))
    #expect(!filter.isOnCurrentDesktop(2))   // 已放开但不在当前桌面
    #expect(filter.isOnCurrentDesktop(99))   // 未知默认当前桌面
}

@Test("切换器范围开关：默认当前桌面，可分别放开其他显示器/桌面")
func switcherScopeFlags() {
    // 当前显示器当前桌面：始终允许
    #expect(WindowFilter.matchesSwitcherScope(displayID: "A", isCurrentDesktop: true, targetDisplayID: "A",
                                              showsOtherDisplays: false, showsOtherDesktops: false))
    // 当前显示器其他桌面：默认排除，开 otherDesktops 才允许
    #expect(!WindowFilter.matchesSwitcherScope(displayID: "A", isCurrentDesktop: false, targetDisplayID: "A",
                                               showsOtherDisplays: false, showsOtherDesktops: false))
    #expect(WindowFilter.matchesSwitcherScope(displayID: "A", isCurrentDesktop: false, targetDisplayID: "A",
                                              showsOtherDisplays: false, showsOtherDesktops: true))
    // 其他显示器当前桌面：默认排除，开 otherDisplays 才允许
    #expect(!WindowFilter.matchesSwitcherScope(displayID: "B", isCurrentDesktop: true, targetDisplayID: "A",
                                               showsOtherDisplays: false, showsOtherDesktops: false))
    #expect(WindowFilter.matchesSwitcherScope(displayID: "B", isCurrentDesktop: true, targetDisplayID: "A",
                                              showsOtherDisplays: true, showsOtherDesktops: false))
    // 其他显示器其他桌面：需两个开关都开
    #expect(!WindowFilter.matchesSwitcherScope(displayID: "B", isCurrentDesktop: false, targetDisplayID: "A",
                                               showsOtherDisplays: true, showsOtherDesktops: false))
    #expect(WindowFilter.matchesSwitcherScope(displayID: "B", isCurrentDesktop: false, targetDisplayID: "A",
                                              showsOtherDisplays: true, showsOtherDesktops: true))
}
