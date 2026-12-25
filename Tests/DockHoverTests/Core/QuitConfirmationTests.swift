import AppKit
import Testing
@testable import DockHover

@MainActor
@Suite("退出确认弹窗")
struct QuitConfirmationTests {
    @Test("确认框包含退出与取消两个按钮，回车确认退出、Esc 取消，中英文文案均已配置")
    func quitAlertButtonsAndLocalization() {
        let original = DockHoverLanguage.preference
        defer { DockHoverLanguage.preference = original }

        for language in ["en", "zh-CN"] {
            DockHoverLanguage.preference = language
            let alert = AppDelegate.makeQuitConfirmationAlert()
            #expect(alert.alertStyle == .warning)
            #expect(alert.buttons.count == 2)
            #expect(alert.messageText == DockHoverLanguage.text("Quit DockHover?"))
            #expect(!alert.messageText.isEmpty)
            #expect(alert.informativeText == DockHoverLanguage.text("This will close DockHover and all pinned image windows."))
            #expect(!alert.informativeText.isEmpty)
            #expect(alert.buttons[0].title == DockHoverLanguage.text("Quit"))
            #expect(alert.buttons[0].keyEquivalent == "\r")
            #expect(alert.buttons[1].title == DockHoverLanguage.text("Cancel"))
            #expect(alert.buttons[1].keyEquivalent == "\u{1b}")
            #expect(alert.window.initialFirstResponder === alert.buttons[0])
        }

        DockHoverLanguage.preference = "zh-CN"
        #expect(DockHoverLanguage.text("Quit DockHover?") == "退出 DockHover？")
        DockHoverLanguage.preference = "en"
        #expect(DockHoverLanguage.text("Quit DockHover?") == "Quit DockHover?")
    }
}
