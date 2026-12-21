import Testing
@testable import DockHover

@Suite("Chrome 窗口标题格式化")
struct ChromeWindowTitleTests {
    private let chrome = "com.google.Chrome"

    @Test("多资料时显示为 资料名 - 网页标题")
    func profileTitle() {
        #expect(ChromeWindowTitle.display("房源列表 - Google Chrome - beta", bundleID: chrome) == "beta - 房源列表")
        #expect(ChromeWindowTitle.display("巧房 DMS - 公司分区管理 - Google Chrome - jedi4", bundleID: chrome)
                == "jedi4 - 巧房 DMS - 公司分区管理")
    }

    @Test("没有资料名时只显示网页标题")
    func noProfile() {
        #expect(ChromeWindowTitle.display("新标签页 - Google Chrome", bundleID: chrome) == "新标签页")
    }

    @Test("资料名含分隔符时仍能完整提取")
    func profileWithDashes() {
        #expect(ChromeWindowTitle.display("首页 - Google Chrome - My Profile - 1", bundleID: chrome)
                == "My Profile - 1 - 首页")
    }

    @Test("网页标题含 Google Chrome 字样时取最后一个分隔符")
    func pageTitleWithMarker() {
        #expect(ChromeWindowTitle.display("foo - Google Chrome - bar - Google Chrome - test58", bundleID: chrome)
                == "test58 - foo - Google Chrome - bar")
    }

    @Test("非 Chrome 应用保持原样")
    func nonChrome() {
        #expect(ChromeWindowTitle.display("未命名 - TextEdit", bundleID: "com.apple.TextEdit") == "未命名 - TextEdit")
        #expect(ChromeWindowTitle.display("foo - Google Chrome - bar", bundleID: nil) == "foo - Google Chrome - bar")
    }

    @Test("Chrome 系变体同样处理")
    func chromeVariants() {
        #expect(ChromeWindowTitle.display("首页 - Google Chrome Canary - Dev", bundleID: "com.google.Chrome.canary")
                == "Dev - 首页")
        #expect(ChromeWindowTitle.isChrome("com.google.Chrome.beta"))
        #expect(!ChromeWindowTitle.isChrome("com.microsoft.edgemac"))
    }
}
