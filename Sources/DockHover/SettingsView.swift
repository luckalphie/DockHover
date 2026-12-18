import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var preferences: AppPreferences
    @ObservedObject var permissions: PermissionStore
    @State private var tab = 0
    var showDemo: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: AppIcon.image(size: 128)).resizable().frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 5) {
                    Text("DockHover").font(.system(size: 25, weight: .bold, design: .rounded))
                    Text(DockHoverLanguage.text("Hover to preview, click to switch windows.")).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Text(DockHoverLanguage.format("Preview build %@", AppVersion.display)).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 9).padding(.vertical, 5).background(.quaternary, in: Capsule())
            }.padding(24)
            Divider()
            TabView(selection: $tab) {
                permissionsTab.tabItem { Label(DockHoverLanguage.text("Permissions"), systemImage: "hand.raised") }.tag(0)
                generalTab.tabItem { Label(DockHoverLanguage.text("General"), systemImage: "slider.horizontal.3") }.tag(1)
                aboutTab.tabItem { Label(DockHoverLanguage.text("About"), systemImage: "info.circle") }.tag(2)
            }.padding(20)
            Divider()
            HStack(spacing: 7) {
                Circle().fill(preferences.isPaused ? .orange : (permissions.accessibility ? .green : .orange)).frame(width: 6, height: 6)
                Text(preferences.isPaused ? DockHoverLanguage.text("Preview paused") : (permissions.accessibility ? DockHoverLanguage.text("Running in the menu bar") : DockHoverLanguage.text("Waiting for Accessibility permission")))
                Spacer()
                Text(DockHoverLanguage.text("Native Swift · Apple Silicon")).foregroundStyle(.tertiary)
            }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.vertical, 13)
        }
        .frame(width: 560, height: 580)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var permissionsTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(DockHoverLanguage.text("Your windows, at your fingertips")).font(.system(size: 19, weight: .semibold))
                Text(DockHoverLanguage.text("After granting access, hover a running app in the Dock."))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }.padding(.top, 14)
            permissionRow(title: DockHoverLanguage.text("Accessibility"), subtitle: DockHoverLanguage.text("Identify Dock items and switch, minimize, or close windows."), icon: "accessibility", granted: permissions.accessibility) {
                permissions.requestAccessibility()
            }
            permissionRow(title: DockHoverLanguage.text("Screen Recording"), subtitle: DockHoverLanguage.text("Generate window thumbnails. Titles can still be used to switch without access."), icon: "rectangle.inset.filled.on.rectangle", granted: permissions.screenCapture) {
                permissions.requestScreenCapture()
            }
            Label(DockHoverLanguage.text("Images stay on this Mac and are never uploaded or saved to disk."), systemImage: "lock.shield")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            Text(DockHoverLanguage.text("Permission status is checked automatically. Quit and reopen DockHover if Screen Recording still has no effect."))
                .font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack {
                Button(DockHoverLanguage.text("Refresh permissions")) { permissions.refresh() }
                Spacer()
                Button(DockHoverLanguage.text("Show sample preview")) { showDemo() }
            }
        }.padding(16)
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
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
    }

    private var generalTab: some View {
        Form {
            Section {
                Toggle(DockHoverLanguage.text("Pause Dock hover preview"), isOn: $preferences.isPaused)
                Toggle(DockHoverLanguage.text("Launch at login"), isOn: Binding(get: { preferences.launchAtLogin }, set: { preferences.setLaunchAtLogin($0) }))
                if let message = preferences.loginMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
            }
            Section(DockHoverLanguage.text("Preview experience")) {
                Toggle(DockHoverLanguage.text("Cache foreground window images"), isOn: $preferences.cacheForegroundPreviews)
                Text(DockHoverLanguage.text("Cache a window after it becomes foreground to reuse when Stage Manager hides it. Turning this off clears the cache."))
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent(DockHoverLanguage.text("Hover delay")) {
                    Slider(value: $preferences.hoverDelay, in: 0.15...1.2, step: 0.05).frame(width: 180)
                    Text(DockHoverLanguage.format("%.2f s", preferences.hoverDelay)).monospacedDigit().frame(width: 62, alignment: .trailing)
                }
                LabeledContent(DockHoverLanguage.text("Thumbnail width")) {
                    Slider(value: $preferences.cardWidth, in: 180...320, step: 20).frame(width: 180)
                    Text(DockHoverLanguage.format("%d pt", Int32(preferences.cardWidth))).monospacedDigit().frame(width: 62, alignment: .trailing)
                }
                Text(DockHoverLanguage.format("Previews keep the original window aspect ratio, with at most %d cards per page.", Int32(PreviewGeometry.maxColumns)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(DockHoverLanguage.text("Excluded apps")) {
                TextField(DockHoverLanguage.text("One bundle ID per line, for example com.apple.Safari"), text: $preferences.excludedApplications, axis: .vertical)
                    .lineLimit(3...4).font(.system(size: 11, design: .monospaced))
                Text(DockHoverLanguage.text("Excluded apps do not show hover previews. Changes save automatically."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }

    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(DockHoverLanguage.text("An entry point for every window.")).font(.system(size: 19, weight: .semibold)).padding(.top, 14)
            Text(DockHoverLanguage.text("DockHover adds window previews to the macOS Dock. Hover to inspect, click to switch, or minimize and close windows."))
            Text(DockHoverLanguage.text("This release targets macOS 27 and Apple silicon Macs first. Minimized windows, Stage Manager, multiple desktops, and special apps still need system-specific validation."))
            Label(DockHoverLanguage.text("GitHub Releases is accessed only when you check for updates manually"), systemImage: "arrow.triangle.2.circlepath")
            Label(DockHoverLanguage.text("Clear in-memory thumbnails on lock or pause"), systemImage: "memorychip")
            Label(DockHoverLanguage.text("Operate windows through system interfaces only"), systemImage: "macwindow")
            Spacer()
            Button(DockHoverLanguage.text("Show sample preview")) { showDemo() }
        }.font(.system(size: 12)).foregroundStyle(.secondary).padding(16)
    }
}
