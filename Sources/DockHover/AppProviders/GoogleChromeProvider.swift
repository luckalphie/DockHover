import Foundation

/// Google Chrome 各发行渠道的窗口标题规则。
struct GoogleChromeProvider: WindowTitleProviding {
    /// 各渠道的 bundle id 与窗口标题里出现的产品名。
    static let variants: [(bundleID: String, productName: String)] = [
        ("com.google.Chrome", "Google Chrome"),
        ("com.google.Chrome.canary", "Google Chrome Canary"),
        ("com.google.Chrome.beta", "Google Chrome Beta"),
        ("com.google.Chrome.dev", "Google Chrome Dev"),
    ]

    /// 把本提供者注册到注册表（由应用启动处调用）。
    static func register(in registry: AppProviderRegistry) {
        registry.register(GoogleChromeProvider())
    }

    func titleRules() -> [WindowTitleFormatter.Rule] {
        Self.variants.map { variant in
            let title = ChromiumProfileTitleRule(productName: variant.productName)
            return WindowTitleFormatter.Rule(bundleIDs: [variant.bundleID]) { title.display($0) }
        }
    }
}
