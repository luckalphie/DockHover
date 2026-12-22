import Testing
@testable import DockHover

@Suite("窗口标题格式化入口")
struct WindowTitleFormatterTests {
    private let formatter = WindowTitleFormatter(rules: [
        .init(bundleIDs: ["com.example.A", "com.example.B"]) { "A:" + $0 },
    ])

    @Test("按 bundle id 应用规则，未注册或为空时原样返回")
    func dispatch() {
        #expect(formatter.displayTitle("x", bundleID: "com.example.A") == "A:x")
        #expect(formatter.displayTitle("x", bundleID: "com.example.B") == "A:x")
        #expect(formatter.displayTitle("x", bundleID: "com.example.C") == "x")
        #expect(formatter.displayTitle("x", bundleID: nil) == "x")
        #expect(formatter.handles(bundleID: "com.example.A"))
        #expect(!formatter.handles(bundleID: "com.example.C"))
        #expect(!formatter.handles(bundleID: nil))
    }

    @Test("同一 bundle id 注册多条规则时先注册的生效")
    func firstRuleWins() {
        let other = WindowTitleFormatter(rules: [
            .init(bundleIDs: ["com.example.A"]) { "first:" + $0 },
            .init(bundleIDs: ["com.example.A"]) { "second:" + $0 },
        ])
        #expect(other.displayTitle("x", bundleID: "com.example.A") == "first:x")
    }
}
