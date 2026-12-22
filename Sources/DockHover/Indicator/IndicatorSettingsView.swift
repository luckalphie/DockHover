import SwiftUI

struct IndicatorSettingsView: SettingsPane {
    @ObservedObject var preferences: AppPreferences

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                featureCard(icon: "number",
                            title: DockHoverLanguage.text("Enable Desktop Indicator"),
                            subtitle: DockHoverLanguage.text("Show the current desktop number in the menu bar, in the bottom-right corner of every display, or both. Click the menu bar number to see each desktop and the apps running on it."),
                            isOn: $preferences.desktopIndicatorEnabled)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Display")
                    settingsCard {
                        Toggle(DockHoverLanguage.text("Show in the menu bar"),
                               isOn: $preferences.desktopIndicatorMenuBar)
                            .toggleStyle(.switch)
                            .font(.system(size: 13, weight: .medium))
                        Divider().opacity(0.5)
                        Toggle(DockHoverLanguage.text("Show desktop number in the bottom-right corner of each display"),
                               isOn: $preferences.desktopIndicatorCornerBadge)
                            .toggleStyle(.switch)
                            .font(.system(size: 13, weight: .medium))
                        Text(DockHoverLanguage.text("Both locations can be enabled at the same time. Each display shows its own desktop number in the bottom-right corner, aligned with the Dock. The badge uses a black background at 70% transparency with an opaque white number and a black outline, sits behind windows and desktop icons, ignores clicks, and never blocks content. Corner badges hide while a full-screen app is active and when the Dock is set to hide automatically."))
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .disabled(!preferences.desktopIndicatorEnabled)
                .opacity(preferences.desktopIndicatorEnabled ? 1 : 0.5)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("How it works")
                    settingsCard {
                        Text(DockHoverLanguage.text("Each display numbers its own desktops independently. The menu bar item follows the display under the pointer, while corner badges show each display's own number."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Divider().opacity(0.5)
                        Text(DockHoverLanguage.text("When a full-screen app is active, the menu bar item keeps the last desktop number; corner badges are hidden."))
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
}
