import Testing
@testable import DockHover

@Suite("Chromium 系浏览器窗口标题")
struct ChromiumProfileTitleRuleTests {
    private let chrome = "com.google.Chrome"
    private let registry: AppProviderRegistry = {
        let registry = AppProviderRegistry()
        GoogleChromeProvider.register(in: registry)
        return registry
    }()

    private func display(_ raw: String, bundleID: String?) -> String {
        registry.displayTitle(raw, bundleID: bundleID)
    }

    @Test("多资料时显示为 资料名 - 网页标题")
    func profileTitle() {
        #expect(display("房源列表 - Google Chrome - beta", bundleID: chrome) == "beta - 房源列表")
        #expect(display("巧房 DMS - 公司分区管理 - Google Chrome - jedi4", bundleID: chrome)
                == "jedi4 - 巧房 DMS - 公司分区管理")
    }

    @Test("没有资料名时只显示网页标题")
    func noProfile() {
        #expect(display("新标签页 - Google Chrome", bundleID: chrome) == "新标签页")
    }

    @Test("资料名含分隔符时仍能完整提取")
    func profileWithDashes() {
        #expect(display("首页 - Google Chrome - My Profile - 1", bundleID: chrome)
                == "My Profile - 1 - 首页")
    }

    @Test("网页标题含 Google Chrome 字样时取最后一个分隔符")
    func pageTitleWithMarker() {
        #expect(display("foo - Google Chrome - bar - Google Chrome - test58", bundleID: chrome)
                == "test58 - foo - Google Chrome - bar")
    }

    @Test("未注册的应用保持原样")
    func unsupported() {
        #expect(display("未命名 - TextEdit", bundleID: "com.apple.TextEdit") == "未命名 - TextEdit")
        #expect(display("foo - Google Chrome - bar", bundleID: nil) == "foo - Google Chrome - bar")
    }

    @Test("Chrome 各渠道按各自产品名处理")
    func chromeVariants() {
        #expect(display("首页 - Google Chrome Canary - Dev", bundleID: "com.google.Chrome.canary")
                == "Dev - 首页")
        #expect(registry.displayTitle("首页 - Google Chrome Beta - Dev", bundleID: "com.google.Chrome.beta") == "Dev - 首页")
        #expect(registry.displayTitle("首页 - Microsoft Edge", bundleID: "com.microsoft.edgemac") == "首页 - Microsoft Edge")
        #expect(GoogleChromeProvider.variants.first { $0.bundleID == "com.google.Chrome.dev" }?.productName == "Google Chrome Dev")
    }

    @Test("规则本身可独立解析出网页标题与资料名")
    func parse() {
        let rule = ChromiumProfileTitleRule(productName: "Example Browser")
        #expect(rule.parse("文档 - Example Browser - 工作")
                == ChromiumProfileTitleRule.Parts(pageTitle: "文档", profileName: "工作"))
        #expect(rule.parse("文档 - Example Browser")
                == ChromiumProfileTitleRule.Parts(pageTitle: "文档", profileName: nil))
        #expect(rule.parse("无关标题") == nil)
        #expect(rule.parse(" - Example Browser - ") == nil)
        #expect(rule.display("无关标题") == "无关标题")
    }
}
