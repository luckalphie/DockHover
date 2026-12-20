import LauncherShared
import SwiftUI

struct LauncherSettingsView: SettingsPane {
    @ObservedObject var preferences: AppPreferences
    @ObservedObject var launcher: LauncherController
    @State private var confirmsReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                featureCard(icon: "square.grid.3x3",
                            title: DockHoverLanguage.text("Enable launcher"),
                            subtitle: DockHoverLanguage.text("Full-screen app grid with search, folders and drag-and-drop arrangement."),
                            isOn: $preferences.launcherEnabled)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("How it works")
                    settingsCard {
                        Text(DockHoverLanguage.text("Show a launcher icon in the Dock when enabled. Right-click the Dock icon and choose Keep in Dock, then drag it to any position; click the icon to open the launcher."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Divider().opacity(0.5)
                        HStack {
                            Circle()
                                .fill(launcher.isRunning ? Color.green : Color.secondary.opacity(0.4))
                                .frame(width: 6, height: 6)
                            Text(DockHoverLanguage.text(launcher.isRunning ? "Launcher is running" : "Launcher is not running"))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                            Spacer()
                            Button(DockHoverLanguage.text("Open launcher")) {
                                launcher.openLauncher()
                            }
                            .controlSize(.small)
                            .disabled(!preferences.launcherEnabled)
                        }
                        if let error = launcher.lastError {
                            Text(error)
                                .font(.system(size: 11)).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .opacity(preferences.launcherEnabled ? 1 : 0.5)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Launcher settings")
                    settingsCard {
                        HStack {
                            Text(DockHoverLanguage.text("Grid display area"))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                            Spacer()
                            Picker(DockHoverLanguage.text("Grid display area"), selection: $launcher.gridDisplayMode) {
                                ForEach(LauncherDisplayMode.allCases) { mode in
                                    Text(gridTitle(mode)).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 130)
                        }
                        Divider().opacity(0.5)
                        HStack {
                            Text(DockHoverLanguage.text("Launcher shortcut"))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                            Spacer()
                            Picker(DockHoverLanguage.text("Launcher shortcut"), selection: $launcher.shortcut) {
                                ForEach(LauncherShortcutPreset.allCases) { preset in
                                    Text(shortcutTitle(preset)).tag(preset)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 130)
                        }
                        Divider().opacity(0.5)
                        HStack {
                            Text(DockHoverLanguage.text(launcher.status?.isManuallyArranged == true ? "Arrangement: manual" : "Arrangement: default"))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                            Spacer()
                            Button(DockHoverLanguage.text("Refresh applications")) {
                                launcher.refreshApplications()
                            }
                            .controlSize(.small)
                            Button(DockHoverLanguage.text("Restore default arrangement")) {
                                confirmsReset = true
                            }
                            .controlSize(.small)
                        }
                        Divider().opacity(0.5)
                        if let hidden = launcher.status?.hiddenApplications, !hidden.isEmpty {
                            ForEach(hidden) { app in
                                HStack {
                                    Text(app.name)
                                        .font(.system(size: 12))
                                    Spacer()
                                    Button(DockHoverLanguage.format("Restore %@", app.name)) {
                                        launcher.restoreHiddenApplication(id: app.id)
                                    }
                                    .controlSize(.small)
                                }
                                if app.id != hidden.last?.id {
                                    Divider().opacity(0.5)
                                }
                            }
                        } else {
                            Text(DockHoverLanguage.text("No hidden applications"))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        if let warning = launcher.status?.catalogWarning {
                            Text(warning)
                                .font(.system(size: 11)).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .opacity(preferences.launcherEnabled ? 1 : 0.5)
                .disabled(!preferences.launcherEnabled || !launcher.isRunning)
            }
            .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 24)
        }
        .confirmationDialog(DockHoverLanguage.text("Restore default organization?"), isPresented: $confirmsReset, titleVisibility: .visible) {
            Button(DockHoverLanguage.text("Restore default"), role: .destructive) {
                launcher.resetLayout()
            }
            Button(DockHoverLanguage.text("Cancel"), role: .cancel) {}
        } message: {
            Text(DockHoverLanguage.text("This reorganizes apps by default rules but keeps hidden apps."))
        }
        .onAppear { launcher.refreshStatus() }
    }

    private func gridTitle(_ mode: LauncherDisplayMode) -> String {
        switch mode {
        case .fullScreen: return DockHoverLanguage.text("Full screen")
        case .macBook14: return DockHoverLanguage.text("14-inch")
        case .macBook16: return DockHoverLanguage.text("16-inch")
        case .display24: return DockHoverLanguage.text("24-inch")
        case .display27: return DockHoverLanguage.text("27-inch")
        }
    }

    private func shortcutTitle(_ preset: LauncherShortcutPreset) -> String {
        let space = DockHoverLanguage.text("Space")
        switch preset {
        case .controlOptionSpace: return "⌃⌥" + space
        case .commandShiftSpace: return "⇧⌘" + space
        case .optionSpace: return "⌥" + space
        case .disabled: return DockHoverLanguage.text("Shortcut disabled")
        }
    }
}
