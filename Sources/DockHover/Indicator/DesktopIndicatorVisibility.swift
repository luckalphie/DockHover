import Foundation

/// 右下角角标的显示条件与 Dock 显示方式读取。
enum DesktopIndicatorVisibility {
    /// 全屏 App 所在 Space 不是普通桌面，不显示角标；Dock 设为自动隐藏时也不显示。
    static func showsCornerBadge(isDesktopSpace: Bool, dockAutoHides: Bool) -> Bool {
        isDesktopSpace && !dockAutoHides
    }

    /// Dock 是否开启自动隐藏；未写入该键时视为固定显示。
    static var dockAutoHides: Bool {
        UserDefaults(suiteName: "com.apple.dock")?.bool(forKey: "autohide") ?? false
    }
}
