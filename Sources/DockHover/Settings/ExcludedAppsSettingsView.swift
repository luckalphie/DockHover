import SwiftUI

struct ExcludedAppsSettingsView: SettingsPane {
    @Binding var excludedApplications: String
    let descriptionKey: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Excluded apps")
            settingsCard {
                Text(DockHoverLanguage.text(descriptionKey))
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider().opacity(0.5)
                if excludedBundleIDs.isEmpty {
                    Text(DockHoverLanguage.text("No excluded apps"))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    ForEach(excludedBundleIDs, id: \.self) { bundleID in
                        HStack {
                            Text(AppPicker.displayName(forBundleID: bundleID))
                                .font(.system(size: 12))
                            Spacer()
                            Button(DockHoverLanguage.text("Remove")) {
                                removeExcludedApp(bundleID)
                            }
                            .controlSize(.small)
                        }
                        Divider().opacity(0.5)
                    }
                }
                HStack {
                    Spacer()
                    Button(DockHoverLanguage.text("Add app…")) {
                        addExcludedApps()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var excludedBundleIDs: [String] {
        WindowFilter.excludedBundleIDs(from: excludedApplications).sorted()
    }

    private func addExcludedApps() {
        let picked = AppPicker.chooseBundleIDs()
        guard !picked.isEmpty else { return }
        var ids = WindowFilter.excludedBundleIDs(from: excludedApplications)
        for bundleID in picked { ids.insert(bundleID) }
        excludedApplications = ids.sorted().joined(separator: "\n")
    }

    private func removeExcludedApp(_ bundleID: String) {
        var ids = WindowFilter.excludedBundleIDs(from: excludedApplications)
        ids.remove(bundleID)
        excludedApplications = ids.sorted().joined(separator: "\n")
    }
}
