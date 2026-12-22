import AppKit

/// WebHub 站点窗口归属。
///
/// WebHub 的每个站点 `.app`（bundle id `cn.webhub.runner.<id>`）只提供 Dock 身份，
/// 真正的窗口由 `cn.webhub.launcher` 宿主进程创建，标题格式为 `站点名 - 网页标题`。
/// 悬停站点图标时用宿主的进程和标题前缀，才能找到属于这个站点的窗口。
struct WebHubProvider: WindowOwnerProviding {
    static let hostBundleID = "cn.webhub.launcher"
    static let runnerBundlePrefix = "cn.webhub.runner."

    /// 把本提供者注册到注册表（由应用启动处调用）。
    static func register(in registry: AppProviderRegistry) {
        registry.register(WebHubProvider())
    }

    func owner(for application: NSRunningApplication) -> WindowOwner? {
        guard let bundleID = application.bundleIdentifier,
              bundleID.hasPrefix(Self.runnerBundlePrefix),
              let host = NSRunningApplication.runningApplications(withBundleIdentifier: Self.hostBundleID)
                .first(where: { !$0.isTerminated }) else { return nil }
        let prefix = Self.titlePrefix(forName: application.localizedName)
        return WindowOwner(application: host) { window in
            guard let prefix else { return true }
            return window.title.hasPrefix(prefix)
        }
    }

    /// 宿主窗口标题里的站点前缀；站点名为空时为 nil。
    static func titlePrefix(forName name: String?) -> String? {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : "\(trimmed) - "
    }
}
