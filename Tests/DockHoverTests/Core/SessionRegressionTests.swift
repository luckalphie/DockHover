import AppKit
import Testing
@testable import DockHover

@Suite("预览和切换器会话")
struct SessionRegressionTests {
    @Test("锁屏和睡眠重叠时，唤醒屏幕不会提前恢复截图")
    func lockAndSleep() {
        var suspension = SessionSuspension()
        suspension.suspend(Notification.Name("com.apple.screenIsLocked"))
        suspension.suspend(NSWorkspace.screensDidSleepNotification)
        suspension.resume(NSWorkspace.screensDidWakeNotification)
        #expect(suspension.isSuspended)
        suspension.resume(Notification.Name("com.apple.screenIsUnlocked"))
        #expect(!suspension.isSuspended)
    }

    @Test("唤醒通知未与挂起通知配对时不残留永久挂起")
    func unmatchedWakeClearsSuspension() {
        var suspension = SessionSuspension()
        suspension.suspend(Notification.Name("com.apple.screenIsLocked"))
        suspension.resume(NSWorkspace.didWakeNotification)
        #expect(!suspension.isSuspended)

        suspension.suspend(NSWorkspace.willSleepNotification)
        suspension.suspend(Notification.Name("com.apple.screenIsLocked"))
        suspension.resume(NSWorkspace.screensDidWakeNotification)
        #expect(!suspension.isSuspended)
    }

    @Test("已配对的唤醒只清除对应挂起项，不影响其它真实挂起")
    func pairedWakeKeepsOtherSuspensions() {
        var suspension = SessionSuspension()
        suspension.suspend(NSWorkspace.willSleepNotification)
        suspension.suspend(NSWorkspace.screensDidSleepNotification)
        suspension.resume(NSWorkspace.screensDidWakeNotification)
        #expect(suspension.isSuspended)
        suspension.resume(NSWorkspace.didWakeNotification)
        #expect(!suspension.isSuspended)
    }

    @Test("跨屏开始会话时使用当前显示器，桌面编号跳过全屏，多个桌面共享窗口优先本地")
    func scopeAndNumbering() {
        let snapshots = DisplaySpaces.parse([
            ["Display Identifier": "b", "Current Space": ["id64": "5"], "Spaces": [["id64": "5", "type": "0"]]],
            ["Display Identifier": "a", "Current Space": ["id64": 1], "Spaces": [
                ["id64": 1, "type": 0], ["id64": 2, "type": 4], ["id64": 3, "type": 0]
            ]]
        ])
        let desktops = DesktopSnapshot.make(displays: snapshots, orderedIDs: ["A", "B"]) { id in
            id == 5 || id == 1 ? [CGWindowID(id), 99, 99] : [CGWindowID(id)]
        }
        let a = desktops.desktopFilter(for: "A", showsOtherDisplays: false, showsOtherDesktops: false)
        let b = desktops.desktopFilter(for: "B", showsOtherDisplays: false, showsOtherDesktops: false)
        #expect(a?.allowed == [1, 99])
        #expect(b?.allowed == [5, 99])
        #expect(desktops.memberships[3]?.first?.desktopNumber == 2)
        #expect(desktops.memberships[2]?.first?.desktopNumber == nil)
        #expect(desktops.memberships[5]?.first?.displayNumber == 2)
        #expect(desktops.target(for: 3, displayID: "A")?.label?.isEmpty == false)
        #expect(desktops.target(for: 2, displayID: "A")?.label?.isEmpty == false)
        #expect(desktops.target(for: 5, displayID: "A")?.label?.isEmpty == false)
        #expect(desktops.target(for: 99, displayID: "A")?.spaceID == 1)
        #expect(desktops.memberships[99]?.count == 2)
        #expect(desktops.desktopFilter(for: "B", showsOtherDisplays: true, showsOtherDesktops: false)?.allowed == [1, 5, 99])
        #expect(desktops.desktopFilter(for: "A", showsOtherDisplays: false, showsOtherDesktops: true)?.allowed == [1, 2, 3, 99])
    }

    @Test("切桌面后立即开始会话时使用刷新后的当前桌面")
    func desktopSwitchUsesFreshSnapshot() {
        let before = DisplaySpaces.parse([
            ["Display Identifier": "a", "Current Space": ["id64": 1], "Spaces": [
                ["id64": 1, "type": 0], ["id64": 3, "type": 0]
            ]]
        ])
        let desktops = DesktopSnapshot.make(displays: before, orderedIDs: ["A"]) { id in
            id == 1 ? [1] : [3]
        }
        #expect(desktops.desktopFilter(for: "A", showsOtherDisplays: false, showsOtherDesktops: false)?.allowed == [1])

        let after = DisplaySpaces.parse([
            ["Display Identifier": "a", "Current Space": ["id64": 3], "Spaces": [
                ["id64": 1, "type": 0], ["id64": 3, "type": 0]
            ]]
        ])
        let refreshed = desktops.refreshedCurrentSpaces(displays: after, orderedIDs: ["A"])
        #expect(desktops.currentSignature() != refreshed.currentSignature())
        #expect(refreshed.desktopFilter(for: "A", showsOtherDisplays: false, showsOtherDesktops: false)?.allowed == [3])
        #expect(refreshed.target(for: 1, displayID: "A")?.label?.isEmpty == false)
        #expect(refreshed.target(for: 3, displayID: "A")?.label == nil)
    }

    @Test("刷新期间保持顺序和选中项，过滤关闭窗口，不加入新窗口")
    func freezeSession() {
        let next = WindowHistory.survivingSelection([3, 1, 2], selected: 1, live: [1, 2, 4])
        #expect(next?.ids == [1, 2])
        #expect(next?.index == 0)
        #expect(WindowHistory.survivingSelection([3, 1, 2], selected: 2, live: [3, 1])?.index == 1)
        #expect(WindowHistory.survivingSelection([3], selected: 0, live: [4]) == nil)
    }

    @Test("只对已知远程客户端的全屏或待确认状态放行")
    func remoteClients() {
        for id in ["com.apple.ScreenSharing", "com.microsoft.rdc.macos", "com.teamviewer.TeamViewer"] {
            #expect(ScreenSharingGuard.shouldBypass(bundleID: id, fullscreen: true))
            #expect(ScreenSharingGuard.shouldBypass(bundleID: id, fullscreen: nil))
            #expect(!ScreenSharingGuard.shouldBypass(bundleID: id, fullscreen: false))
        }
        #expect(!ScreenSharingGuard.shouldBypass(bundleID: "com.apple.Safari", fullscreen: true))
        #expect(!ScreenSharingGuard.shouldBypass(bundleID: nil, fullscreen: nil))
    }

    @Test("新的窗口操作、用户切换应用或桌面、显示器拔出均使延迟重试失效")
    func navigationIntent() {
        let navigation = NavigationIntent()
        let first = navigation.begin()
        let next = navigation.begin()
        #expect(!navigation.isCurrent(first))
        #expect(navigation.isCurrent(next))
        func retry(_ pid: pid_t, _ space: UInt64?) -> Bool {
            NavigationIntent.mayRetry(source: 1, target: 2, front: pid, initialSpace: 3, targetSpace: 4, currentSpace: space)
        }
        #expect(retry(1, 3))
        #expect(retry(2, 4))
        #expect(!retry(5, 3))
        #expect(!retry(2, 5))
        #expect(!retry(2, nil))
    }

    @Test("窗口缺号时先匹配再补窗，保留旧卡片标识，排除异常远的占位窗口")
    func resolveBeforeSupplement() {
        let frame = CGRect(x: -1000, y: 40, width: 800, height: 500)
        let display = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        #expect(WindowDiscovery.isPlausibleFrame(frame, displays: [display]))
        #expect(!WindowDiscovery.isPlausibleFrame(frame.offsetBy(dx: 0, dy: 10000), displays: [display]))
        let target = WindowDescriptor(id: 33, title: "Test", frame: frame)
        let previous = AccessibleWindow(id: UUID(), element: nil, title: "Test", frame: frame, windowNumber: 33,
                                        isMinimized: false, canClose: false, canMinimize: false)
        var ax = previous
        ax.id = UUID()
        ax.windowNumber = nil
        let matches = WindowDiscovery.resolveNumbers([ax], from: [target], previous: [previous])
        #expect(matches.first?.windowNumber == 33)
        #expect(matches.first?.id == previous.id)
        #expect(WindowDiscovery.supplement(from: [target], excluding: Set(matches.compactMap(\.windowNumber))).isEmpty)
    }

    @Test("AX 暂时不返回窗口号时继承同一元素的历史号，新号仍以系统为准")
    func inheritsWindowNumberUntilAXReturns() {
        let element = AXUIElementCreateApplication(getpid())
        let previous = AccessibleWindow(id: UUID(), element: element, title: "Stable", frame: .zero,
                                        windowNumber: 77, isMinimized: false, canClose: false, canMinimize: false)
        #expect(WindowCatalog.inheritedWindowNumber(admitted: nil, element: element, previous: [previous]) == 77)
        #expect(WindowCatalog.inheritedWindowNumber(admitted: 88, element: element, previous: [previous]) == 88)
        #expect(WindowCatalog.inheritedWindowNumber(admitted: nil, element: element, previous: []) == nil)
    }

    @Test("权限页和关于页可以独立导航，无障碍文案替换窗口名")
    func settingsNavigation() {
        let selection = SettingsSelection()
        selection.show(.permissions)
        #expect(selection.section == .permissions)
        selection.show(.about)
        #expect(selection.section == .about)
        selection.show(.launcher)
        #expect(selection.section == .launcher)
        let text = DockHoverLanguage.format("Switch to %@", "Demo")
        #expect(text.contains("Demo"))
        #expect(!text.contains("%@"))
    }

    @Test("合并项目只保留当前标签，独立窗口和另一桌面的同名项目不合并")
    func projectTabs() {
        func member(_ id: CGWindowID, title: String, group: Int?, space: UInt64, focused: Bool = false) -> WindowTabGrouping.Member {
            WindowTabGrouping.Member(number: id, title: title, group: group, tabTitles: ["Alpha", "Beta", "Gamma"],
                                     selectedTitle: "Alpha", spaceID: space, isOnScreen: focused,
                                     isFocused: focused, isMinimized: false)
        }
        let windows = [
            member(1, title: "Beta", group: 1, space: 5),
            member(2, title: "Alpha", group: 1, space: 5, focused: true),
            member(3, title: "Gamma", group: nil, space: 5),
            member(4, title: "Gamma", group: nil, space: 6),
            member(5, title: "Delta", group: nil, space: 5)
        ]
        #expect(WindowTabGrouping.representatives(windows) == [1, 3, 4])
    }
}
