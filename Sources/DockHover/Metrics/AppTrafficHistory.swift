import Foundation

/// 每个 App 最近 1 小时的累计网络流量：按分钟分桶，最多保留 60 个桶，只存在内存中。
final class AppTrafficHistory {
    static let windowMinutes = 60
    private static let bucketDuration: TimeInterval = 60

    /// App 标识 -> (分钟序号 -> 该分钟累计字节数)
    private var buckets: [String: [Int: UInt64]] = [:]

    private static func minuteIndex(for time: TimeInterval) -> Int {
        Int((time / bucketDuration).rounded(.down))
    }

    /// 记入自上次采样以来的字节增量。
    func record(_ deltas: [String: UInt64], at time: TimeInterval) {
        let minute = Self.minuteIndex(for: time)
        let cutoff = minute - Self.windowMinutes + 1
        prune(before: cutoff)
        for (id, bytes) in deltas where bytes > 0 {
            buckets[id, default: [:]][minute, default: 0] += bytes
        }
    }

    /// 各 App 在当前滚动 1 小时窗口内的累计字节数。
    func totals(at time: TimeInterval) -> [String: UInt64] {
        let minute = Self.minuteIndex(for: time)
        let cutoff = minute - Self.windowMinutes + 1
        var result: [String: UInt64] = [:]
        for (id, appBuckets) in buckets {
            var total: UInt64 = 0
            for (bucketMinute, bytes) in appBuckets where bucketMinute >= cutoff && bucketMinute <= minute {
                total += bytes
            }
            if total > 0 { result[id] = total }
        }
        return result
    }

    func reset() {
        buckets.removeAll()
    }

    private func prune(before cutoff: Int) {
        var pruned: [String: [Int: UInt64]] = [:]
        for (id, appBuckets) in buckets {
            let kept = appBuckets.filter { $0.key >= cutoff }
            if !kept.isEmpty { pruned[id] = kept }
        }
        buckets = pruned
    }
}
