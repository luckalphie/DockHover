import Testing
import Foundation
import AppKit
@testable import DockHover

@MainActor
@Test("外观默认跟随系统并可持久化")
func appearancePreferencePersists() {
    let suite = "AppAppearancePrefs"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    let prefs = AppPreferences(defaults: defaults)
    #expect(prefs.appearance == .system)

    prefs.appearance = .dark
    let reloaded = AppPreferences(defaults: defaults)
    #expect(reloaded.appearance == .dark)
    #expect(AppAppearance(rawValue: "light") == .light)
    #expect(AppAppearance(rawValue: "bogus") == nil)

    // 还原系统外观，避免影响后续测试与本机显示。
    prefs.appearance = .system
    defaults.removePersistentDomain(forName: suite)
}

@MainActor
@Test("切换语言后文案即时变化无需重启")
func languageSwitchUpdatesTextImmediately() {
    let original = DockHoverLanguage.preference
    defer { DockHoverLanguage.preference = original }

    DockHoverLanguage.preference = "en"
    #expect(DockHoverLanguage.isChinese == false)
    #expect(DockHoverLanguage.text("Window Preview") == "Window Preview")

    DockHoverLanguage.preference = "zh-CN"
    #expect(DockHoverLanguage.isChinese == true)
    #expect(DockHoverLanguage.text("Window Preview") == "窗口预览")
    #expect(DockHoverLanguage.text("Appearance") == "外观")
}
