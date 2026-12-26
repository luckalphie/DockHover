import Foundation

/// 按 App 的网速排行采样：读取 nettop 的每进程累计收发字节，
/// 每次与上一份快照相减再除以间隔，得到该进程的实时速率。
///
/// 与长期驻留的 `nettop -L 0` 流式模式不同，这里每次用 `nettop -L 1 -x -n -P -t external` 拉取一份 CSV 快照后
/// 立即退出（约 20ms），避免首份数据要等数秒才能出现。
final class PerAppNetworkSampler {
    struct Counters: Equatable {
        let received: UInt64
        let sent: UInt64
    }

    private var previous: [pid_t: Counters] = [:]
    private var previousAt: TimeInterval?

    /// 清空基线；重新打开面板或重新启用监控时调用。
    func reset() {
        previous.removeAll()
        previousAt = nil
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
        defer {
            previous = snapshot
            previousAt = now
        }
        guard let previousAt, now > previousAt, !previous.isEmpty else { return nil }
        let elapsed = now - previousAt
        var rates: [pid_t: (upload: Double, download: Double)] = [:]
        var deltas: [pid_t: (upload: UInt64, download: UInt64)] = [:]
        for (pid, counters) in snapshot {
            guard let old = previous[pid] else { continue }
            let sent = counters.sent >= old.sent ? counters.sent - old.sent : 0
            let received = counters.received >= old.received ? counters.received - old.received : 0
            if sent > 0 || received > 0 {
                deltas[pid] = (upload: sent, download: received)
                rates[pid] = (upload: Double(sent) / elapsed, download: Double(received) / elapsed)
            }
        }
        return PollResult(rates: rates, byteDeltas: deltas)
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
        // 读管道与等待退出都可能阻塞，超时处理必须运行在另一条队列。
        let timeout = DispatchWorkItem {
            guard process.isRunning else { return }
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2, execute: timeout)
        defer { timeout.cancel() }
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
            guard fields.count >= 4 else { continue }
            let nameAndPID = fields[1]
            guard let dot = nameAndPID.lastIndex(of: "."),
                  let pid = pid_t(nameAndPID[nameAndPID.index(after: dot)...]) else { continue }
            let received = UInt64(fields[fields.count - 3].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            let sent = UInt64(fields[fields.count - 2].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            result[pid] = Counters(received: received, sent: sent)
        }
        return result
    }
}
