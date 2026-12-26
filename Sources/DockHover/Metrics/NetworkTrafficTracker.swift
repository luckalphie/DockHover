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

    typealias Rates = [pid_t: (upload: Double, download: Double)]
    typealias Reader = @Sendable () -> [pid_t: PerAppNetworkSampler.Counters]?
    private let queue = DispatchQueue(label: "DockHover.nettop", qos: .utility)
    private let read: Reader
    private var generation = UUID()
    private(set) var inFlight = false

    init(read: @escaping Reader = { PerAppNetworkSampler.readSnapshot() }) {
        self.read = read
    }

    /// 清空历史与速率基线（停用系统监控时调用）。
    func reset() {
        resetBaseline()
        history.reset()
    }

    /// 只重置速率基线、保留历史（睡眠 / 唤醒后调用）。
    func resetBaseline() {
        generation = UUID()
        sampler.reset()
        lastPollAt = nil
    }

    /// 距离上次采样不足 `minimumInterval` 时跳过；面板打开时的高频采样会自然替代后台采样。
    func pollIfDue(minimumInterval: TimeInterval = backgroundInterval,
                   now: TimeInterval = ProcessInfo.processInfo.systemUptime,
                   completion: (@MainActor @Sendable (Rates) -> Void)? = nil) {
        guard !inFlight else { return }
        if let lastPollAt, now - lastPollAt < minimumInterval { return }
        lastPollAt = now
        inFlight = true
        let token = generation
        queue.async { [weak self, read] in
            let snapshot = read()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.inFlight = false
                // 睡眠或禁用后，旧快照不能成为下次采样的基线。
                guard token == self.generation, let snapshot,
                      let result = self.sampler.consume(snapshot, now: now) else { return }
                let bytes = self.resourceSampler.networkTraffic(from: result.byteDeltas)
                self.history.record(bytes, at: now)
                completion?(result.rates)
            }
        }
    }

    func totals(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> [String: UInt64] {
        history.totals(at: now)
    }
}
