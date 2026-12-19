import SwiftUI

struct GeneralSettingsView: SettingsPane {
    @ObservedObject var preferences: AppPreferences

    var body: some View {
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
}
