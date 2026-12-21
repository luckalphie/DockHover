import Combine

/// 设置页导航标识；标题、图标、分组与启用状态统一由 `SettingsTab` 描述表维护。
enum SettingsSection: String, CaseIterable, Identifiable {
    case general, preview, switcher, indicator, clipboard, launcher, metrics, permissions, about

    var id: String { rawValue }
}

enum SettingsGroup: String, CaseIterable, Identifiable {
    case features, other

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .features: return "Features"
        case .other: return "Other"
        }
    }
}

struct SettingsTab: Identifiable {
    let section: SettingsSection
    let group: SettingsGroup
    let titleKey: String
    let subtitleKey: String
    let symbol: String
    /// 功能类分页对应的开关；通用/权限/关于分页为 nil。
    let isEnabled: KeyPath<AppPreferences, Bool>?

    var id: SettingsSection { section }
    var title: String { DockHoverLanguage.text(titleKey) }
    var subtitle: String { DockHoverLanguage.text(subtitleKey) }

    func enabled(in preferences: AppPreferences) -> Bool? {
        isEnabled.map { preferences[keyPath: $0] }
    }
}

final class SettingsSelection: ObservableObject {
    @Published private(set) var section: SettingsSection = .preview

    func show(_ section: SettingsSection) {
        self.section = section
    }
}

/// 设置窗口的依赖集合，避免每新增一个功能都给 `SettingsView` 构造器加参数。
struct SettingsContext {
    let preferences: AppPreferences
    let permissions: PermissionStore
    let selection: SettingsSelection
    let clipboard: ClipboardController
    let launcher: LauncherController
    let showDemo: () -> Void
}
