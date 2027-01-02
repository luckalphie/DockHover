import SwiftUI

struct MetricsSettingsView: SettingsPane {
    @ObservedObject var preferences: AppPreferences

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                featureCard(icon: "chart.bar.xaxis",
                            title: DockHoverLanguage.text("Enable System Monitor"),
                            subtitle: DockHoverLanguage.text("Show CPU, memory, temperature, fan and network usage in the menu bar. Turning this off keeps your other settings."),
                            isOn: $preferences.metricsEnabled)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Visible metrics")
                    settingsCard {
                        Toggle(DockHoverLanguage.text("Show CPU usage"), isOn: $preferences.metricsShowCPU)
                            .font(.system(size: 13))
                        Divider().opacity(0.5)
                        Toggle(DockHoverLanguage.text("Show memory usage"), isOn: $preferences.metricsShowMemory)
                            .font(.system(size: 13))
                        Divider().opacity(0.5)
                        Toggle(DockHoverLanguage.text("Show temperature"), isOn: $preferences.metricsShowSensor)
                            .font(.system(size: 13))
                        Divider().opacity(0.5)
                        if AppleSMCTemperatureReader.deviceHasFan {
                            Toggle(DockHoverLanguage.text("Show fan speed"), isOn: $preferences.metricsShowFan)
                                .font(.system(size: 13))
                            Divider().opacity(0.5)
                        }
                        Toggle(DockHoverLanguage.text("Show network speed"), isOn: $preferences.metricsShowNetwork)
                            .font(.system(size: 13))
                    }
                }
                .disabled(!preferences.metricsEnabled)
                .opacity(preferences.metricsEnabled ? 1 : 0.5)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Memory display")
                    settingsCard {
                        Picker(DockHoverLanguage.text("Memory display"), selection: $preferences.metricsMemoryDisplay) {
                            Text(DockHoverLanguage.text("Percentage")).tag(MetricsMemoryDisplay.percent)
                            Text(DockHoverLanguage.text("Used / total")).tag(MetricsMemoryDisplay.usedTotal)
                        }
                        .pickerStyle(.segmented)
                        Text(DockHoverLanguage.text("Choose whether memory is shown as a percentage or as used and total capacity."))
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .disabled(!preferences.metricsEnabled)
                .opacity(preferences.metricsEnabled ? 1 : 0.5)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("How it works")
                    settingsCard {
                        Text(DockHoverLanguage.text("The menu bar item refreshes every second. Network speed covers physical network interfaces and excludes VPN tunnels."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Divider().opacity(0.5)
                        Text(DockHoverLanguage.text("Temperature is read from the Apple SMC sensors and averaged across CPU temperature sensors. When a value is unavailable the item shows —."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if AppleSMCTemperatureReader.deviceHasFan {
                            Divider().opacity(0.5)
                            Text(DockHoverLanguage.text("Fan speed is read from the Apple SMC and averaged across all fans. When a value is unavailable the item shows —."))
                                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .opacity(preferences.metricsEnabled ? 1 : 0.5)
            }
            .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 24)
        }
    }
}
