import AppKit
import Testing
@testable import DockHover

@Suite("应用提供者注册表")
struct AppProviderRegistryTests {
    private struct FakeTitleProvider: WindowTitleProviding {
        let prefix: String
        func titleRules() -> [WindowTitleFormatter.Rule] {
            [.init(bundleIDs: ["com.example.fake"]) { self.prefix + $0 }]
        }
    }

    private struct FakeOwnerProvider: WindowOwnerProviding {
        func owner(for application: NSRunningApplication) -> WindowOwner? {
            WindowOwner(application: application) { $0.title.hasPrefix("owned:") }
        }
    }

    private struct BothProvider: WindowTitleProviding, WindowOwnerProviding {
        func titleRules() -> [WindowTitleFormatter.Rule] {
            [.init(bundleIDs: ["com.example.both"]) { "both:" + $0 }]
        }
        func owner(for application: NSRunningApplication) -> WindowOwner? {
            WindowOwner(application: application) { $0.title.hasPrefix("both:") }
        }
    }

    private struct UnrelatedProvider {}

    @Test("注册标题提供者后生效，注销后恢复原样")
    func titleRegistration() {
        let registry = AppProviderRegistry()
        let before = registry.version
        let registration = registry.register(FakeTitleProvider(prefix: "fake:"))
        #expect(registration != nil)
        #expect(registry.version == before + 1)
        #expect(registry.displayTitle("标题", bundleID: "com.example.fake") == "fake:标题")
        #expect(registry.handlesTitle(bundleID: "com.example.fake"))
        #expect(registry.displayTitle("标题", bundleID: "com.example.other") == "标题")

        registry.unregister(registration!)
        #expect(registry.displayTitle("标题", bundleID: "com.example.fake") == "标题")
        #expect(!registry.handlesTitle(bundleID: "com.example.fake"))
        #expect(registry.version == before + 2)
    }

    @Test("注册归属提供者后按责任链解析，未命中仍归应用自身")
    func ownerRegistration() {
        let registry = AppProviderRegistry()
        let application = NSRunningApplication.current
        let fallback = registry.owner(for: application)
        #expect(fallback.application.processIdentifier == application.processIdentifier)
        #expect(fallback.includes(makeWindow("任意")))

        let registration = registry.register(FakeOwnerProvider())
        let owner = registry.owner(for: application)
        #expect(owner.includes(makeWindow("owned:窗口")))
        #expect(!owner.includes(makeWindow("other:窗口")))

        registry.unregister(registration!)
        #expect(registry.owner(for: application).includes(makeWindow("any")))
    }

    @Test("一个提供者可同时提供多种能力，注销时一并移除")
    func multiCapabilityProvider() {
        let registry = AppProviderRegistry()
        let registration = registry.register(BothProvider())!
        #expect(registry.displayTitle("x", bundleID: "com.example.both") == "both:x")
        #expect(registry.owner(for: .current).includes(makeWindow("both:window")))

        registry.unregister(registration)
        #expect(registry.displayTitle("x", bundleID: "com.example.both") == "x")
        #expect(registry.owner(for: .current).includes(makeWindow("both:window")))
    }

    @Test("不符合任何能力协议的对象不会被注册")
    func ignoresUnrelatedProvider() {
        let registry = AppProviderRegistry()
        let before = registry.version
        #expect(registry.register(UnrelatedProvider()) == nil)
        #expect(registry.version == before)
        #expect(registry.titleRules.isEmpty)
    }

    @Test("内置提供者通过各自入口注册")
    func builtInRegistration() {
        let registry = AppProviderRegistry()
        GoogleChromeProvider.register(in: registry)
        WebHubProvider.register(in: registry)
        #expect(registry.displayTitle("页面 - Google Chrome - work", bundleID: "com.google.Chrome") == "work - 页面")
        // WebHub 非 runner 时不会命中，回退应用自身。
        let owner = registry.owner(for: .current)
        #expect(owner.application.processIdentifier == NSRunningApplication.current.processIdentifier)
    }

    private func makeWindow(_ title: String) -> AccessibleWindow {
        AccessibleWindow(id: UUID(), element: nil, title: title, frame: .zero,
                         windowNumber: nil, isMinimized: false, canClose: true, canMinimize: true)
    }
}
