import AppKit

/// 窗口准入规则的唯一来源。悬停预览与 Cmd+Tab 切换器共用同一套应用过滤，
/// 窗口本身的标准性由 `WindowAdmission` 判定。
enum WindowFilter {
    static let defaultSwitcherExcludedApplications = "com.apple.Stickies"

    /// 参与窗口枚举的常规前台应用：未退出、属于普通 App、不在排除列表、不是本进程。
    static func isEligibleApplication(_ app: NSRunningApplication,
                                      excludedPIDs: Set<pid_t> = [],
                                      excludedBundleIDs: Set<String> = []) -> Bool {
        isEligible(pid: app.processIdentifier, bundleID: app.bundleIdentifier, regular: app.activationPolicy == .regular,
                   terminated: app.isTerminated, excludedPIDs: excludedPIDs, excludedBundleIDs: excludedBundleIDs)
    }

    static func isSwitcherEligibleApplication(_ app: NSRunningApplication,
                                              excludedPIDs: Set<pid_t> = [],
                                              excludedBundleIDs: Set<String> = []) -> Bool {
        let supportsWindows = app.activationPolicy == .regular || app.activationPolicy == .accessory
        return isSwitcherEligible(pid: app.processIdentifier, bundleID: app.bundleIdentifier,
                                  supportsWindows: supportsWindows, terminated: app.isTerminated,
                                  excludedPIDs: excludedPIDs, excludedBundleIDs: excludedBundleIDs)
    }

    static func isSwitcherEligible(pid: pid_t, bundleID: String?, supportsWindows: Bool, terminated: Bool,
                                   excludedPIDs: Set<pid_t>, excludedBundleIDs: Set<String>) -> Bool {
        supportsWindows && !terminated && !excludedPIDs.contains(pid)
            && bundleID.map(excludedBundleIDs.contains) != true
    }

    static func isEligible(pid: pid_t, bundleID: String?, regular: Bool, terminated: Bool,
                           excludedPIDs: Set<pid_t>, excludedBundleIDs: Set<String>) -> Bool {
        regular && !terminated && !excludedPIDs.contains(pid) && bundleID.map(excludedBundleIDs.contains) != true
    }

    /// 把设置里的排除应用文本解析成 bundle ID 集合。
    static func excludedBundleIDs(from raw: String) -> Set<String> {
        Set(raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty })
    }

    /// 切换器范围判定：默认只保留当前显示器的当前桌面；
    /// 两个开关分别放开其他显示器与其他桌面，互不干扰。
    static func matchesSwitcherScope(displayID: String, isCurrentDesktop: Bool,
                                     targetDisplayID: String?,
                                     showsOtherDisplays: Bool, showsOtherDesktops: Bool) -> Bool {
        let hasTarget = !(targetDisplayID ?? "").isEmpty
        let displayOK = showsOtherDisplays || !hasTarget || displayID == targetDisplayID
        let desktopOK = showsOtherDesktops || isCurrentDesktop
        return displayOK && desktopOK
    }
}
