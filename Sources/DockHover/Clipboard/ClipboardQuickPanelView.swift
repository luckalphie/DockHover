import SwiftUI

/// 快速粘贴面板：过滤框 + 极简列表 + 快捷键提示。样式与主面板保持一致（材质圆角卡片）。
struct ClipboardQuickPanelView: View {
    @ObservedObject var controller: ClipboardQuickPasteController
    @FocusState private var searchFocused: Bool

    private var entries: [ClipboardItem] { controller.entries }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider().opacity(0.6)
            if entries.isEmpty {
                emptyState
            } else {
                ScrollView {
                    ScrollViewReader { proxy in
                        VStack(spacing: 0) {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { index, item in
                                row(index: index, item: item)
                                    .id(index)
                            }
                        }
                        .padding(.vertical, 3)
                        // ↑↓ 移动选中项时让列表跟着滚，选中始终可见；过滤后回到顶部。
                        .onChange(of: controller.selectedIndex) { _, newIndex in
                            withAnimation(.easeOut(duration: 0.12)) {
                                proxy.scrollTo(newIndex, anchor: .center)
                            }
                        }
                        .onChange(of: controller.query) { _, _ in
                            proxy.scrollTo(0, anchor: .top)
                        }
                    }
                }
            }
            Divider().opacity(0.6)
            footer
        }
        .frame(width: ClipboardQuickLayout.panelWidth, height: controller.currentHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.88), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.14)))
        .task {
            try? await Task.sleep(for: .milliseconds(50))
            searchFocused = true
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField(DockHoverLanguage.text("Search Clipboard History"),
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
        .padding(.vertical, 7)
    }

    private func row(index: Int, item: ClipboardItem) -> some View {
        let selected = index == controller.selectedIndex
        return Button {
            controller.paste(item)
        } label: {
            HStack(spacing: 8) {
                Text("\(index + 1)")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(width: 14)
                Text(item.text)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                Spacer(minLength: 0)
                if let source = item.sourceApp {
                    Text(source)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: ClipboardQuickLayout.rowHeight)
            .background(selected ? Color.accentColor.opacity(0.16) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.text)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "list.clipboard")
                .font(.system(size: 20))
                .foregroundStyle(.tertiary)
            Text(DockHoverLanguage.text(controller.query.isEmpty ? "No clipboard items" : "No matching items"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(DockHoverLanguage.text("Return to paste · Esc to close"))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }
}
