import Testing
import Foundation
@testable import DockHover

@MainActor
@Suite("剪贴板配置")
struct ClipboardOptionsTests {
    private func makeDefaults() -> UserDefaults {
        let suite = "DockHoverTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test("默认配置：100KB、100 条历史、50 条收藏、10 张图片、无忽略应用")
    func defaults() {
        let options = ClipboardOptions(defaults: makeDefaults())
        #expect(options.maxItemLength == 100_000)
        #expect(options.maxHistoryItems == 100)
        #expect(options.maxFavoriteItems == 50)
        #expect(options.maxImageItems == 10)
        #expect(options.ignoredBundleIDs.isEmpty)
    }

    @Test("配置写入 UserDefaults 并在重建后保留")
    func persistence() {
        let defaults = makeDefaults()
        let options = ClipboardOptions(defaults: defaults)
        options.maxItemLength = 1_000_000
        options.maxHistoryItems = 200
        options.maxFavoriteItems = 100
        options.maxImageItems = 20
        options.ignoredBundleIDs = ["com.example.app"]
        let reloaded = ClipboardOptions(defaults: defaults)
        #expect(reloaded.maxItemLength == 1_000_000)
        #expect(reloaded.maxHistoryItems == 200)
        #expect(reloaded.maxFavoriteItems == 100)
        #expect(reloaded.maxImageItems == 20)
        #expect(reloaded.ignoredBundleIDs == ["com.example.app"])
    }

    @Test("非法存储值回退到默认值")
    func invalidFallback() {
        let defaults = makeDefaults()
        defaults.set(123, forKey: "clipboardMaxItemLength")
        defaults.set(9999, forKey: "clipboardMaxHistoryItems")
        defaults.set(1, forKey: "clipboardMaxFavoriteItems")
        defaults.set(999, forKey: "clipboardMaxImageItems")
        let options = ClipboardOptions(defaults: defaults)
        #expect(options.maxItemLength == 100_000)
        #expect(options.maxHistoryItems == 100)
        #expect(options.maxFavoriteItems == 50)
        #expect(options.maxImageItems == 10)
    }
}
