import SwiftUI

/// 收藏二级列表：悬停主列表的「收藏」入口时显示在主面板右侧（无空间时左侧）。
struct FavoritesFlyoutView: View {
    @ObservedObject var controller: ClipboardController
    private static let topAnchorID = "favorites-list-top"

    var body: some View {
        let favorites = controller.pinnedItems
        let height = ClipboardLayout.flyoutHeight(count: favorites.count)
        VStack(spacing: 0) {
            header(count: favorites.count)
            Divider().opacity(0.6)
            if favorites.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "star")
                        .font(.system(size: 20))
                        .foregroundStyle(.tertiary)
                    Text(DockHoverLanguage.text("No favorites"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text(DockHoverLanguage.text("Right-click an item or press ⌘F to add favorites"))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            Color.clear
                                .frame(height: 0)
                                .id(Self.topAnchorID)
                            ForEach(Array(favorites.enumerated()), id: \.element.id) { index, item in
                                ClipboardRow(item: item,
                                             index: index + 1,
                                             selected: false,
                                             isFavorite: true,
                                             favoriteIcon: "star.slash",
                                             favoriteHelp: DockHoverLanguage.text("Unfavorite"),
                                             availableWidth: ClipboardLayout.rowTextAvailableWidth(listWidth: ClipboardLayout.flyoutWidth),
                                             onCopy: { controller.copy(item) },
                                             onToggleFavorite: { controller.unpin(item) },
                                             onDelete: { controller.removeFavorite(item) },
                                             onShowTooltip: { controller.scheduleTooltip($0) },
                                             onCancelTooltip: { controller.cancelTooltip() })
                            }
                        }
                        .padding(4)
                    }
                    .onChange(of: controller.flyoutResetToken) { _, _ in
                        // 每次展开收藏列表都把滚动条回到最顶部。
                        proxy.scrollTo(Self.topAnchorID, anchor: .top)
                    }
                }
            }
            Divider().opacity(0.6)
            HStack {
                Text(DockHoverLanguage.text("Right-click to unfavorite or delete"))
                Spacer()
                Text(DockHoverLanguage.text("⌘F to favorite"))
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
        }
        .frame(width: ClipboardLayout.flyoutWidth, height: height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .leading) {
            Rectangle().fill(Color.orange).frame(width: 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.35)))
        .onHover { controller.setFlyoutHover($0) }
    }

    private func header(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: "star.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.orange)
                Text(DockHoverLanguage.text("Favorites"))
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 4)
                Text("\(count)")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }
            Text(DockHoverLanguage.text("Common snippets, click to copy"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10))
    }
}
