import AppKit
import Testing
@testable import DockHover

@Suite("更新说明语言筛选")
struct ReleaseNotesLocalizerTests {
    private func notes(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)])
    }

    @Test("按当前语言只返回对应段落并保留属性")
    func filtersByLanguage() throws {
        let source = notes("【English】\n\n## What's Changed\n\n- English line\n\n【简体中文】\n\n## 更新内容\n\n- 中文条目\n")

        let english = try #require(ReleaseNotesLocalizer.localized(source, chinese: false))
        #expect(english.string.trimmingCharacters(in: .whitespacesAndNewlines) == "## What's Changed\n\n- English line")
        #expect(!english.string.contains("中文条目"))
        #expect(!english.string.contains("【English】"))
        #expect(english.attribute(.font, at: 0, effectiveRange: nil) as? NSFont == NSFont.systemFont(ofSize: 12))

        let chinese = try #require(ReleaseNotesLocalizer.localized(source, chinese: true))
        #expect(chinese.string.trimmingCharacters(in: .whitespacesAndNewlines) == "## 更新内容\n\n- 中文条目")
        #expect(!chinese.string.contains("English line"))
        #expect(!chinese.string.contains("【简体中文】"))
    }

    @Test("只有一种语言时回退到已有段落")
    func fallsBackWhenLanguageMissing() throws {
        let onlyEnglish = notes("【English】\n\n- English only\n")
        let chinese = try #require(ReleaseNotesLocalizer.localized(onlyEnglish, chinese: true))
        #expect(chinese.string.trimmingCharacters(in: .whitespacesAndNewlines) == "- English only")

        let onlyChinese = notes("【简体中文】\n\n- 仅中文\n")
        let english = try #require(ReleaseNotesLocalizer.localized(onlyChinese, chinese: false))
        #expect(english.string.trimmingCharacters(in: .whitespacesAndNewlines) == "- 仅中文")
    }

    @Test("没有语言标记时返回 nil，由调用方沿用整段原文")
    func returnsNilWithoutMarkers() {
        let plain = notes("- A plain changelog item")
        #expect(ReleaseNotesLocalizer.localized(plain, chinese: true) == nil)
        #expect(ReleaseNotesLocalizer.localized(plain, chinese: false) == nil)
    }

    @MainActor
    @Test("更新检查器暴露 Sparkle 更新说明代理选择器")
    func updateCheckerExposesReleaseNotesSelector() {
        let selector = NSSelectorFromString("standardUserDriverWillShowReleaseNotesText:forUpdate:withBundleDisplayVersion:bundleVersion:")
        #expect(UpdateChecker().responds(to: selector))
    }
}
