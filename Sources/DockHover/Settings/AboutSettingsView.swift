import SwiftUI

struct AboutSettingsView: SettingsPane {
    let showDemo: () -> Void

    var body: some View {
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
                        Text(DockHoverLanguage.text("Copyright © 2026 luckalphie · GPL-3.0"))
                            .font(.system(size: 10)).foregroundStyle(.tertiary)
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
                    Text(DockHoverLanguage.text("During secure input (for example a login password field), macOS filters global keyboard events. Cmd+Tab may open the system switcher instead of DockHover, and arrow keys or Escape may not work."))
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(DockHoverLanguage.text("See the README for details."))
                        .font(.system(size: 11)).foregroundStyle(.tertiary)
                }

                settingsCard {
                    Label(DockHoverLanguage.text("Clear in-memory thumbnails on lock or pause"), systemImage: "memorychip")
                    Label(DockHoverLanguage.text("Operate windows through system interfaces only"), systemImage: "macwindow")
                    Label(DockHoverLanguage.text("GitHub Releases is accessed only when you check for updates manually"), systemImage: "arrow.triangle.2.circlepath")
                    Link(destination: URL(string: "https://github.com/luckalphie/DockHover")!) {
                        Label(DockHoverLanguage.text("View project on GitHub"), systemImage: "link")
                    }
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
}
