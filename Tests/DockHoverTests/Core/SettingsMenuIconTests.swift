import Testing
@testable import DockHover

@MainActor
@Suite("设置页图标")
struct SettingsMenuIconTests {
    @Test("窗口预览设置页图标与主菜单栏图标保持一致，窗口切换器使用叠窗口图标")
    func featureSymbolsMatchMenuBarAndSwitcher() {
        #expect(DockHoverSymbol.menuBar == "dock.rectangle")
        #expect(SettingsView.tabs.first(where: { $0.section == .preview })?.symbol == DockHoverSymbol.menuBar)
        #expect(SettingsView.tabs.first(where: { $0.section == .switcher })?.symbol == "macwindow.on.rectangle")
    }
}
