import AppKit
import SwiftUI

/// 精简列表项：仅显示单行真实文本；悬停显示完整内容；右键可收藏/取消收藏与删除。
/// 收藏列表里带备注的条目显示两行：备注在上、原文预览在下。
struct ClipboardRow: View {
    let item: ClipboardItem
    let index: Int
    let selected: Bool
    let isFavorite: Bool
    let isFavoritesList: Bool
    let favoriteIcon: String
    let favoriteHelp: String
    let availableWidth: CGFloat
    let onCopy: () -> Void
    let onToggleFavorite: () -> Void
    let onEditNote: () -> Void
    let onClearNote: () -> Void
    let onDelete: () -> Void
    let onShowTooltip: (String) -> Void
    let onCancelTooltip: () -> Void
    @State private var hovering = false

    /// 折叠连续空白为单行，保留全部内容。
    private var preview: String {
        let collapsed = item.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? item.text : collapsed
    }

    private var noteText: String? {
        guard isFavoritesList, let note = item.note, !note.isEmpty else { return nil }
        return note
    }

    /// 单行显示时是否会被截断（带备注时同时检查备注行）。
    private var isTruncated: Bool {
        let previewWidth = (preview as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width
        if previewWidth > availableWidth { return true }
        guard let noteText else { return false }
        let noteWidth = (noteText as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width
        return noteWidth > availableWidth
    }

    private var tooltipText: String {
        guard let noteText else { return item.text }
        return "\(noteText)\n\(item.text)"
    }

    private var rowBackground: Color {
        if selected { return Color.accentColor.opacity(0.18) }
        if hovering { return Color.primary.opacity(0.08) }
        return Color.primary.opacity(0.035)
    }

    private var cardBorder: Color {
        if selected { return Color.accentColor.opacity(0.55) }
        if hovering { return Color.primary.opacity(0.20) }
        return Color.primary.opacity(0.09)
    }

    var body: some View {
        HStack(spacing: 4) {
            Text("\(index)")
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)
            if let noteText {
                VStack(alignment: .leading, spacing: 1) {
                    Text(noteText)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(preview)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(preview)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(minHeight: noteText == nil ? 22 : 30)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(cardBorder, lineWidth: selected ? 1.5 : 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: onCopy)
        .onHover { hovering in
            self.hovering = hovering
            if hovering && isTruncated {
                // 提示窗展示备注与原始文本，保留换行、Tab 等原始排版。
                onShowTooltip(tooltipText)
            } else {
                onCancelTooltip()
            }
        }
        .animation(.easeOut(duration: 0.08), value: hovering)
        .contextMenu {
            if isFavoritesList {
                Button(action: onEditNote) {
                    Label(DockHoverLanguage.text(noteText == nil ? "Add Note…" : "Edit Note…"),
                          systemImage: "pencil")
                }
                if noteText != nil {
                    Button(action: onClearNote) {
                        Label(DockHoverLanguage.text("Clear Note"), systemImage: "xmark.circle")
                    }
                }
                Divider()
            }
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

/// 收藏条目备注的行内编辑框：回车保存、Esc 取消；输入超过上限时截断。
struct ClipboardNoteEditor: View {
    let index: Int
    @Binding var text: String
    let onCommit: () -> Void
    let onCancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text("\(index)")
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)
            TextField(DockHoverLanguage.text("Note"), text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($focused)
                .onSubmit(onCommit)
                .onChange(of: text) { _, newValue in
                    if newValue.count > ClipboardHistoryLogic.maxNoteLength {
                        text = String(newValue.prefix(ClipboardHistoryLogic.maxNoteLength))
                    }
                }
            Button(action: onCommit) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help(DockHoverLanguage.text("Save"))
            .accessibilityLabel(DockHoverLanguage.text("Save"))
            Button(action: onCancel) {
                Image(systemName: "xmark.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help(DockHoverLanguage.text("Cancel"))
            .accessibilityLabel(DockHoverLanguage.text("Cancel"))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(minHeight: 22)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1.5))
        .task {
            try? await Task.sleep(for: .milliseconds(40))
            focused = true
        }
    }
}
