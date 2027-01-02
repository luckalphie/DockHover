import Testing
import Foundation
@testable import DockHover

@Suite("快速粘贴")
struct ClipboardQuickPasteTests {
    @MainActor
    private static func makeController() -> (ClipboardQuickPasteController, ClipboardController) {
        let defaults = UserDefaults(suiteName: "DockHoverQuickPasteTests")!
        defaults.removePersistentDomain(forName: "DockHoverQuickPasteTests")
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockHoverQuickPasteTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let clipboard = ClipboardController(preferences: AppPreferences(defaults: defaults),
                                            supportDirectory: root)
        return (ClipboardQuickPasteController(preferences: AppPreferences(defaults: defaults), clipboard: clipboard), clipboard)
    }

    @MainActor
    @Test("面板列表：收藏在前、历史在后，按文本去重")
    func entriesCombineAndDedup() {
        let (quick, clipboard) = Self.makeController()
        clipboard.items = [ClipboardItem(text: "hello"), ClipboardItem(text: "world")]
        clipboard.pinned = [ClipboardItem(text: "pinned"), ClipboardItem(text: "world")]
        #expect(quick.entries.map(\.text) == ["pinned", "world", "hello"])
    }

    @MainActor
    @Test("过滤：匹配正文与备注，大小写不敏感")
    func entriesFilter() {
        let (quick, clipboard) = Self.makeController()
        clipboard.items = [ClipboardItem(text: "Hello"), ClipboardItem(text: "world")]
        clipboard.pinned = [ClipboardItem(text: "pinned", note: "标记")]
        quick.query = "hel"
        #expect(quick.entries.map(\.text) == ["Hello"])
        quick.query = "标记"
        #expect(quick.entries.map(\.text) == ["pinned"])
        quick.query = ""
        #expect(quick.entries.count == 3)
    }

    @MainActor
    @Test("选中移动：夹在可见范围内，空列表归零")
    func selectionClamp() {
        let (quick, clipboard) = Self.makeController()
        clipboard.items = [ClipboardItem(text: "a"), ClipboardItem(text: "b")]
        quick.moveSelection(1)
        #expect(quick.selectedIndex == 1)
        quick.moveSelection(1)
        #expect(quick.selectedIndex == 1)
        quick.moveSelection(-5)
        #expect(quick.selectedIndex == 0)
        clipboard.items = []
        quick.moveSelection(1)
        #expect(quick.selectedIndex == 0)
    }

    private static let panelSize = NSSize(width: 340, height: 200)
    private static let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)

    @Test("面板定位：聚焦输入框时贴在下方，水平对齐左缘")
    func frameFollowsAnchor() {
        let anchor = NSRect(x: 500, y: 400, width: 300, height: 30) // 输入框，Cocoa 全局坐标
        let frame = ClipboardQuickLayout.panelFrame(anchor: anchor, mouse: .zero,
                                                    visibleFrame: Self.screen, size: Self.panelSize)
        #expect(frame.minX == 500)
        #expect(abs(frame.maxY - (anchor.minY - ClipboardQuickLayout.anchorGap)) < 0.5)
    }

    @Test("面板定位：屏幕下方放不下时翻到输入框上方")
    func frameFlipsAboveAnchorNearBottom() {
        let anchor = NSRect(x: 100, y: 60, width: 300, height: 30) // 贴近屏幕底部
        let frame = ClipboardQuickLayout.panelFrame(anchor: anchor, mouse: .zero,
                                                    visibleFrame: Self.screen, size: Self.panelSize)
        #expect(frame.minY == anchor.maxY + ClipboardQuickLayout.anchorGap)
    }

    @Test("面板定位：无锚点时出现在鼠标右下，越界一律夹回屏幕")
    func frameFallbackAndClamp() {
        let fallback = ClipboardQuickLayout.panelFrame(anchor: nil, mouse: CGPoint(x: 600, y: 500),
                                                       visibleFrame: Self.screen, size: Self.panelSize)
        #expect(fallback.minX == 616)
        #expect(abs(fallback.maxY - (500 - 16)) < 0.5)
        // 鼠标在屏幕边缘外：x、y 都夹回可见区域。
        let clamped = ClipboardQuickLayout.panelFrame(anchor: nil, mouse: CGPoint(x: 5000, y: -5000),
                                                      visibleFrame: Self.screen, size: Self.panelSize)
        #expect(clamped.maxX <= Self.screen.maxX - ClipboardQuickLayout.screenMargin)
        #expect(clamped.minY >= Self.screen.minY + ClipboardQuickLayout.screenMargin)
        // 锚点在屏幕右边缘：面板左缘对齐锚点后被夹回。
        let rightAnchor = NSRect(x: 1400, y: 400, width: 300, height: 30)
        let right = ClipboardQuickLayout.panelFrame(anchor: rightAnchor, mouse: .zero,
                                                    visibleFrame: Self.screen, size: Self.panelSize)
        #expect(right.maxX <= Self.screen.maxX - ClipboardQuickLayout.screenMargin)
    }
}
