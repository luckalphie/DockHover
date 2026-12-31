import SwiftUI

struct PreviewSettingsView: SettingsPane {
    @ObservedObject var preferences: AppPreferences

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                featureCard(icon: "macwindow.on.rectangle",
                            title: DockHoverLanguage.text("Enable Window Preview"),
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
            }
            .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 24)
        }
    }

}
