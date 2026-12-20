import AppKit
import Combine
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, preview, switcher, indicator, clipboard, launcher, permissions, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return DockHoverLanguage.text("General")
        case .preview: return DockHoverLanguage.text("Window preview")
        case .switcher: return DockHoverLanguage.text("Window switcher")
        case .indicator: return DockHoverLanguage.text("Desktop indicator")
        case .clipboard: return DockHoverLanguage.text("Clipboard history")
        case .launcher: return DockHoverLanguage.text("Launcher")
        case .permissions: return DockHoverLanguage.text("Permissions")
        case .about: return DockHoverLanguage.text("About")
        }
    }

    var subtitle: String {
        switch self {
        case .general: return DockHoverLanguage.text("Appearance and language.")
        case .preview: return DockHoverLanguage.text("Hover a Dock icon to preview its windows.")
        case .switcher: return DockHoverLanguage.text("Switch between all windows with Command+Tab.")
        case .indicator: return DockHoverLanguage.text("Show the current desktop number in the menu bar.")
        case .clipboard: return DockHoverLanguage.text("Browse and search copied text from the menu bar.")
        case .launcher: return DockHoverLanguage.text("Full-screen app grid with search, folders and drag-and-drop arrangement.")
        case .permissions: return DockHoverLanguage.text("Manage system access and startup options.")
        case .about: return DockHoverLanguage.text("About this app and updates.")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .preview: return "macwindow.on.rectangle"
        case .switcher: return "rectangle.on.rectangle"
        case .indicator: return "number"
        case .clipboard: return "list.clipboard"
        case .launcher: return "square.grid.3x3"
        case .permissions: return "hand.raised"
        case .about: return "info.circle"
        }
    }
}

final class SettingsSelection: ObservableObject {
    @Published fileprivate(set) var section: SettingsSection = .preview

    func showPermissions() { section = .permissions }
    func showAbout() { section = .about }
    func showLauncher() { section = .launcher }
}

struct SettingsView: View {
    @ObservedObject var preferences: AppPreferences
    @ObservedObject var permissions: PermissionStore
    @ObservedObject var selection: SettingsSelection
    @ObservedObject var clipboard: ClipboardController
    @ObservedObject var launcher: LauncherController
    @State private var languageVersion = 0
    var showDemo: () -> Void

    private var section: SettingsSection {
        get { selection.section }
        nonmutating set { selection.section = newValue }
    }

    var body: some View {
        // 读取语言版本号以注册依赖：语言变化时正文重新取值，无需重启且不重置当前 tab。
        let _ = languageVersion
        return HStack(spacing: 0) {
            sidebar
                .frame(width: 196)
                .frame(maxHeight: .infinity)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 780, height: 560)
        .onReceive(NotificationCenter.default.publisher(for: .dockHoverLanguageChanged)) { _ in
            languageVersion += 1
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: AppIcon.image(size: 64)).resizable().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("DockHover").font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text(DockHoverLanguage.text("Settings")).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 20)

            sidebarGroup(title: "Features", items: [.preview, .switcher, .indicator, .clipboard, .launcher])
            sidebarGroup(title: "Other", items: [.general, .permissions, .about])

            Spacer(minLength: 12)
            sidebarStatus
        }
    }

    private func sidebarGroup(title: String, items: [SettingsSection]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(DockHoverLanguage.text(title))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 10).padding(.bottom, 4)
            ForEach(items) { item in
                sidebarItem(item)
            }
        }
        .padding(.horizontal, 10).padding(.bottom, 18)
    }

    private func sidebarItem(_ item: SettingsSection) -> some View {
        let selected = section == item
        let featureState = featureEnabled(item)
        return Button { section = item } label: {
            HStack(spacing: 9) {
                Image(systemName: item.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(item.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.82))
                Spacer(minLength: 4)
                if let featureState {
                    Circle()
                        .fill(featureState ? Color.green : Color.secondary.opacity(0.35))
                        .frame(width: 6, height: 6)
                        .help(featureState ? DockHoverLanguage.text("Enabled") : DockHoverLanguage.text("Disabled"))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(selected ? Color.accentColor.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
    }

    private func featureEnabled(_ item: SettingsSection) -> Bool? {
        switch item {
        case .preview: return preferences.previewEnabled
        case .switcher: return preferences.switcherEnabled
        case .indicator: return preferences.desktopIndicatorEnabled
        case .clipboard: return preferences.clipboardHistoryEnabled
        case .launcher: return preferences.launcherEnabled
        case .general, .permissions, .about: return nil
        }
    }

    private var sidebarStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(alignment: .top, spacing: 6) {
                Circle().fill(statusColor).frame(width: 6, height: 6).padding(.top, 3)
                Text(statusText)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(DockHoverLanguage.text("Native Swift · Apple Silicon"))
                .font(.system(size: 9)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16).padding(.bottom, 16)
    }

    private var statusColor: Color {
        if !preferences.previewEnabled && !preferences.switcherEnabled && !preferences.desktopIndicatorEnabled && !preferences.clipboardHistoryEnabled && !preferences.launcherEnabled { return .secondary }
        if (preferences.previewEnabled || preferences.switcherEnabled) && !permissions.accessibility { return .orange }
        return .green
    }

    private var statusText: String {
        if !preferences.previewEnabled && !preferences.switcherEnabled && !preferences.desktopIndicatorEnabled && !preferences.clipboardHistoryEnabled && !preferences.launcherEnabled {
            return DockHoverLanguage.text("All features are off")
        }
        if (preferences.previewEnabled || preferences.switcherEnabled) && !permissions.accessibility {
            return DockHoverLanguage.text("Waiting for Accessibility permission")
        }
        if !preferences.previewEnabled {
            return DockHoverLanguage.text("Window preview is off")
        }
        return DockHoverLanguage.text("Running in the menu bar")
    }

    // MARK: - Detail

    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(section.title).font(.system(size: 22, weight: .semibold))
                Text(section.subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 26).padding(.top, 22).padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider().opacity(0.6)
            Group {
                switch section {
                case .general: GeneralSettingsView(preferences: preferences)
                case .preview: PreviewSettingsView(preferences: preferences)
                case .switcher: SwitcherSettingsView(preferences: preferences, permissions: permissions)
                case .indicator: IndicatorSettingsView(preferences: preferences)
                case .clipboard: ClipboardSettingsView(preferences: preferences, clipboard: clipboard, options: clipboard.options)
                case .launcher: LauncherSettingsView(preferences: preferences, launcher: launcher)
                case .permissions: PermissionsSettingsView(preferences: preferences, permissions: permissions, showDemo: showDemo)
                case .about: AboutSettingsView(showDemo: showDemo)
                }
            }
            .id(languageVersion)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
