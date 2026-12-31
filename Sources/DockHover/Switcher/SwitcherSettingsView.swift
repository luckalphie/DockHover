import SwiftUI

struct SwitcherSettingsView: SettingsPane {
    @ObservedObject var preferences: AppPreferences
    @ObservedObject var permissions: PermissionStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                featureCard(icon: "rectangle.on.rectangle",
                            title: DockHoverLanguage.text("Enable Window Switcher"),
                            subtitle: DockHoverLanguage.text("Hold Command and press Tab to cycle through matching windows. Release Command to switch."),
                            isOn: $preferences.switcherEnabled)

                if preferences.switcherEnabled && !permissions.accessibility {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(DockHoverLanguage.text("Cmd+Tab switching requires Accessibility permission."))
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
                            Text(DockHoverLanguage.text("Thumbnails")).tag(SwitcherDisplayMode.preview)
                            Text(DockHoverLanguage.text("List")).tag(SwitcherDisplayMode.list)
                        }
                        .pickerStyle(.segmented)
                        Text(DockHoverLanguage.text(
                            preferences.switcherDisplayMode == .list
                                ? "A compact text list of app names and window titles, paged with Cmd+Tab."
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
                        Text(DockHoverLanguage.text("By default, the switcher uses the current desktop on the display under the pointer when you first press Cmd+Tab."))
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

                ExcludedAppsSettingsView(
                    excludedApplications: $preferences.switcherExcludedApplications,
                    descriptionKey: "Excluded apps are skipped by the window switcher."
                )
            }
            .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 24)
        }
    }
}
