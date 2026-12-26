import AppKit
import Darwin

/// 某个 App（含其全部进程）的内存占用汇总。
struct AppMemoryUsage: Identifiable {
    let id: String
    let name: String
    let icon: NSImage?
    let bytes: UInt64
}

/// 某个 App（含其全部进程）的实时网速汇总。
struct AppNetworkUsage: Identifiable {
    let id: String
    let name: String
    let icon: NSImage?
    let uploadBytesPerSecond: Double
    let downloadBytesPerSecond: Double

    var totalBytesPerSecond: Double { uploadBytesPerSecond + downloadBytesPerSecond }
}

/// 系统监控排行列表的 App 数量上限（内存、网速共用）。
enum AppRankingLimits {
    static let maxApps = 25
}

/// 网速排行的合并规则：保留最多 25 个 App；本轮没有网速的 App 不删除，沉到列表后面。
enum AppNetworkRanking {
    static let maxApps = AppRankingLimits.maxApps

    static func merged(previous: [AppNetworkUsage], current: [AppNetworkUsage],
                       limit: Int = maxApps) -> [AppNetworkUsage] {
        let previousOrder = Dictionary(uniqueKeysWithValues: previous.enumerated().map { ($0.element.id, $0.offset) })
        var byID: [String: AppNetworkUsage] = [:]
        for row in current { byID[row.id] = row }
        for row in previous where byID[row.id] == nil {
            byID[row.id] = AppNetworkUsage(id: row.id, name: row.name, icon: row.icon,
                                           uploadBytesPerSecond: 0, downloadBytesPerSecond: 0)
        }
        return byID.values.sorted { lhs, rhs in
            if lhs.totalBytesPerSecond != rhs.totalBytesPerSecond {
                return lhs.totalBytesPerSecond > rhs.totalBytesPerSecond
            }
            let leftOrder = previousOrder[lhs.id] ?? Int.max
            let rightOrder = previousOrder[rhs.id] ?? Int.max
            if leftOrder != rightOrder { return leftOrder < rightOrder }
            return lhs.name < rhs.name
        }.prefix(limit).map { $0 }
    }
}

/// 从可执行文件路径推导所属 App 的稳定标识与显示名。
enum AppResourcePath {
    /// 取路径中最外层的 .app 包（也兼容 .app.bundle 这样的临时签名副本），
    /// 让 Chrome / Electron 等 App 的 Helper 进程与主进程归到同一个 App。
    static func appBundlePath(forExecutablePath path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        var parts: [String] = []
        for component in components {
            parts.append(String(component))
            if isAppBundleComponent(String(component)) {
                return "/" + parts.joined(separator: "/")
            }
        }
        return nil
    }

    /// 只把以 `.app` 结尾、或带 `.app.` 后缀（如 `.app.bundle`）的目录当成 App 包。
    /// 不能简单用 `contains(".app")`：`com.apple.WebKit.Networking.xpc` 这类系统组件名里
    /// 也含有 `.app`，否则会被误判成 App 包，显示名还会被截成 `com`。
    static func isAppBundleComponent(_ component: String) -> Bool {
        let lower = component.lowercased()
        var searchStart = lower.startIndex
        while let range = lower.range(of: ".app", range: searchStart..<lower.endIndex) {
            let after = range.upperBound
            if after == lower.endIndex || lower[after] == "." {
                return true
            }
            searchStart = after
        }
        return false
    }

    static func appDisplayName(forBundlePath path: String) -> String {
        let last = (path as NSString).lastPathComponent
        if let range = last.range(of: ".app", options: .caseInsensitive) {
            let name = String(last[..<range.lowerBound])
            if !name.isEmpty { return name }
        }
        return last
    }

    /// 排行分组键：`id` 是列表里的稳定标识，`bundlePath` 非空表示归到正在运行的 App。
    struct ProcessGroupKey: Hashable {
        let id: String
        let bundlePath: String?
    }

    /// 可执行文件位于某个 `.app` 包内时：
    /// - 该 App 正在运行：归入 App（Chrome / Electron 的 Helper 与主进程合并）；
    /// - App 未运行：说明只是安装在硬盘上的工具链/可执行文件（如 VS Code 拉起的
    ///   Xcode 工具链 `sourcekit-lsp`），按可执行文件本身单独成组，不再冒用 App 名字。
    /// 不在任何 `.app` 包内的系统进程/命令行程序仍不进入排行。
    static func processGroup(forExecutablePath path: String,
                             isBundleRunning: (String) -> Bool) -> ProcessGroupKey? {
        guard let bundle = appBundlePath(forExecutablePath: path) else { return nil }
        if isBundleRunning(bundle) {
            return ProcessGroupKey(id: bundle, bundlePath: bundle)
        }
        return ProcessGroupKey(id: path, bundlePath: nil)
    }
}

/// 进程级资源采样：按「负责进程」（responsible process）把一个 App 的所有进程归组。
@MainActor
final class AppResourceSampler {
    private struct Identity {
        let name: String
        let icon: NSImage?
    }

    private var identities: [String: Identity] = [:]

    private typealias ResponsibilityFunction = @convention(c) (pid_t, UnsafeMutablePointer<pid_t>) -> Int32
    private static let responsibilityFunction: ResponsibilityFunction? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsibilityFunction.self)
    }()

    // MARK: - Memory

    /// 内存占用排行：对每个进程取 `ri_phys_footprint`，按负责进程归到所属 App 后求和。
    func sampleMemory(limit: Int = AppRankingLimits.maxApps) -> [AppMemoryUsage] {
        let running = Self.runningBundlePaths()
        var totals: [AppResourcePath.ProcessGroupKey: UInt64] = [:]
        // 一次采样复用同一对内核查询缓冲区，避免对每个 pid 重复分配 4KB 路径缓冲和 rusage 结构。
        var info = rusage_info_v4()
        var pathBuffer = [CChar](repeating: 0, count: 4096)
        for pid in Self.allProcessIDs() {
            guard Self.physicalFootprint(pid: pid, info: &info), info.ri_phys_footprint > 0 else { continue }
            let footprint = info.ri_phys_footprint
            guard let group = Self.processGroup(for: pid, runningBundlePaths: running, pathBuffer: &pathBuffer) else { continue }
            totals[group, default: 0] += footprint
        }
        // 先排序截断，再为前 limit 个 App 建图标 / 名称，避免为全部进程组创建 NSImage。
        let top = totals.sorted { lhs, rhs in
            lhs.value == rhs.value ? lhs.key.id < rhs.key.id : lhs.value > rhs.value
        }.prefix(limit)
        return top.map { entry in
            let identity = identity(for: entry.key)
            return AppMemoryUsage(id: entry.key.id, name: identity.name, icon: identity.icon, bytes: entry.value)
        }
    }

    // MARK: - Network

    /// 把进程级网速归到 App：同一 App 的全部进程相加（发送和接收分别累计）。
    func networkUsage(from rates: [pid_t: (upload: Double, download: Double)], limit: Int = AppRankingLimits.maxApps) -> [AppNetworkUsage] {
        let running = Self.runningBundlePaths()
        var totals: [AppResourcePath.ProcessGroupKey: (upload: Double, download: Double)] = [:]
        for (pid, rate) in rates {
            guard rate.upload > 0 || rate.download > 0,
                  let group = Self.processGroup(for: pid, runningBundlePaths: running) else { continue }
            let current = totals[group] ?? (0, 0)
            totals[group] = (current.upload + rate.upload, current.download + rate.download)
        }
        let top = totals.sorted { lhs, rhs in
            let left = lhs.value.upload + lhs.value.download
            let right = rhs.value.upload + rhs.value.download
            if left != right { return left > right }
            return lhs.key.id < rhs.key.id
        }.prefix(limit)
        return top.map { entry in
            let identity = identity(for: entry.key)
            return AppNetworkUsage(id: entry.key.id, name: identity.name, icon: identity.icon,
                                   uploadBytesPerSecond: entry.value.upload,
                                   downloadBytesPerSecond: entry.value.download)
        }
    }

    /// 把进程级字节增量按同一套归组规则汇总到 App，供最近 1 小时累计流量使用。
    func networkTraffic(from deltas: [pid_t: (upload: UInt64, download: UInt64)]) -> [String: UInt64] {
        let running = Self.runningBundlePaths()
        var totals: [String: UInt64] = [:]
        for (pid, delta) in deltas {
            let bytes = delta.upload + delta.download
            guard bytes > 0,
                  let group = Self.processGroup(for: pid, runningBundlePaths: running) else { continue }
            totals[group.id, default: 0] += bytes
        }
        return totals
    }

    // MARK: - Identity

    private func identity(for key: AppResourcePath.ProcessGroupKey) -> Identity {
        if let cached = identities[key.id] { return cached }
        let name: String
        let icon: NSImage?
        if let bundlePath = key.bundlePath {
            name = AppResourcePath.appDisplayName(forBundlePath: bundlePath)
            icon = NSWorkspace.shared.icon(forFile: bundlePath)
        } else {
            name = (key.id as NSString).lastPathComponent
            icon = nil
        }
        let identity = Identity(name: name, icon: icon)
        identities[key.id] = identity
        return identity
    }

    // MARK: - Process helpers

    private static func runningBundlePaths() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.standardizedFileURL.path })
    }

    private static func processGroup(for pid: pid_t,
                                     runningBundlePaths: Set<String>) -> AppResourcePath.ProcessGroupKey? {
        var pathBuffer = [CChar](repeating: 0, count: 4096)
        return processGroup(for: pid, runningBundlePaths: runningBundlePaths, pathBuffer: &pathBuffer)
    }

    private static func processGroup(for pid: pid_t, runningBundlePaths: Set<String>,
                                     pathBuffer: inout [CChar]) -> AppResourcePath.ProcessGroupKey? {
        let responsible = responsiblePID(for: pid)
        guard let path = executablePath(pid: responsible, buffer: &pathBuffer) else { return nil }
        return AppResourcePath.processGroup(forExecutablePath: path) { runningBundlePaths.contains($0) }
    }

    private static func responsiblePID(for pid: pid_t) -> pid_t {
        var responsible: pid_t = 0
        if let function = responsibilityFunction, function(pid, &responsible) == 0, responsible > 0 {
            return responsible
        }
        return pid
    }

    private static func allProcessIDs() -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        return Array(pids.prefix(Int(count))).filter { $0 > 0 }
    }

    private static func physicalFootprint(pid: pid_t, info: inout rusage_info_v4) -> Bool {
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return result == 0
    }

    private static func executablePath(pid: pid_t, buffer: inout [CChar]) -> String? {
        let length = Int(proc_pidpath(pid, &buffer, UInt32(buffer.count)))
        guard length > 0, length < buffer.count else { return nil }
        // 只解码本次返回的字节，忽略结尾 NUL 和上次复用缓冲区留下的内容。
        return buffer.withUnsafeBytes { bytes in
            String(decoding: bytes.prefix(Int(length)).prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}
