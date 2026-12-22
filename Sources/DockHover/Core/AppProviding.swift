import AppKit

/// 应用提供者：向注册表提供一项或多项适配能力。
///
/// 各能力协议都继承本协议，注册表据此在编译期拒绝无关类型。
/// 具体应用按需遵循一个或多个能力协议，并自己实现 `static func register(in:)`。
protocol AppProviding: Sendable {}

/// 能提供窗口标题展示规则的能力协议。
protocol WindowTitleProviding: AppProviding {
    func titleRules() -> [WindowTitleFormatter.Rule]
}

/// 把 Dock 图标对应的应用解析为真正窗口归属的能力协议。
/// 返回 nil 表示不处理这个应用，交给下一个提供者。
///
/// 窗口归属用于悬停预览：把宿主进程的窗口归到对应 Dock 图标下并限定范围。
/// 切换器按真实窗口枚举，不需要按 Dock 图标重新归属，因此只消费标题展示规则。
protocol WindowOwnerProviding: AppProviding {
    func owner(for application: NSRunningApplication) -> WindowOwner?
}
