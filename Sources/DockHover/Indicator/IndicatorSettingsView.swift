import SwiftUI

struct IndicatorSettingsView: SettingsPane {
    @ObservedObject var preferences: AppPreferences
    @State private var autoRearrangesSpaces = DesktopOrderPreference.autoRearranges

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                featureCard(icon: "number",
                            title: DockHoverLanguage.text("Enable Desktop Indicator"),
                            subtitle: DockHoverLanguage.text("Show the current desktop number in the menu bar, in the bottom-right corner of every display, or both. Click the menu bar number to see each desktop and the apps running on it."),
                            isOn: $preferences.desktopIndicatorEnabled)

                if preferences.desktopIndicatorEnabled && autoRearrangesSpaces {
                    autoRearrangeWarning
                }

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
                        Text(DockHoverLanguage.text("Clicking a desktop or full-screen app activates its window to trigger the native sliding animation; empty desktops switch instantly."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .opacity(preferences.desktopIndicatorEnabled ? 1 : 0.5)
            }
            .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 24)
        }
        .onAppear { refreshDesktopOrderPreference() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshDesktopOrderPreference()
        }
        .onReceive(DistributedNotificationCenter.default().publisher(for: .init("com.apple.dock.prefchanged"))) { _ in
            refreshDesktopOrderPreference()
        }
    }

    /// 系统开启「根据最近使用情况自动重新排列空间」时，桌面顺序会在切换后突然变化，
    /// 在这里常驻说明原因并提供直达调度中心设置的入口。
    private var autoRearrangeWarning: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.orange)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 6) {
                Text(DockHoverLanguage.text("Desktop numbers may change with use"))
                    .font(.system(size: 13, weight: .semibold))
                Text(DockHoverLanguage.text("macOS is set to rearrange Spaces based on most recent use. After you switch desktops, macOS may change their order, so desktop numbers and the menu list can change suddenly. Turn off “Rearrange Spaces based on most recent use” in Mission Control settings to keep desktop numbers fixed."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(DockHoverLanguage.text("Open Mission Control Settings")) {
                    DesktopOrderPreference.openSystemSettings()
                }
                .controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.5))
    }

    private func refreshDesktopOrderPreference() {
        let latest = DesktopOrderPreference.autoRearranges
        if latest != autoRearrangesSpaces { autoRearrangesSpaces = latest }
    }
}
