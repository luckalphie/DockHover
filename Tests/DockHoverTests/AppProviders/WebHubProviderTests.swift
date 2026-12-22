import AppKit
import Testing
@testable import DockHover

@Suite("WebHub 站点窗口归属")
struct WebHubProviderTests {
    @Test("站点标题前缀")
    func titlePrefix() {
        #expect(WebHubProvider.titlePrefix(forName: "Bing") == "Bing - ")
        #expect(WebHubProvider.titlePrefix(forName: "  工作负荷  ") == "工作负荷 - ")
        #expect(WebHubProvider.titlePrefix(forName: "  ") == nil)
        #expect(WebHubProvider.titlePrefix(forName: nil) == nil)
    }

    @Test("非站点应用不处理")
    func ignoresNonRunner() {
        #expect(WebHubProvider().owner(for: .current) == nil)
    }
}
