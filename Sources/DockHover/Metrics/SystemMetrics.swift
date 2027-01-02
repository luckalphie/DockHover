import Foundation

/// 内存数值的展示方式：默认百分比，也可以显示已用 / 总容量。
enum MetricsMemoryDisplay: String, CaseIterable, Sendable {
    case percent
    case usedTotal
}

/// 一次系统指标采样的快照。暂时拿不到的指标为 nil。
struct MetricsSnapshot: Equatable, Sendable {
    var cpuPercent: Double?
    var memoryPercent: Double?
    var memoryUsedBytes: UInt64 = 0
    var memoryTotalBytes: UInt64 = 0
    var sensorCelsius: Double?
    var fanRPM: Double?
    var uploadBytesPerSecond: Double?
    var downloadBytesPerSecond: Double?
}

/// CPU 负载时间片；用两次采样的差值计算区间占用率。
struct CPULoadTicks: Equatable, Sendable {
    let user: UInt64
    let system: UInt64
    let nice: UInt64
    let idle: UInt64

    var total: UInt64 { user + system + nice + idle }
    var busy: UInt64 { user + system + nice }
}

enum MetricsMath {
    /// CPU 占用率 = 两次采样之间的非空闲时间片 / 全部时间片。首次采样没有基线时返回 nil。
    static func cpuPercent(previous: CPULoadTicks?, current: CPULoadTicks) -> Double? {
        guard let previous else { return nil }
        let totalDelta = current.total >= previous.total ? current.total - previous.total : 0
        let busyDelta = current.busy >= previous.busy ? current.busy - previous.busy : 0
        guard totalDelta > 0 else { return nil }
        return min(100, max(0, Double(busyDelta) / Double(totalDelta) * 100))
    }

    static func percent(used: UInt64, total: UInt64) -> Double? {
        guard total > 0 else { return nil }
        return min(100, Double(used) / Double(total) * 100)
    }

    /// 两次采样的字节计数差除以采样间隔，得到每秒速率。计数回退或间隔无效时返回 nil。
    static func bytesPerSecond(previous: UInt64, current: UInt64, elapsed: TimeInterval) -> Double? {
        guard elapsed > 0, current >= previous else { return nil }
        return Double(current - previous) / elapsed
    }
}

enum MetricsFormat {
    static func percent(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }

    static func celsius(_ value: Double) -> String {
        "\(Int(value.rounded()))°C"
    }

    static func rpm(_ value: Double) -> String {
        "\(Int(value.rounded()))"
    }

    static func bytesPerSecond(_ value: Double) -> String {
        let units = ["B/s", "K/s", "M/s", "G/s"]
        var amount = max(0, value)
        var index = 0
        while amount >= 1024, index < units.count - 1 {
            amount /= 1024
            index += 1
        }
        if index == 0 {
            return String(format: "%.0f %@", amount, units[index])
        }
        return String(format: "%.1f %@", amount, units[index])
    }

    /// 菜单栏网速块专用：数字按固定 6 字符右对齐（等宽数字字体），位数变化时文本宽度不变。
    static func bytesPerSecondPadded(_ value: Double) -> String {
        let units = ["B/s", "K/s", "M/s", "G/s"]
        var amount = max(0, value)
        var index = 0
        while amount >= 1024, index < units.count - 1 {
            amount /= 1024
            index += 1
        }
        if index == 0 {
            return String(format: "%6.0f %@", amount, units[index])
        }
        return String(format: "%6.1f %@", amount, units[index])
    }

    static func memoryValue(used: UInt64, total: UInt64, display: MetricsMemoryDisplay) -> String {
        switch display {
        case .percent:
            guard let percent = MetricsMath.percent(used: used, total: total) else { return "—" }
            return MetricsFormat.percent(percent)
        case .usedTotal:
            guard total > 0 else { return "—" }
            let gigabyte = 1024.0 * 1024.0 * 1024.0
            return String(format: "%.1f/%.0f GB", Double(used) / gigabyte, Double(total) / gigabyte)
        }
    }

    static func byteCount(_ value: UInt64) -> String {
        let gigabyte = 1024.0 * 1024.0 * 1024.0
        let megabyte = 1024.0 * 1024.0
        let kilobyte = 1024.0
        if Double(value) >= gigabyte { return String(format: "%.2f GB", Double(value) / gigabyte) }
        if Double(value) >= megabyte { return String(format: "%.0f MB", Double(value) / megabyte) }
        if Double(value) >= kilobyte { return String(format: "%.0f KB", Double(value) / kilobyte) }
        return "\(value) B"
    }
}

/// 菜单栏双行指标块：第一行是数值，第二行是标签（网络块是下行速率）。
struct MetricsStatusBlock: Equatable, Sendable {
    let top: String
    let bottom: String
    /// 网络块的上下两行是同一字号的速率数字，并预留固定宽度。
    var isNetwork: Bool = false
    /// 预留块宽所用的最宽模板文字；实际数值超过模板宽度时缩小字号绘制，而不是撑宽菜单栏。
    var topTemplate: String? = nil
    var bottomTemplate: String? = nil
}

struct MetricsDisplayOptions: Equatable, Sendable {
    var showCPU = true
    var showMemory = true
    var showSensor = true
    var showFan = true
    var showNetwork = true
    var memoryDisplay: MetricsMemoryDisplay = .percent

    var hasAnyMetric: Bool { showCPU || showMemory || showSensor || showFan || showNetwork }
}

enum MetricsStatusContent {
    /// 按显示开关拼出菜单栏指标块；没有任何可显示的块时返回空数组。
    /// 本机无风扇时即使开了风扇开关也不生成 FAN 块。
    static func blocks(snapshot: MetricsSnapshot, options: MetricsDisplayOptions, deviceHasFan: Bool = true) -> [MetricsStatusBlock] {
        var blocks: [MetricsStatusBlock] = []
        if options.showCPU {
            blocks.append(MetricsStatusBlock(top: snapshot.cpuPercent.map(MetricsFormat.percent) ?? "—", bottom: "CPU",
                                             topTemplate: "99%"))
        }
        if options.showMemory {
            let value = MetricsFormat.memoryValue(used: snapshot.memoryUsedBytes, total: snapshot.memoryTotalBytes,
                                                  display: options.memoryDisplay)
            let template: String
            switch options.memoryDisplay {
            case .percent:
                template = "99%"
            case .usedTotal:
                template = snapshot.memoryTotalBytes > 0
                    ? MetricsFormat.memoryValue(used: snapshot.memoryTotalBytes, total: snapshot.memoryTotalBytes,
                                                display: .usedTotal)
                    : "—"
            }
            blocks.append(MetricsStatusBlock(top: value, bottom: "MEM", topTemplate: template))
        }
        if options.showSensor {
            blocks.append(MetricsStatusBlock(top: snapshot.sensorCelsius.map(MetricsFormat.celsius) ?? "—", bottom: "SEN",
                                             topTemplate: "99°C"))
        }
        if options.showFan && deviceHasFan {
            blocks.append(MetricsStatusBlock(top: snapshot.fanRPM.map(MetricsFormat.rpm) ?? "—", bottom: "FAN",
                                             topTemplate: "9999"))
        }
        if options.showNetwork {
            let up = snapshot.uploadBytesPerSecond.map(MetricsFormat.bytesPerSecondPadded) ?? "—"
            let down = snapshot.downloadBytesPerSecond.map(MetricsFormat.bytesPerSecondPadded) ?? "—"
            blocks.append(MetricsStatusBlock(top: "↑ \(up)", bottom: "↓ \(down)", isNetwork: true))
        }
        return blocks
    }
}
