import SwiftUI

struct IndicatorSettingsView: SettingsPane {
    @ObservedObject var preferences: AppPreferences

    var body: some View {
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
}
