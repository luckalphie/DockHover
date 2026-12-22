import AppKit

/// 窗口的真实归属。
///
/// Dock 图标对应的应用通常就是窗口的创建者；但有些应用把窗口放在宿主进程里，
/// Dock 图标只是身份外壳。此时用 `scope` 区分同一宿主下属于该图标的窗口。
/// `scope` 为 nil 表示该应用的全部窗口都归它。
struct WindowOwner {
    let application: NSRunningApplication
    private let scope: (@Sendable (AccessibleWindow) -> Bool)?

    init(application: NSRunningApplication, scope: (@Sendable (AccessibleWindow) -> Bool)? = nil) {
        self.application = application
        self.scope = scope
    }

    func includes(_ window: AccessibleWindow) -> Bool {
        scope?(window) ?? true
    }
}

/// 窗口归属解析入口：逐个尝试已注册的提供者，没有命中时窗口归属于应用本身。
struct WindowOwnerResolver: Sendable {
    private let resolvers: [any WindowOwnerProviding]

    init(resolvers: [any WindowOwnerProviding] = []) {
        self.resolvers = resolvers
    }

    func owner(for application: NSRunningApplication) -> WindowOwner {
        for resolver in resolvers {
            if let owner = resolver.owner(for: application) { return owner }
        }
        return WindowOwner(application: application)
    }
}
