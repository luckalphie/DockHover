import AppKit
import Foundation

/// 系统「调度中心 → 根据最近使用情况自动重新排列空间」开关（com.apple.dock 的 mru-spaces）。
/// 开启时 macOS 会按最近使用顺序重排桌面，桌面编号和菜单顺序随之跳变；关闭后顺序保持固定。
enum DesktopOrderPreference {
    static let dockDomain = "com.apple.dock"
    static let mruSpacesKey = "mru-spaces"
    static let systemSettingsURL = "x-apple.systempreferences:com.apple.Desktop-Settings.extension"

    /// 未写入该键时系统默认开启。
    static func autoRearranges(rawValue: Any?) -> Bool {
        guard let rawValue else { return true }
        if let number = rawValue as? NSNumber { return number.boolValue }
        if let string = rawValue as? String { return (string as NSString).boolValue }
        return true
    }

    static var autoRearranges: Bool {
        let value = CFPreferencesCopyAppValue(mruSpacesKey as CFString, dockDomain as CFString)
        return autoRearranges(rawValue: value)
    }

    /// 打开系统设置中的「桌面与程序坞」页，调度中心选项位于该页。
    @MainActor
    static func openSystemSettings() {
        guard let url = URL(string: systemSettingsURL) else { return }
        NSWorkspace.shared.open(url)
    }
}
