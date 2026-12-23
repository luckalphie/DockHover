import Testing
import Foundation
@testable import DockHover

@Suite("近 1 小时网络流量统计")
struct AppTrafficHistoryTests {
    @Test("多次采样累计到同一分钟桶，忽略 0 增量")
    func accumulatesWithinMinute() {
        let history = AppTrafficHistory()
        history.record(["app": 100], at: 0)
        history.record(["app": 250], at: 30)
        history.record(["app": 0, "other": 50], at: 60)
        let totals = history.totals(at: 90)
        #expect(totals["app"] == 350)
        #expect(totals["other"] == 50)
    }

    @Test("滚动窗口只保留最近 60 分钟")
    func rollsOverSixtyMinutes() {
        let history = AppTrafficHistory()
        history.record(["app": 100], at: 10)
        #expect(history.totals(at: 59 * 60 + 10)["app"] == 100)
        // 第 60 分钟后，第 0 分钟的记录已过期。
        #expect(history.totals(at: 60 * 60 + 10)["app"] == nil)
        history.record(["app": 1], at: 60 * 60 + 10)
        #expect(history.totals(at: 60 * 60 + 10)["app"] == 1)
    }

    @Test("过期 App 会被清理，重置后清空全部历史")
    func prunesExpiredAppsAndResets() {
        let history = AppTrafficHistory()
        history.record(["old": 10, "keep": 5], at: 0)
        history.record(["keep": 7], at: 120 * 60)
        let totals = history.totals(at: 120 * 60)
        #expect(totals["old"] == nil)
        #expect(totals["keep"] == 7)

        history.reset()
        #expect(history.totals(at: 120 * 60).isEmpty)
    }
}
