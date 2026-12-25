import AppKit
import SwiftUI

struct ClipboardPanelView: View {
    @ObservedObject var controller: ClipboardController
    @FocusState private var searchFocused: Bool

    private static let topAnchorID = "clipboard-list-top"
    private var isFavorites: Bool { controller.selectedTab == .favorites }
    private var isImages: Bool { controller.selectedTab == .images }
    private var items: [ClipboardItem] { controller.visibleItems }
    private var imageItems: [ClipboardImageItem] { controller.visibleImages }
    private var visibleCount: Int { isImages ? imageItems.count : items.count }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            tabBar
            Divider().opacity(0.6)
            if isImages {
                if imageItems.isEmpty { emptyState } else { imageList }
            } else if items.isEmpty {
                emptyState
            } else {
                itemList
            }
            Divider().opacity(0.6)
            footer
        }
        .frame(width: ClipboardLayout.panelWidth, height: controller.currentPanelHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.88), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.14)))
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
            TextField(DockHoverLanguage.text(isImages ? "Search clipboard images" : "Search Clipboard History"),
                      text: $controller.query)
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

    /// 最近 / 收藏 / 图片分段控件：切换时重置选择。
    private var tabBar: some View {
        HStack(spacing: 0) {
            tabButton(.recent, title: DockHoverLanguage.text("Recent"))
            tabButton(.favorites, title: DockHoverLanguage.text("Favorites"))
            tabButton(.images, title: DockHoverLanguage.text("Images"))
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    }

    private func tabButton(_ tab: ClipboardTab, title: String) -> some View {
        let active = controller.selectedTab == tab
        return Button {
            controller.selectedTab = tab
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                if tab == .favorites {
                    Text("\(controller.pinned.count)")
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                } else if tab == .images {
                    Text("\(controller.images.count)")
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(active ? Color.accentColor.opacity(0.16) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? Color.accentColor : Color.secondary)
        .accessibilityLabel(title)
    }

    private var itemList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    Color.clear
                        .frame(height: 0)
                        .id(Self.topAnchorID)
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let favorite = controller.isPinned(item)
                        Group {
                            if controller.editingNoteID == item.id {
                                ClipboardNoteEditor(index: index + 1,
                                                    text: $controller.noteDraft,
                                                    onCommit: { controller.commitNoteDraft() },
                                                    onCancel: { controller.cancelEditingNote() })
                            } else {
                                ClipboardRow(item: item,
                                             index: index + 1,
                                             selected: index == controller.selectedIndex,
                                             isFavorite: favorite,
                                             isFavoritesList: isFavorites,
                                             favoriteIcon: isFavorites ? "star.slash" : (favorite ? "star.fill" : "star"),
                                             favoriteHelp: DockHoverLanguage.text(isFavorites || favorite ? "Unfavorite" : "Favorite"),
                                             availableWidth: ClipboardLayout.rowTextAvailableWidth(listWidth: ClipboardLayout.panelWidth),
                                             onCopy: { controller.copy(item) },
                                             onToggleFavorite: { isFavorites ? controller.unpin(item) : controller.togglePin(item) },
                                             onEditNote: { controller.beginEditingNote(item) },
                                             onClearNote: { controller.clearNote(item) },
                                             onDelete: { isFavorites ? controller.removeFavorite(item) : controller.remove(item) },
                                             onShowTooltip: { controller.scheduleTooltip($0) },
                                             onCancelTooltip: { controller.cancelTooltip() })
                            }
                        }
                        .id(item.id)
                    }
                }
                .padding(6)
            }
            .onChange(of: controller.scrollResetToken) { _, _ in
                // 每次打开面板都把滚动条回到最顶部。
                proxy.scrollTo(Self.topAnchorID, anchor: .top)
            }
            .onChange(of: controller.selectedIndex) { _, newValue in
                guard items.indices.contains(newValue) else { return }
                if newValue == 0 {
                    proxy.scrollTo(Self.topAnchorID, anchor: .top)
                } else {
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(items[newValue].id, anchor: .center)
                    }
                }
            }
        }
    }

    private var imageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    Color.clear
                        .frame(height: 0)
                        .id(Self.topAnchorID)
                    ForEach(Array(imageItems.enumerated()), id: \.element.id) { index, item in
                        ClipboardImageRow(item: item,
                                          index: index + 1,
                                          selected: index == controller.selectedIndex,
                                          thumbnail: controller.thumbnail(for: item),
                                          onCopy: { controller.copyImage(item) },
                                          onDelete: { controller.removeImage(item) })
                            .id(item.id)
                    }
                }
                .padding(6)
            }
            .onChange(of: controller.scrollResetToken) { _, _ in
                proxy.scrollTo(Self.topAnchorID, anchor: .top)
            }
            .onChange(of: controller.selectedIndex) { _, newValue in
                guard imageItems.indices.contains(newValue) else { return }
                if newValue == 0 {
                    proxy.scrollTo(Self.topAnchorID, anchor: .top)
                } else {
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(imageItems[newValue].id, anchor: .center)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: emptyIcon)
                .font(.system(size: 24))
                .foregroundStyle(.tertiary)
            Text(DockHoverLanguage.text(emptyText))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyIcon: String {
        if isFavorites { return "star" }
        if isImages { return "photo.on.rectangle" }
        return "list.clipboard"
    }

    private var emptyText: String {
        if isFavorites { return "No favorites" }
        if isImages { return controller.query.isEmpty ? "No clipboard images" : "No matching items" }
        return controller.query.isEmpty ? "No clipboard items" : "No matching items"
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(DockHoverLanguage.format(isImages ? "%d images" : "%d items", Int32(visibleCount)))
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
            if isImages {
                Button(DockHoverLanguage.text("Clear images")) {
                    controller.clearImages()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10))
                .foregroundStyle(controller.images.isEmpty ? Color.secondary.opacity(0.5) : Color.secondary)
                .disabled(controller.images.isEmpty)
            } else {
                Button(DockHoverLanguage.text("Clear history")) {
                    controller.clearHistory()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10))
                .foregroundStyle(isFavorites || controller.items.isEmpty ? Color.secondary.opacity(0.5) : Color.secondary)
                .disabled(isFavorites || controller.items.isEmpty)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }
}
