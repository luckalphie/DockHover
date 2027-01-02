import Darwin
import Foundation

/// 一次 SMC 传感读数：CPU 温度、风扇转速与本机是否带风扇。暂时拿不到的值为 nil。
struct SMCReading: Equatable, Sendable {
    var celsius: Double?
    var fanRPM: Double?
    /// 无风扇机型（如 MacBook Air）为 false，据此隐藏风扇项。
    var hasFan: Bool = false
}

/// 延迟到首次读取才枚举 SMC，之后每 5 秒内复用缓存；温度与风扇转速共用一次采样。
actor SMCSampler {
    private lazy var reader = AppleSMCTemperatureReader()
    private var lastRead: TimeInterval?
    private var cached = SMCReading()
    private let read: (@Sendable () -> SMCReading)?

    init(read: (@Sendable () -> SMCReading)? = nil) {
        self.read = read
    }

    func sample(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> SMCReading {
        guard !Task.isCancelled else { return cached }
        if let lastRead, now - lastRead < 5 { return cached }
        lastRead = now
        if let read { cached = read() }
        else {
            cached = SMCReading(celsius: reader.readCPUTemperature(),
                                fanRPM: reader.readFanSpeed(),
                                hasFan: reader.hasFanSensors)
        }
        return cached
    }
}

/// 采样 CPU、内存和网络指标。温度与风扇转速由 SMCSampler 独立读取。
final class SystemMetricsSampler {
    private var previousCPUTicks: CPULoadTicks?
    private var previousNetwork: (upload: UInt64, download: UInt64)?
    private var lastSampleTime: TimeInterval?

    /// 功能关闭、睡眠唤醒后调用：清空基线，下一次采样重新开始计算。
    func reset() {
        previousCPUTicks = nil
        previousNetwork = nil
        lastSampleTime = nil
    }

    func sample(now: TimeInterval = ProcessInfo.processInfo.systemUptime,
                options: MetricsDisplayOptions = MetricsDisplayOptions()) -> MetricsSnapshot {
        var snapshot = MetricsSnapshot()

        if options.showCPU, let ticks = Self.cpuLoadTicks() {
            snapshot.cpuPercent = MetricsMath.cpuPercent(previous: previousCPUTicks, current: ticks)
            previousCPUTicks = ticks
        }

        if options.showMemory, let memory = Self.memoryInfo() {
            snapshot.memoryUsedBytes = memory.used
            snapshot.memoryTotalBytes = memory.total
            snapshot.memoryPercent = MetricsMath.percent(used: memory.used, total: memory.total)
        }

        if options.showNetwork, let network = Self.networkCounters() {
            if let previousNetwork, let lastSampleTime, now > lastSampleTime {
                let elapsed = now - lastSampleTime
                snapshot.uploadBytesPerSecond = MetricsMath.bytesPerSecond(
                    previous: previousNetwork.upload, current: network.upload, elapsed: elapsed)
                snapshot.downloadBytesPerSecond = MetricsMath.bytesPerSecond(
                    previous: previousNetwork.download, current: network.download, elapsed: elapsed)
            }
            previousNetwork = network
        }

        lastSampleTime = now
        return snapshot
    }

    // MARK: - CPU

    private static func cpuLoadTicks() -> CPULoadTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CPULoadTicks(
            user: UInt64(info.cpu_ticks.0),
            system: UInt64(info.cpu_ticks.1),
            nice: UInt64(info.cpu_ticks.3),
            idle: UInt64(info.cpu_ticks.2)
        )
    }

    // MARK: - Memory

    static func memoryInfo() -> (used: UInt64, total: UInt64)? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var hostPageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &hostPageSize) == KERN_SUCCESS else { return nil }
        let pageSize = UInt64(hostPageSize)
        // 与活动监视器“已用内存”口径接近：活跃页 + 驻留（wired）页 + 已压缩页。
        let used = (UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * pageSize
        let total = ProcessInfo.processInfo.physicalMemory
        return (used, total)
    }

    // MARK: - Network

    /// 只统计物理网卡（en*）的收发字节，排除 loopback、VPN 隧道（utun）等虚拟网卡。
    private static func networkCounters() -> (upload: UInt64, download: UInt64)? {
        var addressList: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addressList) == 0, let first = addressList else { return nil }
        defer { freeifaddrs(addressList) }
        var upload: UInt64 = 0
        var download: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            cursor = entry.pointee.ifa_next
            let flags = Int32(entry.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  let name = entry.pointee.ifa_name, String(cString: name).hasPrefix("en"),
                  let dataPointer = entry.pointee.ifa_data else { continue }
            let data = dataPointer.assumingMemoryBound(to: if_data.self).pointee
            upload += UInt64(data.ifi_obytes)
            download += UInt64(data.ifi_ibytes)
        }
        return (upload, download)
    }
}
