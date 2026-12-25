import Foundation

/// 协调 nettop 采样：向面板提供实时速率，同时把每次采样的字节增量记入
/// 每个 App 最近 1 小时的累计流量。
@MainActor
final class NetworkTrafficTracker {
    /// 后台采样间隔：面板关闭时每 30 秒一次，开销约 0.03% 单核。
    nonisolated static let backgroundInterval: TimeInterval = 30

    private let history = AppTrafficHistory()
    private let sampler = PerAppNetworkSampler()
    private let resourceSampler = AppResourceSampler()
    private var lastPollAt: TimeInterval?

    /// 清空历史与速率基线（停用系统监控时调用）。
    func reset() {
        sampler.reset()
        history.reset()
        lastPollAt = nil
    }

    /// 只重置速率基线、保留历史（睡眠 / 唤醒后调用）。
    func resetBaseline() {
        sampler.reset()
        lastPollAt = nil
    }

    /// 距离上次采样不足 `minimumInterval` 时跳过；面板打开时的高频采样会自然替代后台采样。
    func pollIfDue(minimumInterval: TimeInterval = backgroundInterval,
                   now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> [pid_t: (upload: Double, download: Double)]? {
        if let lastPollAt, now - lastPollAt < minimumInterval { return nil }
        return poll(now: now)
    }

    /// 拉取一次快照。第一次只建立基线并返回 nil。
    func poll(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> [pid_t: (upload: Double, download: Double)]? {
        lastPollAt = now
        guard let result = sampler.poll(now: now) else { return nil }
        let appBytes = resourceSampler.networkTraffic(from: result.byteDeltas)
        history.record(appBytes, at: now)
        return result.rates
    }

    func totals(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> [String: UInt64] {
        history.totals(at: now)
    }
}
