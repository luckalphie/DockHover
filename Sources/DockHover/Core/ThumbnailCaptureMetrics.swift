import Foundation
import os

/// 仅统计首次面板查询和实际完成的捕获，不记录窗口内容。
struct ThumbnailCaptureMetrics {
    enum Lookup { case direct, fallback, blocked, missing }
    private var counts: [Lookup: Int] = [:]
    private(set) var attempts = 0
    private var totalDuration: TimeInterval = 0
    private let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "ThumbnailCache")

    mutating func record(_ lookup: Lookup) { counts[lookup, default: 0] += 1 }

    mutating func finish(duration: TimeInterval) {
        attempts += 1
        totalDuration += duration
        guard attempts.isMultiple(of: 20) else { return }
        let count = attempts
        let direct = counts[.direct, default: 0]
        let rate = direct * 100 / max(1, counts.values.reduce(0, +))
        let mean = Int(totalDuration * 1000 / Double(count))
        let fallback = counts[.fallback, default: 0]
        let blocked = counts[.blocked, default: 0]
        let missing = counts[.missing, default: 0]
        logger.info("captures=\(count) meanMs=\(mean) directPercent=\(rate) direct=\(direct) fallback=\(fallback) blocked=\(blocked) missing=\(missing)")
    }
}
