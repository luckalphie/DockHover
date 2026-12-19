import Testing
import Foundation
import AppKit
@testable import DockHover

@Suite("桌面编号与桌面指示器")
struct DesktopNumberingTests {
    private let desktop: Int = 0
    private let fullscreen: Int = 4

    private func space(_ id: UInt64, _ type: Int) -> DisplaySpace {
        DisplaySpace(id: id, type: type)
    }

    @Test("只统计普通桌面，跳过混在中间的全屏 App 空间")
    func numberingSkipsFullscreenSpaces() {
        let spaces = [space(1, desktop), space(2, fullscreen), space(3, desktop)]
        #expect(DesktopNumbering.desktopNumber(spaces: spaces, currentSpaceID: 1) == 1)
        #expect(DesktopNumbering.desktopNumber(spaces: spaces, currentSpaceID: 3) == 2)
        #expect(DesktopNumbering.desktopNumber(spaces: spaces, currentSpaceID: 2) == nil)
    }

    @Test("全屏 App 激活时保持上一个普通桌面编号")
    func fullscreenKeepsLastKnownNumber() {
        let spaces = [space(1, desktop), space(2, fullscreen), space(3, desktop)]
        #expect(DesktopNumbering.resolvedNumber(spaces: spaces, currentSpaceID: 2, lastKnown: 1) == 1)
        #expect(DesktopNumbering.resolvedNumber(spaces: spaces, currentSpaceID: 2, lastKnown: 2) == 2)
        // 没有历史值时退回之前最近的普通桌面；位于首个桌面之前则取 1。
        #expect(DesktopNumbering.resolvedNumber(spaces: spaces, currentSpaceID: 2, lastKnown: nil) == 1)
        let leadingFullscreen = [space(9, fullscreen), space(1, desktop)]
        #expect(DesktopNumbering.resolvedNumber(spaces: leadingFullscreen, currentSpaceID: 9, lastKnown: nil) == 1)
    }

    @Test("没有普通桌面时不显示编号")
    func noDesktopsHasNoNumber() {
        let spaces = [space(2, fullscreen)]
        #expect(DesktopNumbering.desktopNumber(spaces: spaces, currentSpaceID: 2) == nil)
        #expect(DesktopNumbering.nearestDesktopNumber(spaces: spaces, currentSpaceID: 2) == nil)
        #expect(DesktopNumbering.resolvedNumber(spaces: spaces, currentSpaceID: 2, lastKnown: nil) == nil)
        #expect(DesktopNumbering.desktopNumber(spaces: [], currentSpaceID: 1) == nil)
    }

    @Test("解析多显示器快照并各自独立编号")
    func parsesMultipleDisplaysIndependently() {
        let displays: [[String: Any]] = [
            [
                "Display Identifier": "aaa",
                "Current Space": ["id64": UInt64(3)],
                "Spaces": [
                    ["id64": UInt64(1), "type": NSNumber(value: desktop)],
                    ["id64": UInt64(2), "type": NSNumber(value: fullscreen)],
                    ["id64": UInt64(3), "type": NSNumber(value: desktop)],
                ],
            ],
            [
                "Display Identifier": "bbb",
                "Current Space": ["id64": UInt64(10)],
                "Spaces": [
                    ["id64": UInt64(10), "type": NSNumber(value: desktop)],
                    ["id64": UInt64(11), "type": NSNumber(value: desktop)],
                ],
            ],
        ]
        let snapshots = DisplaySpaces.parse(displays)
        #expect(snapshots.count == 2)
        #expect(snapshots[0].displayID == "AAA")
        #expect(snapshots[0].spaces.count == 3)
        #expect(snapshots[0].spaces[1].isDesktop == false)
        #expect(DesktopNumbering.desktopNumber(spaces: snapshots[0].spaces, currentSpaceID: snapshots[0].currentSpaceID) == 2)
        #expect(DesktopNumbering.desktopNumber(spaces: snapshots[1].spaces, currentSpaceID: snapshots[1].currentSpaceID) == 1)
    }

    @MainActor
    @Test("桌面指示器偏好默认关闭并可持久化")
    func preferencePersists() {
        let suite = "DesktopIndicatorPrefs"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let preferences = AppPreferences(defaults: defaults)
        #expect(preferences.desktopIndicatorEnabled == false)

        preferences.desktopIndicatorEnabled = true
        let reloaded = AppPreferences(defaults: defaults)
        #expect(reloaded.desktopIndicatorEnabled == true)

        defaults.removePersistentDomain(forName: suite)
    }
}
