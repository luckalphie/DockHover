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

    private static let translations: [String: String] = {
        let resource = isChinese ? "zh-CN" : "en"
        let url = Bundle.main.url(forResource: resource, withExtension: "json")
            ?? Bundle.module.url(forResource: resource, withExtension: "json")
        guard let url, let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return values
    }()

    static func text(_ english: String) -> String { translations[english] ?? english }
    static func format(_ english: String, _ value: CVarArg) -> String {
        String(format: text(english), value)
    }
    static func format(_ english: String, _ first: CVarArg, _ second: CVarArg) -> String {
        String(format: text(english), first, second)
    }
}

final class LanguageMenu: NSObject, NSMenuDelegate {
    static let shared = LanguageMenu()

    func makeItem() -> NSMenuItem {
        let item = NSMenuItem(title: DockHoverLanguage.text("Language"), action: nil, keyEquivalent: "")
        let menu = NSMenu(title: DockHoverLanguage.text("Language"))
        menu.delegate = self
        for (title, value) in [
            (DockHoverLanguage.text("System Default"), "system"),
            ("English", "en"),
            ("简体中文", "zh-CN")
        ] {
            let choice = NSMenuItem(title: title, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            choice.target = self
            choice.representedObject = value
            menu.addItem(choice)
        }
        updateStates(menu)
        item.submenu = menu
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) { updateStates(menu) }

    private func updateStates(_ menu: NSMenu) {
        for item in menu.items {
            item.state = (item.representedObject as? String) == DockHoverLanguage.preference ? .on : .off
        }
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard let language = sender.representedObject as? String, language != DockHoverLanguage.preference else { return }
        DockHoverLanguage.preference = language
        if let menu = sender.menu { updateStates(menu) }
        let alert = NSAlert()
        alert.messageText = DockHoverLanguage.text("Language changed")
        alert.informativeText = DockHoverLanguage.text("Restart DockHover to apply the language change to all windows.")
        alert.addButton(withTitle: DockHoverLanguage.text("OK"))
        alert.runModal()
    }
}
