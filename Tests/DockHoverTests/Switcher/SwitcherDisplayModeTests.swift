import Testing
import Foundation
import AppKit
@testable import DockHover

@MainActor
@Test("切换器默认展示方式为缩略图")
func defaultDisplayModeIsPreview() {
    let prefs = AppPreferences(defaults: UserDefaults(suiteName: "SwitcherModeDefault")!)
    #expect(prefs.switcherDisplayMode == .preview)
    #expect(SwitcherDisplayMode(rawValue: "preview") == .preview)
    #expect(SwitcherDisplayMode(rawValue: "bogus") == nil)
}

@MainActor
@Test("列表模式显示全部窗口并按屏幕高度限制面板高度")
func listModeShowsAllItems() {
    let model = SwitcherModel()
    model.displayMode = .list
    model.maxListHeight = 300
    model.pageSize = 2
    model.items = (0..<6).map { i in
        SwitcherWindow(key: .windowNumber(CGWindowID(i + 1)),
                       window: AccessibleWindow(id: UUID(), element: nil, title: "w\(i)", frame: .zero,
                                                windowNumber: CGWindowID(i + 1), isMinimized: false,
                                                canClose: false, canMinimize: false),
                       application: NSRunningApplication(), appName: "App", icon: NSImage(), title: "w\(i)")
    }
    #expect(model.visibleItems.count == 6)
    #expect(model.panelSize.width == model.listWidth)
    #expect(model.panelSize.height <= 300)
    #expect(model.pageCount == 3)
}

@MainActor
@Test("列表模式面板高度按实际行高 45pt 计算，避免底部空白")
func listPanelHeightMatchesContent() {
    let model = SwitcherModel()
    model.displayMode = .list
    model.maxListHeight = 4000
    model.items = (0..<10).map { i in
        SwitcherWindow(key: .windowNumber(CGWindowID(i + 1)),
                       window: AccessibleWindow(id: UUID(), element: nil, title: "w\(i)", frame: .zero,
                                                windowNumber: CGWindowID(i + 1), isMinimized: false,
                                                canClose: false, canMinimize: false),
                       application: NSRunningApplication(), appName: "App", icon: NSImage(), title: "w\(i)")
    }
    // 10 行 × 45pt + 头部 54pt = 504pt
    #expect(model.panelSize.height == CGFloat(10 * 45 + 54))
}

@MainActor
@Test("预览模式只显示当前页并按卡片计算面板尺寸")
func previewModePaginates() {
    let model = SwitcherModel()
    model.displayMode = .preview
    model.pageSize = 2
    model.items = (0..<5).map { i in
        SwitcherWindow(key: .windowNumber(CGWindowID(i + 1)),
                       window: AccessibleWindow(id: UUID(), element: nil, title: "w\(i)", frame: .zero,
                                                windowNumber: CGWindowID(i + 1), isMinimized: false,
                                                canClose: false, canMinimize: false),
                       application: NSRunningApplication(), appName: "App", icon: NSImage(), title: "w\(i)")
    }
    #expect(model.visibleItems.count == 2)
    #expect(model.pageCount == 3)
    #expect(model.panelSize.width > model.listWidth - 100)
}

@MainActor
@Test("切换器范围开关默认关闭并可持久化")
func switcherScopePreferences() {
    let suite = "SwitcherScopePrefs"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    let prefs = AppPreferences(defaults: defaults)
    #expect(!prefs.switcherShowsOtherDisplays)
    #expect(!prefs.switcherShowsOtherDesktops)
    prefs.switcherShowsOtherDisplays = true
    prefs.switcherShowsOtherDesktops = true
    let reloaded = AppPreferences(defaults: defaults)
    #expect(reloaded.switcherShowsOtherDisplays)
    #expect(reloaded.switcherShowsOtherDesktops)
    defaults.removePersistentDomain(forName: suite)
}
