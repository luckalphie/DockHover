import SwiftUI

struct PermissionsSettingsView: SettingsPane {
    @ObservedObject var preferences: AppPreferences
    @ObservedObject var permissions: PermissionStore
    let showDemo: () -> Void

    var body: some View {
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
}
