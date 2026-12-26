import AppKit
import SwiftUI

/// 图片列表项：序号 + 缩略图 + 尺寸与来源；点击复制图片，右键只能删除（图片不提供收藏）。
struct ClipboardImageRow: View {
    let item: ClipboardImageItem
    let index: Int
    let selected: Bool
    let store: ClipboardImageStore
    @State private var thumbnail: NSImage?
    let onCopy: () -> Void
    let onDelete: () -> Void
    /// 悬停状态变化：进入时安排大图预览，离开时收起。
    let onHoverChange: (Bool) -> Void
    @State private var hovering = false

    private var subtitle: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(item.byteCount), countStyle: .file)
        guard let app = item.sourceApp, !app.isEmpty else { return size }
        return "\(app) · \(size)"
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
        HStack(spacing: 6) {
            Text("\(index)")
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)
            thumbnailView
                .task(id: item.createdAt) {
                    let image = await store.loadBitmap(item, preview: false)
                    if !Task.isCancelled { thumbnail = image }
                }
                .frame(width: 72, height: 48)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.primary.opacity(0.10)))
            VStack(alignment: .leading, spacing: 3) {
                Text("\(item.pixelWidth) × \(item.pixelHeight)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(cardBorder, lineWidth: selected ? 1.5 : 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: onCopy)
        .onHover { hovering in
            self.hovering = hovering
            onHoverChange(hovering)
        }
        .animation(.easeOut(duration: 0.08), value: hovering)
        .contextMenu {
            Button(role: .destructive, action: onDelete) {
                Label(DockHoverLanguage.text("Delete"), systemImage: "trash")
            }
        }
        .accessibilityLabel("\(index). \(item.pixelWidth) × \(item.pixelHeight), \(subtitle)")
    }

    @ViewBuilder
    private var thumbnailView: some View {
        if let thumbnail {
            Image(nsImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            Image(systemName: "photo")
                .font(.system(size: 16))
                .foregroundStyle(.tertiary)
        }
    }
}
