import Testing
import Foundation
@testable import DockHover
@testable import LauncherShared

@MainActor
@Suite("启动器配置桥接")
struct LauncherControllerTests {
    private func makeDefaults() -> UserDefaults {
        let suite = "DockHoverLauncherTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test("启动器默认配置：14 英寸网格与 ⌃⌥Space 快捷键")
    func defaults() {
        let controller = LauncherController(defaults: makeDefaults())
        defer { controller.stop() }
        #expect(controller.gridDisplayMode == .macBook14)
        #expect(controller.shortcut == .controlOptionSpace)
    }

    @Test("启动器配置写入共享偏好并在重建后保留")
    func persistence() {
        let defaults = makeDefaults()
        let controller = LauncherController(defaults: defaults)
        controller.gridDisplayMode = .fullScreen
        controller.shortcut = .disabled
        controller.stop()
        let reloaded = LauncherController(defaults: defaults)
        defer { reloaded.stop() }
        #expect(reloaded.gridDisplayMode == .fullScreen)
        #expect(reloaded.shortcut == .disabled)
    }

    @Test("DockHover 语言映射到启动器界面语言")
    func languageSync() {
        let defaults = makeDefaults()
        let controller = LauncherController(defaults: defaults)
        defer { controller.stop() }
        controller.syncLanguage("zh-CN")
        #expect(defaults.string(forKey: LauncherShared.languageKey) == "zh-Hans")
        controller.syncLanguage("en")
        #expect(defaults.string(forKey: LauncherShared.languageKey) == "en")
        controller.syncLanguage("system")
        #expect(defaults.string(forKey: LauncherShared.languageKey) == "system")
    }

    @Test("非法存储值回退到默认配置")
    func invalidFallback() {
        let defaults = makeDefaults()
        defaults.set("unknown-grid", forKey: LauncherShared.gridDisplayModeKey)
        defaults.set("unknown-shortcut", forKey: LauncherShared.shortcutKey)
        let controller = LauncherController(defaults: defaults)
        defer { controller.stop() }
        #expect(controller.gridDisplayMode == .macBook14)
        #expect(controller.shortcut == .controlOptionSpace)
    }
}
