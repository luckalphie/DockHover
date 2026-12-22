import AppKit
import Testing
@testable import DockHover

@Suite("WebHub 站点窗口归属")
struct WebHubWindowResolverTests {
    @Test("站点标题前缀")
    func titlePrefix() {
        #expect(WebHubWindowResolver.titlePrefix(forName: "Bing") == "Bing - ")
        #expect(WebHubWindowResolver.titlePrefix(forName: "  工作负荷  ") == "工作负荷 - ")
        #expect(WebHubWindowResolver.titlePrefix(forName: "  ") == nil)
        #expect(WebHubWindowResolver.titlePrefix(forName: nil) == nil)
    }

    @Test("非站点应用不处理")
    func ignoresNonRunner() {
        #expect(WebHubWindowResolver().owner(for: .current) == nil)
    }
}
