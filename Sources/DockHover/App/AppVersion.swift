import Foundation

enum AppVersion {
    static var display: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? DockHoverLanguage.text("Development version")
    }
}
