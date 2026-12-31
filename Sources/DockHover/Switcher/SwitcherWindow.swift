import AppKit
import ApplicationServices
import CoreGraphics
import Darwin

extension AccessibleWindow {
    var switchKey: WindowKey? {
        if let windowNumber { return .windowNumber(windowNumber) }
        return element.map(WindowKey.accessibility)
    }
}

struct SwitcherWindow: Identifiable {
    let key: WindowKey
    var window: AccessibleWindow
    let application: NSRunningApplication
    let appName: String
    let icon: NSImage
    let title: String

    var id: WindowKey { key }
    var pid: pid_t { application.processIdentifier }
}

struct SwitcherSnapshot {
    let items: [SwitcherWindow]
    var rejected: Set<CGWindowID> = []
    var accessoryPIDs: Set<pid_t> = []
}

/// 与 WindowSwitcher v1.1.0 一致：以 AX 为主枚举普通窗口，避免台前调度隐藏窗口组
/// 或其他桌面窗口被遗漏。accessory 应用只有 AX 已确认标准窗口后才参与补齐。
enum SwitcherWindowEnumerator {
    static func enumerate(excludedPIDs: Set<pid_t>, excludedBundleIDs: Set<String>, descriptors: [WindowDescriptor] = []) async -> SwitcherSnapshot {
        let descriptorPIDs = Set(descriptors.compactMap(\.ownerPID))
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let descriptorsUnavailable = descriptors.isEmpty
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            guard WindowFilter.isSwitcherEligibleApplication(app, excludedPIDs: excludedPIDs, excludedBundleIDs: excludedBundleIDs) else {
                return false
            }
            guard app.activationPolicy == .accessory else { return true }
            return descriptorsUnavailable || descriptorPIDs.contains(app.processIdentifier)
                || app.processIdentifier == frontPID
        }

        // AX 是同步跨进程调用，并发枚举各应用，主线程只收集结果。
        let locations = Dictionary(grouping: descriptors, by: \.ownerPID)
        let reads = await withTaskGroup(of: (pid_t, AXCandidates).self) { group in
            for app in apps {
                let pid = app.processIdentifier
                group.addTask { (pid, axWindows(pid: pid, descriptors: locations[pid] ?? [])) }
            }
            var result: [pid_t: AXCandidates] = [:]
            for await (pid, candidates) in group { result[pid] = candidates }
            return result
        }

        var items: [SwitcherWindow] = []
        var seen = Set<WindowKey>()
        for app in apps {
            guard !app.isTerminated else { continue }
            guard let candidates = reads[app.processIdentifier], !candidates.windows.isEmpty else { continue }
            let icon = appIcon(for: app)
            for window in candidates.windows {
                guard let key = window.switchKey, seen.insert(key).inserted else { continue }
                let appName = app.localizedName ?? ""
                let title = window.title.isEmpty ? appName : window.title
                guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                items.append(SwitcherWindow(
                    key: key, window: window, application: app, appName: appName,
                    icon: icon, title: title
                ))
            }
        }
        let accessoryPIDs = Set(apps.filter {
            $0.activationPolicy == .accessory && reads[$0.processIdentifier]?.windows.isEmpty == false
        }.map(\.processIdentifier))
        return SwitcherSnapshot(items: items, rejected: Set(reads.values.flatMap(\.rejected)),
                                accessoryPIDs: accessoryPIDs)
    }

    /// AX 只列出当前桌面的窗口；从 SkyLight 的 Space 描述补回其他桌面/显示器的窗口。
    /// 准入、标题、尺寸、去重与幽灵窗口过滤统一走 WindowDiscovery 原语，这里只关联应用信息。
    static func supplement(from descriptors: [WindowDescriptor],
                           excluding existing: Set<CGWindowID>,
                           excludedPIDs: Set<pid_t>,
                           excludedBundleIDs: Set<String>,
                           runningApps: [NSRunningApplication] = NSWorkspace.shared.runningApplications,
                           accessoryPIDs: Set<pid_t> = []) -> [SwitcherWindow] {
        let apps = runningApps.filter {
            WindowFilter.isSwitcherEligibleApplication($0, excludedPIDs: excludedPIDs, excludedBundleIDs: excludedBundleIDs)
                && ($0.activationPolicy == .regular || accessoryPIDs.contains($0.processIdentifier))
        }
        let appsByPID = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        let windows = WindowDiscovery.supplement(from: descriptors, excluding: existing,
                                                 allowedPIDs: Set(appsByPID.keys))
        return windows.compactMap { window in
            guard let number = window.windowNumber, let pid = window.ownerPID, let app = appsByPID[pid] else { return nil }
            return SwitcherWindow(
                key: .windowNumber(number), window: window, application: app,
                appName: app.localizedName ?? "", icon: appIcon(for: app), title: window.title
            )
        }
    }

    /// 单个应用的标准窗口列表。读取与准入复用 WindowDiscovery，与悬停预览同源。
    private struct AXCandidates {
        var windows: [AccessibleWindow] = []
        var rejected: Set<CGWindowID> = []
    }

    private static func axWindows(pid: pid_t, descriptors: [WindowDescriptor]) -> AXCandidates {
        var result = AXCandidates()
        guard !Task.isCancelled, case .read(let discovered) = WindowDiscovery.enumerateAX(pid: pid, timeout: 0.25) else { return result }
        for read in discovered {
            guard let admitted = read.admitted else {
                if let id = read.rejectedNumber { result.rejected.insert(id) }
                continue
            }
            var window = AccessibleWindow(
                id: UUID(), element: read.element, title: admitted.title, frame: admitted.frame,
                windowNumber: admitted.windowNumber, isMinimized: admitted.isMinimized,
                canClose: admitted.canClose, canMinimize: admitted.canMinimize
            )
            window.ownerPID = pid
            result.windows.append(window)
        }
        result.rejected.subtract(result.windows.compactMap(\.windowNumber))
        result.windows = WindowDiscovery.resolveNumbers(result.windows, from: descriptors.filter { !result.rejected.contains(CGWindowID($0.id)) })
        return result
    }

    /// 应用图标回退：个别应用不提供 icon 时用 bundle 路径取系统图标。
    static func appIcon(for app: NSRunningApplication) -> NSImage {
        app.icon ?? NSWorkspace.shared.icon(forFile: app.bundleURL?.path ?? "/System/Applications")
    }
}
