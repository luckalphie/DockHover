import Testing
import CoreGraphics
import Foundation
@testable import DockHover

@Suite("全屏让位判断")
struct ScreenSharingGuardTests {
    private let display = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test("AXFullScreen 为 true 时让位给系统")
    func nativeFullscreenYields() {
        #expect(ScreenSharingGuard.isFullscreen(
            fullScreenFlag: NSNumber(value: true), frame: nil, displayBounds: nil))
    }

    @Test("AXFullScreen 明确为 false 但窗口铺满屏幕（远程桌面伪全屏）仍需让位")
    func remoteDesktopPseudoFullscreenYields() {
        #expect(ScreenSharingGuard.isFullscreen(
            fullScreenFlag: NSNumber(value: false), frame: display, displayBounds: display))
    }

    @Test("未提供 AXFullScreen 时，铺满屏幕的窗口让位给系统")
    func borderlessFullscreenYields() {
        #expect(ScreenSharingGuard.isFullscreen(
            fullScreenFlag: nil, frame: display, displayBounds: display))
    }

    @Test("容差内的铺满仍视为全屏")
    func toleranceWithinLimitYields() {
        let frame = CGRect(x: 6, y: 5, width: 1436, height: 894)
        #expect(ScreenSharingGuard.isFullscreen(
            fullScreenFlag: nil, frame: frame, displayBounds: display))
    }

    @Test("超出容差的非全屏窗口不让位")
    func nonFullscreenWindowDoesNotYield() {
        let frame = CGRect(x: 0, y: 25, width: 1440, height: 875)
        #expect(!ScreenSharingGuard.isFullscreen(
            fullScreenFlag: nil, frame: frame, displayBounds: display))
    }

    @Test("缺少 frame 或显示器信息时不让位")
    func missingGeometryDoesNotYield() {
        #expect(!ScreenSharingGuard.isFullscreen(
            fullScreenFlag: nil, frame: display, displayBounds: nil))
        #expect(!ScreenSharingGuard.isFullscreen(
            fullScreenFlag: nil, frame: nil, displayBounds: display))
    }
}
