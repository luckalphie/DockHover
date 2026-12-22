import AppKit
import Combine
import SwiftUI

struct SettingsView: View {
    /// 所有设置页的元数据唯一来源；新增功能时只需在此追加一条。
    static let tabs: [SettingsTab] = [
        SettingsTab(section: .preview, group: .features,
                    titleKey: "Window Preview",
                    subtitleKey: "Hover a Dock icon to preview its windows.",
                    symbol: "macwindow.on.rectangle",
                    isEnabled: \.previewEnabled),
        SettingsTab(section: .switcher, group: .features,
                    titleKey: "Window Switcher",
                    subtitleKey: "Switch between all windows with Cmd+Tab.",
                    symbol: "rectangle.on.rectangle",
                    isEnabled: \.switcherEnabled),
        SettingsTab(section: .launcher, group: .features,
                    titleKey: "Launcher",
                    subtitleKey: "Full-screen app grid with search, folders and drag-and-drop arrangement.",
                    symbol: "square.grid.3x3",
                    isEnabled: \.launcherEnabled),
        SettingsTab(section: .indicator, group: .features,
                    titleKey: "Desktop Indicator",
                    subtitleKey: "Show the current desktop number in the menu bar and the corner of each display.",
                    symbol: "number",
                    isEnabled: \.desktopIndicatorEnabled),
        SettingsTab(section: .metrics, group: .features,
                    titleKey: "System Monitor",
                    subtitleKey: "Show CPU, memory, temperature and network metrics in the menu bar.",
                    symbol: "chart.bar.xaxis",
                    isEnabled: \.metricsEnabled),
        SettingsTab(section: .clipboard, group: .features,
                    titleKey: "Clipboard History",
                    subtitleKey: "Browse and search copied text from the menu bar.",
                    symbol: "list.clipboard",
                    isEnabled: \.clipboardHistoryEnabled),
        SettingsTab(section: .general, group: .other,
                    titleKey: "General",
                    subtitleKey: "Appearance and language.",
                    symbol: "gearshape",
                    isEnabled: nil),
        SettingsTab(section: .permissions, group: .other,
                    titleKey: "Permissions",
                    subtitleKey: "Manage system access and startup options.",
                    symbol: "hand.raised",
                    isEnabled: nil),
        SettingsTab(section: .about, group: .other,
                    titleKey: "About",
                    subtitleKey: "About this app and updates.",
                    symbol: "info.circle",
                    isEnabled: nil),
    ]

    private let context: SettingsContext
    @ObservedObject private var preferences: AppPreferences
    @ObservedObject private var permissions: PermissionStore
    @ObservedObject private var selection: SettingsSelection
    @State private var languageVersion = 0

    init(context: SettingsContext) {
        self.context = context
        _preferences = ObservedObject(wrappedValue: context.preferences)
        _permissions = ObservedObject(wrappedValue: context.permissions)
        _selection = ObservedObject(wrappedValue: context.selection)
    }

    private var section: SettingsSection { selection.section }
    private var currentTab: SettingsTab {
        Self.tabs.first { $0.section == section } ?? Self.tabs[0]
    }
    private var anyFeatureEnabled: Bool {
        Self.tabs.contains { $0.enabled(in: preferences) == true }
    }

    var body: some View {
        // 读取语言版本号以注册依赖：语言变化时正文重新取值，无需重启且不重置当前 tab。
        let _ = languageVersion
        return HStack(spacing: 0) {
            sidebar
                .frame(width: 232)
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

            ForEach(SettingsGroup.allCases) { group in
                sidebarGroup(group)
            }

            Spacer(minLength: 12)
            sidebarStatus
        }
    }

    private func sidebarGroup(_ group: SettingsGroup) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(DockHoverLanguage.text(group.titleKey))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 10).padding(.bottom, 4)
            ForEach(Self.tabs.filter { $0.group == group }) { tab in
                sidebarItem(tab)
            }
        }
        .padding(.horizontal, 10).padding(.bottom, 18)
    }

    private func sidebarItem(_ tab: SettingsTab) -> some View {
        let selected = section == tab.section
        let featureState = tab.enabled(in: preferences)
        return Button { selection.show(tab.section) } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(tab.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.82))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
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
        .accessibilityLabel(tab.title)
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
        if !anyFeatureEnabled { return .secondary }
        if (preferences.previewEnabled || preferences.switcherEnabled) && !permissions.accessibility { return .orange }
        return .green
    }

    private var statusText: String {
        if !anyFeatureEnabled {
            return DockHoverLanguage.text("All features are off")
        }
        if (preferences.previewEnabled || preferences.switcherEnabled) && !permissions.accessibility {
            return DockHoverLanguage.text("Waiting for Accessibility permission")
        }
        if !preferences.previewEnabled {
            return DockHoverLanguage.text("Window Preview is off")
        }
        return DockHoverLanguage.text("Running in the menu bar")
    }

    // MARK: - Detail

    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(currentTab.title).font(.system(size: 22, weight: .semibold))
                Text(currentTab.subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 26).padding(.top, 22).padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider().opacity(0.6)
            Group {
                switch section {
                case .general: GeneralSettingsView(preferences: context.preferences)
                case .preview: PreviewSettingsView(preferences: context.preferences)
                case .switcher: SwitcherSettingsView(preferences: context.preferences, permissions: context.permissions)
                case .indicator: IndicatorSettingsView(preferences: context.preferences)
                case .clipboard: ClipboardSettingsView(preferences: context.preferences, clipboard: context.clipboard, options: context.clipboard.options)
                case .launcher: LauncherSettingsView(preferences: context.preferences, launcher: context.launcher)
                case .metrics: MetricsSettingsView(preferences: context.preferences)
                case .permissions: PermissionsSettingsView(preferences: context.preferences, permissions: context.permissions, showDemo: context.showDemo)
                case .about: AboutSettingsView(showDemo: context.showDemo)
                }
            }
            .id(languageVersion)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
