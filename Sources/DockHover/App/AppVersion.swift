import Foundation

enum AppVersion {
    static var display: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? DockHoverLanguage.text("Development version")
    }

    /// 形如 "2.1.0 (2.1.0)"；build 号与版本号相同时只显示版本号。
    static var displayWithBuild: String {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              !build.isEmpty, build != display else { return display }
        return "\(display) (\(build))"
    }
}
