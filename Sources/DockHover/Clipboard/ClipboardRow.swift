import AppKit
import SwiftUI

/// 精简列表项：仅显示单行真实文本；悬停显示完整内容；右键可收藏/取消收藏与删除。
struct ClipboardRow: View {
    let item: ClipboardItem
    let index: Int
    let selected: Bool
    let isFavorite: Bool
    let favoriteIcon: String
    let favoriteHelp: String
    let availableWidth: CGFloat
    let onCopy: () -> Void
    let onToggleFavorite: () -> Void
    let onDelete: () -> Void
    let onShowTooltip: (String) -> Void
    let onCancelTooltip: () -> Void
    @State private var hovering = false

    /// 折叠连续空白为单行，保留全部内容。
    private var preview: String {
        let collapsed = item.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? item.text : collapsed
    }

    /// 单行显示时是否会被截断。
    private var isTruncated: Bool {
        let width = (preview as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width
        return width > availableWidth
    }

    private var rowBackground: Color {
        if selected { return Color.accentColor.opacity(0.22) }
        if hovering { return Color.primary.opacity(0.06) }
        return Color.clear
    }

    var body: some View {
        HStack(spacing: 4) {
            Text("\(index)")
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)
            Text(preview)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onToggleFavorite) {
                Image(systemName: favoriteIcon)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .opacity(hovering ? 1 : 0)
            .help(favoriteHelp)
            .accessibilityLabel(favoriteHelp)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: onCopy)
        .onHover { hovering in
            self.hovering = hovering
            if hovering && isTruncated {
                // 提示窗展示原始文本，保留换行、Tab 等原始排版。
                onShowTooltip(item.text)
            } else {
                onCancelTooltip()
            }
        }
        .animation(.easeOut(duration: 0.08), value: hovering)
        .contextMenu {
            Button(action: onToggleFavorite) {
                Label(DockHoverLanguage.text(isFavorite ? "Unfavorite" : "Favorite"),
                      systemImage: isFavorite ? "star.slash" : "star")
            }
            Button(role: .destructive, action: onDelete) {
                Label(DockHoverLanguage.text("Delete"), systemImage: "trash")
            }
        }
    }
}
