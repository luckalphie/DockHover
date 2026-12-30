import Foundation

/// 按 App 的网速排行采样：读取 nettop 的每进程累计收发字节，
/// 每次与上一份快照相减再除以间隔，得到该进程的实时速率。
///
/// 与长期驻留的 `nettop -L 0` 流式模式不同，这里每次用 `nettop -L 1 -x -n -P -t external` 拉取一份 CSV 快照后
/// 立即退出（约 20ms），避免首份数据要等数秒才能出现。
final class PerAppNetworkSampler {
    enum Counters: Equatable {
        case values(received: UInt64, sent: UInt64)
        case invalid

        init(received: UInt64, sent: UInt64) {
            self = .values(received: received, sent: sent)
        }
    }

    private var previous: [pid_t: (received: UInt64, sent: UInt64, time: TimeInterval)] = [:]

    /// 清空基线；重新打开面板或重新启用监控时调用。
    func reset() {
        previous.removeAll()
    }

    struct PollResult {
        /// 自上次快照以来的每秒速率。
        let rates: [pid_t: (upload: Double, download: Double)]
        /// 自上次快照以来的累计字节增量，用于滚动流量统计。
        let byteDeltas: [pid_t: (upload: UInt64, download: UInt64)]
    }

    /// 拉取一份 nettop 快照并计算自上次快照以来的进程速率与字节增量。
    /// 第一次调用只建立基线并返回 nil。
    func consume(_ snapshot: [pid_t: Counters], now: TimeInterval) -> PollResult? {
        let hadBaseline = !previous.isEmpty
        previous = previous.filter { snapshot[$0.key] != nil }
        var rates: [pid_t: (upload: Double, download: Double)] = [:]
        var deltas: [pid_t: (upload: UInt64, download: UInt64)] = [:]
        for (pid, counters) in snapshot {
            // 无效行保留该进程上次有效计数和时间，避免把累计流量误报为单秒增量。
            guard case let .values(incoming, outgoing) = counters else { continue }
            let baseline = previous[pid]
            if let baseline, now <= baseline.time { continue }
            previous[pid] = (incoming, outgoing, now)
            guard let old = baseline else { continue }
            let elapsed = now - old.time
            let sent = outgoing >= old.sent ? outgoing - old.sent : 0
            let received = incoming >= old.received ? incoming - old.received : 0
            if sent > 0 || received > 0 {
                deltas[pid] = (upload: sent, download: received)
                rates[pid] = (upload: Double(sent) / elapsed, download: Double(received) / elapsed)
            }
        }
        return hadBaseline ? PollResult(rates: rates, byteDeltas: deltas) : nil
    }

    // MARK: - nettop

    static func readSnapshot() -> [pid_t: Counters]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        // -L 1：只输出一份 CSV 日志快照；-x 原始数字；-n 不解析主机名；-P 每进程汇总；
        // -t external 只统计非 loopback 的外部接口；-J 只保留需要的三列（时间、接收字节、发送字节）。
        process.arguments = ["-L", "1", "-x", "-n", "-P", "-t", "external",
                             "-J", "time,bytes_in,bytes_out"]
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        do {
            try process.run()
        } catch {
            return nil
        }
        // 读管道与等待退出都可能阻塞，超时处理必须运行在另一条队列；一并持有内层 SIGKILL 任务以便正常退出时取消。
        var killWorkItem: DispatchWorkItem?
        let killLock = NSLock()
        let timeout = DispatchWorkItem {
            guard process.isRunning else { return }
            process.terminate()
            let forceKill = DispatchWorkItem {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
            killLock.lock()
            killWorkItem = forceKill
            killLock.unlock()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5, execute: forceKill)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2, execute: timeout)
        defer {
            timeout.cancel()
            killLock.lock()
            killWorkItem?.cancel()
            killLock.unlock()
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, let text = String(data: data, encoding: .utf8) else { return nil }
        return parseSnapshot(text)
    }

    /// 解析 `nettop -L 1 -x -n -P -J time,bytes_in,bytes_out` 的 CSV 输出。
    static func parseSnapshot(_ text: String) -> [pid_t: Counters] {
        var result: [pid_t: Counters] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("time,") else { continue }
            let fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 2 else { continue }
            let nameAndPID = fields[1]
            guard let dot = nameAndPID.lastIndex(of: "."),
                  let pid = pid_t(nameAndPID[nameAndPID.index(after: dot)...]) else { continue }
            guard fields.count >= 4,
                  let received = UInt64(fields[2].trimmingCharacters(in: .whitespacesAndNewlines)),
                  let sent = UInt64(fields[3].trimmingCharacters(in: .whitespacesAndNewlines)) else {
                result[pid] = .invalid
                continue
            }
            result[pid] = Counters(received: received, sent: sent)
        }
        return result
    }
}
