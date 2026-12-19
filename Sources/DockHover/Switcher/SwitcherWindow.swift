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
    let window: AccessibleWindow
    let application: NSRunningApplication
    let appName: String
    let icon: NSImage
    let title: String

    var id: WindowKey { key }
    var pid: pid_t { application.processIdentifier }
}

struct SwitcherSnapshot {
    let items: [SwitcherWindow]
}

/// 与 WindowSwitcher v1.1.0 一致：以 AX 为主枚举所有常规应用的窗口，
/// 不依赖 CG 的 on-screen 列表，避免台前调度隐藏窗口组或其他桌面窗口被遗漏。
enum SwitcherWindowEnumerator {
    static func enumerate(excludedPIDs: Set<pid_t>, excludedBundleIDs: Set<String>) async -> SwitcherSnapshot {
        let apps = NSWorkspace.shared.runningApplications.filter {
            WindowFilter.isEligibleApplication($0, excludedPIDs: excludedPIDs, excludedBundleIDs: excludedBundleIDs)
        }

        // AX 是同步跨进程调用，并发枚举各应用，主线程只收集结果。
        let axWindows = await withTaskGroup(of: (pid_t, [AccessibleWindow]).self) { group in
            for app in apps {
                let pid = app.processIdentifier
                group.addTask { (pid, axWindows(pid: pid)) }
            }
            var result: [pid_t: [AccessibleWindow]] = [:]
            for await (pid, windows) in group { result[pid] = windows }
            return result
        }

        var items: [SwitcherWindow] = []
        var seen = Set<WindowKey>()
        for app in apps {
            guard !app.isTerminated else { continue }
            for window in axWindows[app.processIdentifier] ?? [] {
                guard let key = window.switchKey, seen.insert(key).inserted else { continue }
                let appName = app.localizedName ?? ""
                let title = window.title.isEmpty ? appName : window.title
                guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                items.append(SwitcherWindow(
                    key: key, window: window, application: app, appName: appName,
                    icon: appIcon(for: app), title: title
                ))
            }
        }
        return SwitcherSnapshot(items: items)
    }

    /// AX 只列出当前桌面的窗口；从 SkyLight 的 Space 描述补回其他桌面/显示器的窗口。
    /// 准入、标题、尺寸、去重与幽灵窗口过滤统一走 WindowDiscovery 原语，这里只关联应用信息。
    static func supplement(from descriptors: [WindowDescriptor],
                           excluding existing: Set<CGWindowID>,
                           excludedPIDs: Set<pid_t>,
                           excludedBundleIDs: Set<String>,
                           runningApps: [NSRunningApplication] = NSWorkspace.shared.runningApplications) -> [SwitcherWindow] {
        let apps = runningApps.filter {
            WindowFilter.isEligibleApplication($0, excludedPIDs: excludedPIDs, excludedBundleIDs: excludedBundleIDs)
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
    private static func axWindows(pid: pid_t) -> [AccessibleWindow] {
        guard case .read(let discovered) = WindowDiscovery.enumerateAX(pid: pid, timeout: 0.25) else { return [] }
        return discovered.compactMap { read in
            guard let admitted = read.admitted else { return nil }
            var window = AccessibleWindow(
                id: UUID(), element: read.element, title: admitted.title, frame: admitted.frame,
                windowNumber: admitted.windowNumber, isMinimized: admitted.isMinimized,
                canClose: admitted.canClose, canMinimize: admitted.canMinimize
            )
            window.ownerPID = pid
            return window
        }
    }

    /// 应用图标回退：个别应用不提供 icon 时用 bundle 路径取系统图标。
    static func appIcon(for app: NSRunningApplication) -> NSImage {
        app.icon ?? NSWorkspace.shared.icon(forFile: app.bundleURL?.path ?? "/System/Applications")
    }
}
