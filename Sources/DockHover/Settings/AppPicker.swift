import AppKit
import UniformTypeIdentifiers

/// 设置页共用的应用选择与应用名展示逻辑。
enum AppPicker {
    /// 优先显示本地已安装应用的名称，找不到时回退为 bundle identifier。
    static func displayName(forBundleID bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url.deletingPathExtension().lastPathComponent
        }
        return bundleID
    }

    /// 弹出应用选择面板，返回所选应用的 bundle identifier。
    @MainActor static func chooseBundleIDs() -> [String] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
    }
}
