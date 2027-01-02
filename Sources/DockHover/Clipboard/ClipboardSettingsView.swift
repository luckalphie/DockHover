import SwiftUI

struct ClipboardSettingsView: SettingsPane {
    @ObservedObject var preferences: AppPreferences
    @ObservedObject var clipboard: ClipboardController
    @ObservedObject var options: ClipboardOptions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                featureCard(icon: "list.clipboard",
                            title: DockHoverLanguage.text("Enable Clipboard History"),
                            subtitle: DockHoverLanguage.text("Record copied text and browse, search, or copy it again from the menu bar."),
                            isOn: $preferences.clipboardHistoryEnabled)

                featureCard(icon: "keyboard",
                            title: DockHoverLanguage.text("Quick Paste (⌥V)"),
                            subtitle: DockHoverLanguage.text("Press ⌥V to open a compact list near the cursor; pick an item with ↑↓ and press Return to paste it directly into the current input field."),
                            isOn: $preferences.clipboardQuickPasteEnabled)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("How it works")
                    settingsCard {
                        Text(DockHoverLanguage.text("Records copied text locally."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Divider().opacity(0.5)
                        Text(DockHoverLanguage.text("Copied images are recorded in a separate Images tab and saved as PNG files on this Mac."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Divider().opacity(0.5)
                        Text(DockHoverLanguage.text("Passwords and concealed pasteboard content are skipped."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Divider().opacity(0.5)
                        Text(DockHoverLanguage.text("Click the clipboard icon in the menu bar to browse, search and copy again. Hover Favorites to open the favorites list beside the panel; right-click an item to favorite or delete it. Favorites stay in the clipboard list and are deduplicated separately."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Divider().opacity(0.5)
                        Text(DockHoverLanguage.text("Keyboard shortcuts: ⌘F favorites the selected item, ⌘⌫ deletes it."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Divider().opacity(0.5)
                        HStack {
                            Text(DockHoverLanguage.text("Maximum length per item (longer text is not recorded)"))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                            Spacer()
                            Picker("", selection: $options.maxItemLength) {
                                ForEach(ClipboardOptions.maxLengthOptions, id: \.self) { value in
                                    Text(lengthLabel(value)).tag(value)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 110)
                        }
                        Divider().opacity(0.5)
                        HStack {
                            Text(DockHoverLanguage.text("History items"))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                            Spacer()
                            Picker("", selection: $options.maxHistoryItems) {
                                ForEach(ClipboardOptions.historyLimitOptions, id: \.self) { value in
                                    Text("\(value)").tag(value)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 110)
                        }
                        Divider().opacity(0.5)
                        HStack {
                            Text(DockHoverLanguage.text("Favorite items"))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                            Spacer()
                            Picker("", selection: $options.maxFavoriteItems) {
                                ForEach(ClipboardOptions.favoriteLimitOptions, id: \.self) { value in
                                    Text("\(value)").tag(value)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 110)
                        }
                        Divider().opacity(0.5)
                        HStack {
                            Text(DockHoverLanguage.text("Image items"))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                            Spacer()
                            Picker("", selection: $options.maxImageItems) {
                                ForEach(ClipboardOptions.imageLimitOptions, id: \.self) { value in
                                    Text("\(value)").tag(value)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 110)
                        }
                        Divider().opacity(0.5)
                        HStack {
                            Text(DockHoverLanguage.format("Saved items: %d", Int32(clipboard.items.count)))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                            Spacer()
                            Button(DockHoverLanguage.text("Clear history")) {
                                clipboard.clearHistory()
                            }
                            .controlSize(.small)
                            .disabled(clipboard.items.isEmpty)
                        }
                        Divider().opacity(0.5)
                        HStack {
                            Text(DockHoverLanguage.format("Saved images: %d", Int32(clipboard.images.count)))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                            Spacer()
                            Button(DockHoverLanguage.text("Clear images")) {
                                clipboard.clearImages()
                            }
                            .controlSize(.small)
                            .disabled(clipboard.images.isEmpty)
                        }
                    }
                }
                .opacity(preferences.clipboardHistoryEnabled ? 1 : 0.5)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Ignored apps")
                    settingsCard {
                        Text(DockHoverLanguage.text("Copies from these apps are not recorded."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Divider().opacity(0.5)
                        if options.ignoredBundleIDs.isEmpty {
                            Text(DockHoverLanguage.text("No ignored apps"))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        } else {
                            ForEach(options.ignoredBundleIDs, id: \.self) { bundleID in
                                HStack {
                                    Text(options.displayName(forBundleID: bundleID))
                                        .font(.system(size: 12))
                                    Spacer()
                                    Button(DockHoverLanguage.text("Remove")) {
                                        options.removeIgnoredApp(bundleID)
                                    }
                                    .controlSize(.small)
                                }
                                Divider().opacity(0.5)
                            }
                        }
                        HStack {
                            Spacer()
                            Button(DockHoverLanguage.text("Add app…")) {
                                chooseApps()
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .opacity(preferences.clipboardHistoryEnabled ? 1 : 0.5)
            }
            .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 24)
        }
    }

    private func lengthLabel(_ value: Int) -> String {
        switch value {
        case 1_000_000: return "1 MB"
        case 100_000: return "100 KB"
        default: return "10 KB"
        }
    }

    private func chooseApps() {
        for bundleID in AppPicker.chooseBundleIDs() {
            options.addIgnoredApp(bundleID)
        }
    }
}
