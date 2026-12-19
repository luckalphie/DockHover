import AppKit
import Foundation

extension Notification.Name {
    static let dockHoverLanguageChanged = Notification.Name("DockHover.languageChanged")
}

enum DockHoverLanguage {
    static var preference: String {
        get { UserDefaults.standard.string(forKey: "DockHover.language") ?? "system" }
        set {
            UserDefaults.standard.set(newValue, forKey: "DockHover.language")
            NotificationCenter.default.post(name: .dockHoverLanguageChanged, object: nil)
        }
    }

    static var isChinese: Bool {
        switch preference {
        case "zh-CN": return true
        case "en": return false
        default: return Bundle.main.preferredLocalizations.first?.lowercased().hasPrefix("zh") ?? false
        }
    }

    private static func load(_ resource: String) -> [String: String] {
        let url = Bundle.main.url(forResource: resource, withExtension: "json")
            ?? Bundle.module.url(forResource: resource, withExtension: "json")
        guard let url, let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return values
    }

    private static let english: [String: String] = load("en")
    private static let chinese: [String: String] = load("zh-CN")

    /// 按当前语言即时取译文，切换语言后无需重启即可刷新界面。
    private static var translations: [String: String] { isChinese ? chinese : english }

    static func text(_ english: String) -> String { translations[english] ?? english }
    static func format(_ english: String, _ value: CVarArg) -> String {
        String(format: text(english), value)
    }
    static func format(_ english: String, _ first: CVarArg, _ second: CVarArg) -> String {
        String(format: text(english), first, second)
    }
}
