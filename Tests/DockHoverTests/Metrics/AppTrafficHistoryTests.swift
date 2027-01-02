import os
import Testing
import Foundation
@testable import DockHover

@Suite("近 1 小时网络流量统计")
struct AppTrafficHistoryTests {
    @Test("无效网速行保留各进程独立的有效计数和时间")
    func invalidNetworkRow() throws {
        let sampler = PerAppNetworkSampler()
        func poll(_ first: String, _ second: Int, at time: Double) -> PerAppNetworkSampler.PollResult? {
            sampler.consume(PerAppNetworkSampler.parseSnapshot("t,A.1,\(first),0,\nt,B.2,\(second),0,"), now: time)
        }
        #expect(poll("1000000", 0, at: 1) == nil)
        let partial = try #require(poll("N/A", 10, at: 2))
        #expect(partial.rates[1] == nil)
        #expect(partial.rates[2]?.download == 10)
        let recovered = try #require(poll("1000100", 30, at: 3))
        #expect(recovered.byteDeltas[1]?.download == 100)
        #expect(recovered.rates[1]?.download == 50)
        #expect(recovered.rates[2]?.download == 20)
    }

    @MainActor
    @Test("SMC 读取延迟至首次请求，在后台串行采样并缓存五秒")
    func smcRead() async {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let sampler = SMCSampler {
            #expect(!Thread.isMainThread)
            let count = calls.withLock { state -> Int in
                state += 1
                return state
            }
            return SMCReading(celsius: Double(count), fanRPM: Double(count))
        }
        #expect(calls.withLock { $0 } == 0)
        #expect(await sampler.sample(now: 10) == SMCReading(celsius: 1, fanRPM: 1))
        #expect(await sampler.sample(now: 14.99) == SMCReading(celsius: 1, fanRPM: 1))
        #expect(await sampler.sample(now: 15) == SMCReading(celsius: 2, fanRPM: 2))
    }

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

@Test("重置后丢弃旧基线，计数器回绕时不产生虚假流量")
func samplerBaseline() throws {
    let sampler = PerAppNetworkSampler()
    let first = sampler.consume([1: .init(received: 20, sent: 15)], now: 1)
    #expect(first == nil)
    let second = try #require(sampler.consume([1: .init(received: 40, sent: 2)], now: 3))
    #expect(second.rates[1]?.download == 10)
    #expect(second.rates[1]?.upload == 0)
    sampler.reset()
    let third = sampler.consume([1: .init(received: 200, sent: 210)], now: 4)
    #expect(third == nil)
}

@MainActor
@Test("网速采样离开主线程，合并重入，重置后废弃旧结果")
func networkSamplingIsolation() async throws {
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let tracker = NetworkTrafficTracker {
        #expect(!Thread.isMainThread)
        let count = calls.withLock { value in
            value += 1
            return value
        }
        return [1: .init(received: UInt64(count * 10), sent: 0)]
    }
    func waitForPoll() async throws {
        for _ in 0..<300 where tracker.inFlight {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(!tracker.inFlight)
    }
    tracker.pollIfDue(minimumInterval: 0, now: 1)
    tracker.pollIfDue(minimumInterval: 0, now: 2)
    tracker.reset()
    try await waitForPoll()
    #expect(calls.withLock { $0 } == 1)
    tracker.pollIfDue(minimumInterval: 0, now: 3) { _ in Issue.record("旧快照被错误用作基线") }
    try await waitForPoll()
    var speed: Double?
    tracker.pollIfDue(minimumInterval: 0, now: 5) { speed = $0[1]?.download }
    try await waitForPoll()
    #expect(speed == 5)
}
