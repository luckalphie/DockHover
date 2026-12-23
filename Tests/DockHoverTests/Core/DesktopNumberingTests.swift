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

    @Test("菜单按系统顺序混排普通桌面与全屏 App，全屏条目不编号")
    func indicatorMenuEntriesIncludeFullscreenUnnumbered() {
        let snapshot = DisplaySpaceSnapshot(displayID: "AAA", spaces: [
            space(1, desktop), space(2, fullscreen), space(3, desktop), space(4, fullscreen),
        ], currentSpaceID: 3)
        #expect(DesktopIndicatorMenu.entries(for: snapshot) == [
            .desktop(number: 1, spaceID: 1),
            .fullScreen(spaceID: 2),
            .desktop(number: 2, spaceID: 3),
            .fullScreen(spaceID: 4),
        ])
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
    @Test("桌面指示器偏好默认菜单栏展示并可持久化")
    func preferencePersists() {
        let suite = "DesktopIndicatorPrefs"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let preferences = AppPreferences(defaults: defaults)
        #expect(preferences.desktopIndicatorEnabled == false)
        #expect(preferences.desktopIndicatorMenuBar == true)
        #expect(preferences.desktopIndicatorCornerBadge == false)

        preferences.desktopIndicatorEnabled = true
        preferences.desktopIndicatorMenuBar = false
        preferences.desktopIndicatorCornerBadge = true
        let reloaded = AppPreferences(defaults: defaults)
        #expect(reloaded.desktopIndicatorEnabled == true)
        #expect(reloaded.desktopIndicatorMenuBar == false)
        #expect(reloaded.desktopIndicatorCornerBadge == true)

        defaults.removePersistentDomain(forName: suite)
    }

    @Test("右下角编号角标固定在可见区域的右下角")
    func cornerBadgeFrame() {
        let badgeSize = CGSize(width: 34, height: 34)
        let main = DesktopIndicatorGeometry.cornerFrame(
            badgeSize: badgeSize,
            visibleFrame: CGRect(x: 0, y: 63, width: 1440, height: 1346),
            screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 1440)
        )
        // 底部 Dock 高 63pt，角标与 Dock 条带垂直居中对齐，右侧保持 18pt 边距。
        #expect(main == CGRect(x: 1388, y: 14.5, width: 34, height: 34))

        // 副屏可能位于主屏左上方并带负坐标；没有底部 Dock 时贴住可见区域右下角。
        let secondary = DesktopIndicatorGeometry.cornerFrame(
            badgeSize: badgeSize,
            visibleFrame: CGRect(x: -1470, y: 251, width: 1470, height: 924),
            screenFrame: CGRect(x: -1470, y: 251, width: 1470, height: 956)
        )
        #expect(secondary == CGRect(x: -52, y: 269, width: 34, height: 34))

        let dockOnSecondary = DesktopIndicatorGeometry.cornerFrame(
            badgeSize: badgeSize,
            visibleFrame: CGRect(x: -1920, y: -137, width: 1920, height: 1017),
            screenFrame: CGRect(x: -1920, y: -200, width: 1920, height: 1080)
        )
        #expect(dockOnSecondary == CGRect(x: -52, y: -185.5, width: 34, height: 34))
    }

    @Test("全屏 App 或自动隐藏 Dock 时不显示右下角角标")
    func cornerBadgeVisibility() {
        #expect(DesktopIndicatorVisibility.showsCornerBadge(isDesktopSpace: true, dockAutoHides: false))
        #expect(!DesktopIndicatorVisibility.showsCornerBadge(isDesktopSpace: false, dockAutoHides: false))
        #expect(!DesktopIndicatorVisibility.showsCornerBadge(isDesktopSpace: true, dockAutoHides: true))
        #expect(!DesktopIndicatorVisibility.showsCornerBadge(isDesktopSpace: false, dockAutoHides: true))
    }

    @Test("右下角角标位于桌面图标和普通窗口之下")
    func cornerBadgeWindowLevel() {
        let level = DesktopIndicatorGeometry.cornerWindowLevel.rawValue
        #expect(level == Int(CGWindowLevelForKey(.desktopWindow)))
        #expect(level < Int(CGWindowLevelForKey(.desktopIconWindow)))
        #expect(level < NSWindow.Level.normal.rawValue)
    }

    @MainActor
    @Test("右下角编号图像为70%透明黑底白字黑描边位图并保持最小尺寸")
    func cornerBadgeImageSize() {
        let renderer = DesktopBadgeRenderer()
        let singleDigit = renderer.cornerImage(for: 1)
        #expect(singleDigit.size.width >= 34)
        #expect(singleDigit.size.height >= 34)
        let representations = singleDigit.representations.compactMap { $0 as? NSBitmapImageRep }
        #expect(representations.count == 2)
        #expect(representations.allSatisfy { $0.size == singleDigit.size })
        let twoX = representations.first { $0.pixelsWide == Int(ceil(singleDigit.size.width * 2)) }
        #expect(twoX?.pixelsHigh == Int(ceil(singleDigit.size.height * 2)))
        if let twoX {
            let center = twoX.colorAt(x: twoX.pixelsWide / 2, y: twoX.pixelsHigh / 2)
            #expect((center?.alphaComponent ?? 0) > 0.5)
            let background = twoX.colorAt(x: 10, y: twoX.pixelsHigh / 2)
            #expect(abs((background?.alphaComponent ?? 0) - 0.3) < 0.02)
            #expect((background?.redComponent ?? 1) < 0.1)
            #expect((background?.greenComponent ?? 1) < 0.1)
            #expect((background?.blueComponent ?? 1) < 0.1)

            var hasWhiteText = false
            var hasOpaqueWhiteText = false
            var hasBlackStroke = false
            for y in 0..<twoX.pixelsHigh {
                for x in 0..<twoX.pixelsWide {
                    guard let color = twoX.colorAt(x: x, y: y), color.alphaComponent > 0.5 else { continue }
                    if color.redComponent > 0.85, color.greenComponent > 0.85, color.blueComponent > 0.85 {
                        hasWhiteText = true
                        if color.alphaComponent > 0.95 { hasOpaqueWhiteText = true }
                    }
                    if color.alphaComponent > 0.95, color.redComponent < 0.1,
                       color.greenComponent < 0.1, color.blueComponent < 0.1 {
                        hasBlackStroke = true
                    }
                }
            }
            #expect(hasWhiteText)
            #expect(hasOpaqueWhiteText)
            #expect(hasBlackStroke)
        } else {
            Issue.record("Missing 2x badge representation")
        }
        #expect(renderer.cornerImage(for: 12345).size.width > singleDigit.size.width)
        #expect(renderer.cornerImage(for: 1) === singleDigit)

        // 菜单栏图标保持不透明高对比样式，只让桌面角标变淡。
        let menuBar = renderer.menuBarImage(for: 1)
        let menuBarTwoX = menuBar.representations.compactMap { $0 as? NSBitmapImageRep }
            .first { $0.pixelsWide == Int(ceil(menuBar.size.width * 2)) }
        let menuBarBackground = menuBarTwoX?.colorAt(x: 6, y: (menuBarTwoX?.pixelsHigh ?? 2) / 2)
        #expect((menuBarBackground?.alphaComponent ?? 0) > 0.95)
    }

    @MainActor
    @Test("编号图标按桌面数量提前渲染并复用缓存")
    func prewarmsBadgeImages() {
        let renderer = DesktopBadgeRenderer()
        renderer.prewarm(maxDesktopCount: 3)
        #expect(renderer.cachedImageCount == 6)
        let first = renderer.cornerImage(for: 2)
        #expect(renderer.cornerImage(for: 2) === first)
        #expect(renderer.cachedImageCount == 6)

        renderer.prewarm(maxDesktopCount: 1)
        #expect(renderer.cachedImageCount == 2)
        renderer.invalidate()
        #expect(renderer.cachedImageCount == 0)
    }

    @Test("解析系统自动重排空间开关，缺省视为开启")
    func autoRearrangePreferenceParsing() {
        #expect(DesktopOrderPreference.autoRearranges(rawValue: nil) == true)
        #expect(DesktopOrderPreference.autoRearranges(rawValue: NSNumber(value: true)) == true)
        #expect(DesktopOrderPreference.autoRearranges(rawValue: NSNumber(value: false)) == false)
        #expect(DesktopOrderPreference.autoRearranges(rawValue: NSNumber(value: 0)) == false)
        #expect(DesktopOrderPreference.autoRearranges(rawValue: NSNumber(value: 1)) == true)
        #expect(DesktopOrderPreference.autoRearranges(rawValue: "0") == false)
        #expect(DesktopOrderPreference.autoRearranges(rawValue: "YES") == true)
        #expect(DesktopOrderPreference.systemSettingsURL == "x-apple.systempreferences:com.apple.Desktop-Settings.extension")
    }
}
