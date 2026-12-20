import AppKit
import SwiftUI

struct ClipboardPanelView: View {
    @ObservedObject var controller: ClipboardController
    @FocusState private var searchFocused: Bool
    @State private var favoriteTriggerHovered = false

    private static let topAnchorID = "clipboard-list-top"
    private var favoriteItems: [ClipboardItem] { controller.pinnedItems }
    private var recentItems: [ClipboardItem] { controller.recentItems }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider().opacity(0.6)
            if favoriteItems.isEmpty && recentItems.isEmpty {
                emptyState
            } else {
                itemList
            }
            Divider().opacity(0.6)
            footer
        }
        .frame(width: ClipboardLayout.panelWidth, height: controller.currentPanelHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.14)))
        .task {
            try? await Task.sleep(for: .milliseconds(60))
            searchFocused = true
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField(DockHoverLanguage.text("Search clipboard history"), text: $controller.query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searchFocused)
            if !controller.query.isEmpty {
                Button {
                    controller.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(DockHoverLanguage.text("Clear search"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var itemList: some View {
        VStack(spacing: 0) {
            // 收藏入口固定在顶部，不随列表滚动。
            if !favoriteItems.isEmpty {
                favoriteTriggerRow
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
                    .padding(.bottom, 2)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        Color.clear
                            .frame(height: 0)
                            .id(Self.topAnchorID)
                        ForEach(Array(recentItems.enumerated()), id: \.element.id) { index, item in
                            let favorite = controller.isPinned(item)
                            ClipboardRow(item: item,
                                         index: index + 1,
                                         selected: index == controller.selectedIndex,
                                         isFavorite: favorite,
                                         favoriteIcon: favorite ? "star.fill" : "star",
                                         favoriteHelp: DockHoverLanguage.text(favorite ? "Unfavorite" : "Favorite"),
                                         availableWidth: ClipboardLayout.rowTextAvailableWidth(listWidth: ClipboardLayout.panelWidth),
                                         onCopy: { controller.copy(item) },
                                         onToggleFavorite: { controller.togglePin(item) },
                                         onDelete: { controller.remove(item) },
                                         onShowTooltip: { controller.scheduleTooltip($0) },
                                         onCancelTooltip: { controller.cancelTooltip() })
                                .id(item.id)
                        }
                    }
                    .padding(4)
                }
                .onChange(of: controller.scrollResetToken) { _, _ in
                    // 每次打开面板都把滚动条回到最顶部。
                    proxy.scrollTo(Self.topAnchorID, anchor: .top)
                }
                .onChange(of: controller.selectedIndex) { _, newValue in
                    guard recentItems.indices.contains(newValue) else { return }
                    if newValue == 0 {
                        proxy.scrollTo(Self.topAnchorID, anchor: .top)
                    } else {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(recentItems[newValue].id, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private var favoriteTriggerRow: some View {
        HStack(spacing: 5) {
            Image(systemName: "star.fill")
                .font(.system(size: 10))
                .foregroundStyle(Color.orange)
            Text(DockHoverLanguage.text("Favorites"))
                .font(.system(size: 12, weight: .medium))
            Text("\(favoriteItems.count)")
                .font(.system(size: 9).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color.primary.opacity(0.08), in: Capsule())
            Spacer(minLength: 4)
            Text(DockHoverLanguage.text("Common snippets · hover to open"))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(favoriteTriggerHovered ? Color.orange.opacity(0.18) : Color.orange.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(alignment: .leading) {
            Rectangle().fill(Color.orange).frame(width: 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering in
            favoriteTriggerHovered = hovering
            controller.setPinnedTriggerHover(hovering)
        }
        .animation(.easeOut(duration: 0.08), value: favoriteTriggerHovered)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "list.clipboard")
                .font(.system(size: 24))
                .foregroundStyle(.tertiary)
            Text(DockHoverLanguage.text(controller.query.isEmpty ? "No clipboard items" : "No matching items"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(DockHoverLanguage.format("%d items", Int32(controller.items.count)))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Spacer()
            if controller.undoAvailable {
                Button(DockHoverLanguage.text("Undo")) {
                    controller.undoLastDelete()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10))
                .foregroundStyle(Color.accentColor)
            }
            Button(DockHoverLanguage.text("Clear history")) {
                controller.clearHistory()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10))
            .foregroundStyle(controller.items.isEmpty ? Color.secondary.opacity(0.5) : Color.secondary)
            .disabled(controller.items.isEmpty)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }
}
