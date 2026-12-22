import Foundation

/// 应用启动时的提供者装配点：只负责创建注册表并调用各提供者自己的注册入口。
enum AppProviderComposition {
    static func makeRegistry() -> AppProviderRegistry {
        let registry = AppProviderRegistry()
        GoogleChromeProvider.register(in: registry)
        WebHubProvider.register(in: registry)
        return registry
    }
}
