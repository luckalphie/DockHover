import AppKit
import Testing
@testable import DockHover

@MainActor
@Suite("系统监控标签页保留")
struct MetricsTabRetentionTests {
    @Test("切到网速标签页后隐藏再重新打开面板，仍停留在网速页")
    func reopeningKeepsSelectedNetworkTab() {
        let controller = MetricsPanelController(traffic: NetworkTrafficTracker())
        controller.selectedTab = .network
        #expect(controller.selectedTab == .network)

        controller.show()
        defer { controller.hide() }
        #expect(controller.selectedTab == .network)

        controller.hide()
        controller.show()
        #expect(controller.selectedTab == .network)
    }

    @Test("默认打开仍为内存标签页")
    func defaultSelectedTabIsMemory() {
        let controller = MetricsPanelController(traffic: NetworkTrafficTracker())
        #expect(controller.selectedTab == .memory)
    }
}
