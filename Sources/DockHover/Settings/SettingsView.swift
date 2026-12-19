import AppKit
import Combine
import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general, preview, switcher, indicator, permissions, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return DockHoverLanguage.text("General")
        case .preview: return DockHoverLanguage.text("Window preview")
        case .switcher: return DockHoverLanguage.text("Window switcher")
        case .indicator: return DockHoverLanguage.text("Desktop indicator")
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
        case .permissions: return "hand.raised"
        case .about: return "info.circle"
        }
    }
}

final class SettingsSelection: ObservableObject {
    @Published fileprivate var section: SettingsSection = .preview

    func showAbout() { section = .about }
}

struct SettingsView: View {
    @ObservedObject var preferences: AppPreferences
    @ObservedObject var permissions: PermissionStore
    @ObservedObject var selection: SettingsSelection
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

            sidebarGroup(title: "Features", items: [.preview, .switcher, .indicator])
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
        if !preferences.previewEnabled && !preferences.switcherEnabled && !preferences.desktopIndicatorEnabled { return .secondary }
        if (preferences.previewEnabled || preferences.switcherEnabled) && !permissions.accessibility { return .orange }
        return .green
    }

    private var statusText: String {
        if !preferences.previewEnabled && !preferences.switcherEnabled && !preferences.desktopIndicatorEnabled {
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
                case .general: generalTab
                case .preview: previewTab
                case .switcher: switcherTab
                case .indicator: indicatorTab
                case .permissions: permissionsTab
                case .about: aboutTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - General tab

    private var generalTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Appearance")
                    settingsCard {
                        Picker(DockHoverLanguage.text("Theme"), selection: $preferences.appearance) {
                            Text(DockHoverLanguage.text("System Default")).tag(AppAppearance.system)
                            Text(DockHoverLanguage.text("Light")).tag(AppAppearance.light)
                            Text(DockHoverLanguage.text("Dark")).tag(AppAppearance.dark)
                        }
                        .pickerStyle(.segmented)
                        Text(DockHoverLanguage.text("Choose light or dark appearance, or follow the system. Changes apply immediately."))
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Language")
                    settingsCard {
                        Picker(DockHoverLanguage.text("App language"), selection: Binding(
                            get: { DockHoverLanguage.preference },
                            set: { DockHoverLanguage.preference = $0 }
                        )) {
                            Text(DockHoverLanguage.text("System Default")).tag("system")
                            Text(DockHoverLanguage.text("English")).tag("en")
                            Text(DockHoverLanguage.text("简体中文")).tag("zh-CN")
                        }
                        .pickerStyle(.segmented)
                        Text(DockHoverLanguage.text("Interface text updates immediately without restarting."))
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 24)
        }
    }

    // MARK: - Preview tab

    private var previewTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                featureCard(icon: "macwindow.on.rectangle",
                            title: DockHoverLanguage.text("Enable window preview"),
                            subtitle: DockHoverLanguage.text("Hover a Dock icon to preview its windows. Turning this off keeps your other settings."),
                            isOn: $preferences.previewEnabled)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Preview experience")
                    settingsCard {
                        Toggle(DockHoverLanguage.text("Cache foreground window images"), isOn: $preferences.cacheForegroundPreviews)
                            .font(.system(size: 13))
                        Text(DockHoverLanguage.text("Cache a window after it becomes foreground to reuse when Stage Manager hides it. Turning this off clears the cache."))
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Divider().opacity(0.5)
                        sliderRow(title: "Hover delay", value: $preferences.hoverDelay, range: 0.15...1.2, step: 0.05,
                                  display: DockHoverLanguage.format("%.2f s", preferences.hoverDelay))
                        Divider().opacity(0.5)
                        sliderRow(title: "Thumbnail width", value: $preferences.cardWidth, range: 180...320, step: 20,
                                  display: DockHoverLanguage.format("%d pt", Int32(preferences.cardWidth)))
                        Text(DockHoverLanguage.format("Previews keep the original window aspect ratio, with at most %d cards per page.", Int32(PreviewGeometry.maxColumns)))
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .disabled(!preferences.previewEnabled)
                .opacity(preferences.previewEnabled ? 1 : 0.5)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Excluded apps")
                    settingsCard {
                        TextField(DockHoverLanguage.text("One bundle ID per line, for example com.apple.Safari"), text: $preferences.excludedApplications, axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .lineLimit(3...4)
                            .padding(8)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                        Text(DockHoverLanguage.text("Excluded apps do not show hover previews. Changes save automatically."))
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .disabled(!preferences.previewEnabled)
                .opacity(preferences.previewEnabled ? 1 : 0.5)
            }
            .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 24)
        }
    }

    // MARK: - Switcher tab

    private var switcherTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                featureCard(icon: "rectangle.on.rectangle",
                            title: DockHoverLanguage.text("Enable window switcher"),
                            subtitle: DockHoverLanguage.text("Hold Command and press Tab to cycle through every window; release Command to switch."),
                            isOn: $preferences.switcherEnabled)

                if preferences.switcherEnabled && !permissions.accessibility {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(DockHoverLanguage.text("Command+Tab switching requires Accessibility permission."))
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(DockHoverLanguage.text("Grant Access")) { permissions.requestAccessibility() }
                            .controlSize(.small)
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Switcher appearance")
                    settingsCard {
                        Picker(DockHoverLanguage.text("Display style"), selection: $preferences.switcherDisplayMode) {
                            Text(DockHoverLanguage.text("List")).tag(SwitcherDisplayMode.list)
                            Text(DockHoverLanguage.text("Thumbnails")).tag(SwitcherDisplayMode.preview)
                        }
                        .pickerStyle(.segmented)
                        Text(DockHoverLanguage.text(
                            preferences.switcherDisplayMode == .list
                                ? "A compact text list of app names and window titles, paged with Command+Tab."
                                : "Show a window thumbnail for each candidate. Without Screen Recording permission it falls back to app icons and titles."
                        ))
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if preferences.switcherDisplayMode == .preview {
                            Divider().opacity(0.5)
                            Toggle(DockHoverLanguage.text("Show window thumbnails in switcher"), isOn: $preferences.switcherShowsThumbnails)
                                .font(.system(size: 13))
                            Text(DockHoverLanguage.text("When off, the switcher shows app icons and window titles. Without Screen Recording permission it falls back to titles automatically."))
                                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .disabled(!preferences.switcherEnabled)
                .opacity(preferences.switcherEnabled ? 1 : 0.5)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Window scope")
                    settingsCard {
                        Toggle(DockHoverLanguage.text("Show windows on other displays"),
                               isOn: $preferences.switcherShowsOtherDisplays)
                            .font(.system(size: 13))
                        Divider().opacity(0.5)
                        Toggle(DockHoverLanguage.text("Show windows on other desktops"),
                               isOn: $preferences.switcherShowsOtherDesktops)
                            .font(.system(size: 13))
                        Text(DockHoverLanguage.text("The switcher lists only windows on the current desktop by default. Enable these to include windows from other displays or desktops."))
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .disabled(!preferences.switcherEnabled)
                .opacity(preferences.switcherEnabled ? 1 : 0.5)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("How to use")
                    settingsCard {
                        shortcutRow(keys: ["⌘", "⇥"], text: "Hold Command and press Tab to move forward")
                        Divider().opacity(0.5)
                        shortcutRow(keys: ["⇧", "⌘", "⇥"], text: "Add Shift to move backward")
                        Divider().opacity(0.5)
                        shortcutRow(keys: ["esc"], text: "Cancel without switching")
                    }
                }
                .disabled(!preferences.switcherEnabled)
                .opacity(preferences.switcherEnabled ? 1 : 0.5)
            }
            .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 24)
        }
    }

    // MARK: - Desktop indicator tab

    private var indicatorTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                featureCard(icon: "number",
                            title: DockHoverLanguage.text("Enable desktop indicator"),
                            subtitle: DockHoverLanguage.text("Show the current desktop number in the menu bar. Click the number to see each desktop and the apps running on it."),
                            isOn: $preferences.desktopIndicatorEnabled)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("How it works")
                    settingsCard {
                        Text(DockHoverLanguage.text("Each display numbers its own desktops independently. The indicator follows the display under the pointer."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Divider().opacity(0.5)
                        Text(DockHoverLanguage.text("When a full-screen app is active, the indicator keeps the last desktop number."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Divider().opacity(0.5)
                        Text(DockHoverLanguage.text("Clicking a desktop activates a window on it to trigger the native sliding animation; empty desktops switch instantly."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .opacity(preferences.desktopIndicatorEnabled ? 1 : 0.5)
            }
            .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 24)
        }
    }

    // MARK: - Permissions tab

    private var permissionsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                permissionRow(title: DockHoverLanguage.text("Accessibility"),
                              subtitle: DockHoverLanguage.text("Identify Dock items and switch, minimize, or close windows."),
                              icon: "accessibility", granted: permissions.accessibility) {
                    permissions.requestAccessibility()
                }
                permissionRow(title: DockHoverLanguage.text("Screen Recording"),
                              subtitle: DockHoverLanguage.text("Generate window thumbnails. Titles can still be used to switch without access."),
                              icon: "rectangle.inset.filled.on.rectangle", granted: permissions.screenCapture) {
                    permissions.requestScreenCapture()
                }

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Startup")
                    settingsCard {
                        Toggle(DockHoverLanguage.text("Launch at login"), isOn: Binding(get: { preferences.launchAtLogin }, set: { preferences.setLaunchAtLogin($0) }))
                            .font(.system(size: 13))
                        if let message = preferences.loginMessage {
                            Text(message).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                settingsCard {
                    Label(DockHoverLanguage.text("Images stay on this Mac and are never uploaded or saved to disk."), systemImage: "lock.shield")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(DockHoverLanguage.text("Permission status is checked automatically. Quit and reopen DockHover if Screen Recording still has no effect."))
                        .font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Button(DockHoverLanguage.text("Refresh permissions")) { permissions.refresh() }
                    Spacer()
                    Button(DockHoverLanguage.text("Show sample preview")) { showDemo() }
                }
            }
            .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 24)
        }
    }

    // MARK: - About tab

    private var aboutTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 16) {
                    Image(nsImage: AppIcon.image(size: 128)).resizable().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DockHover").font(.system(size: 24, weight: .bold, design: .rounded))
                        Text(DockHoverLanguage.text("An entry point for every window."))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        Text(DockHoverLanguage.format("Version %@", AppVersion.displayWithBuild))
                            .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(.horizontal, 8).padding(.vertical, 3).background(.quaternary, in: Capsule())
                    }
                }

                settingsCard {
                    Text(DockHoverLanguage.text("DockHover adds window previews to the macOS Dock. Hover to inspect, click to switch, or minimize and close windows."))
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(DockHoverLanguage.text("This release targets macOS 27 and Apple silicon Macs first. Minimized windows, Stage Manager, multiple desktops, and special apps still need system-specific validation."))
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }

                settingsCard {
                    Label(DockHoverLanguage.text("Secure input limitation"), systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12, weight: .semibold))
                    Text(DockHoverLanguage.text("During secure input (for example a login password field), macOS filters global keyboard events. Command+Tab may open the system switcher instead of DockHover, and arrow keys or Escape may not work."))
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(DockHoverLanguage.text("See the README for details."))
                        .font(.system(size: 11)).foregroundStyle(.tertiary)
                }

                settingsCard {
                    Label(DockHoverLanguage.text("Clear in-memory thumbnails on lock or pause"), systemImage: "memorychip")
                    Label(DockHoverLanguage.text("Operate windows through system interfaces only"), systemImage: "macwindow")
                    Label(DockHoverLanguage.text("GitHub Releases is accessed only when you check for updates manually"), systemImage: "arrow.triangle.2.circlepath")
                }
                .font(.system(size: 12)).foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Button { UpdateChecker.shared.checkForUpdates(nil) } label: {
                        Label(DockHoverLanguage.text("Check for Updates…"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button { showDemo() } label: {
                        Label(DockHoverLanguage.text("Show sample preview"), systemImage: "eye")
                    }
                    Spacer()
                }
            }
            .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 24)
        }
    }

    // MARK: - Shared components

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(DockHoverLanguage.text(text))
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) { content() }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground)
    }

    private func featureCard(icon: String, title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary)
                .frame(width: 40, height: 40)
                .background((isOn.wrappedValue ? Color.accentColor : Color.secondary).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch).accessibilityLabel(title)
        }
        .padding(16)
        .background(cardBackground)
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, display: String) -> some View {
        HStack(spacing: 10) {
            Text(DockHoverLanguage.text(title)).font(.system(size: 13))
            Spacer(minLength: 8)
            Slider(value: value, in: range, step: step).frame(width: 170)
            Text(display).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
        }
    }

    private func shortcutRow(keys: [String], text: String) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    Text(key)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .padding(.horizontal, 6)
                        .frame(minWidth: 22, minHeight: 22)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                }
            }
            Text(DockHoverLanguage.text(text)).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    private func permissionRow(title: String, subtitle: String, icon: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon).font(.system(size: 22)).foregroundStyle(.blue).frame(width: 32)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if granted {
                Label(DockHoverLanguage.text("Granted"), systemImage: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(.green)
            } else {
                Button(DockHoverLanguage.text("Grant Access"), action: action).controlSize(.small)
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }
}
