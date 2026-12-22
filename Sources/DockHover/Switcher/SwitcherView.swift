import AppKit
import SwiftUI

struct SwitcherView: View {
    @ObservedObject var model: SwitcherModel
    @ObservedObject var providers: AppProviderRegistry
    let onSelect: (Int) -> Void

    var body: some View {
        Group {
            if !model.items.isEmpty {
                Group {
                    if model.displayMode == .list {
                        listBody
                    } else {
                        previewBody
                    }
                }
                .frame(width: model.panelSize.width, height: model.panelSize.height)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.14)))
            }
        }
    }

    // MARK: - 文字列表（默认，沿用原 WindowSwitcher 样式）

    private var listBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(DockHoverLanguage.text("Windows")).font(.headline).foregroundStyle(.secondary).padding(.horizontal, 4)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(model.items.indices), id: \.self) { index in
                            SwitcherListRow(item: model.items[index], titleFormatter: providers.titleFormatter, selected: index == model.selectedIndex) {
                                onSelect(index)
                            }
                            .id(index)
                        }
                    }
                    .background(ScrollerStyleConfigurator())
                }
                .onChange(of: model.selectedIndex) { _, newValue in
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
                .onAppear {
                    proxy.scrollTo(model.selectedIndex, anchor: .center)
                }
            }
        }
        // 右侧留给系统滚动条的位置更窄，让滚动条贴近面板右边框。
        .padding(.leading, 14)
        .padding(.top, 14)
        .padding(.bottom, 14)
        .padding(.trailing, 4)
    }

    // MARK: - 缩略图预览（可选）

    private var previewBody: some View {
        VStack(spacing: 6) {
            let rows = model.previewRows
            let cols = max(1, model.previewColumns)
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                HStack(spacing: model.spacing) {
                    ForEach(Array(row.enumerated()), id: \.element.id) { offset, item in
                        let index = model.page * max(1, model.pageSize) + rowIndex * cols + offset
                        SwitcherCard(item: item, thumbnail: model.thumbnail(for: item), titleFormatter: providers.titleFormatter,
                                     selected: index == model.selectedIndex,
                                     cardWidth: model.cardWidth, cardHeight: model.cardHeight,
                                     imageHeight: model.imageHeight) {
                            onSelect(index)
                        }
                    }
                }
            }
            if model.pageCount > 1 {
                Text("\(model.page + 1) / \(model.pageCount)")
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(height: model.pagerHeight)
            }
        }
        .padding(model.inset)
    }
}

/// 把 SwiftUI 的 ScrollView 底层 NSScrollView 设为 overlay 滚动条并开启自动隐藏：
/// 只在滚动时显示，滚动结束或内容未超出时隐藏，而不是常驻一条滚动条。
private struct ScrollerStyleConfigurator: NSViewRepresentable {
    final class ProbeView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
            // SwiftUI 在视图刚挂入窗口后还会重新应用一次 scrollerStyle，稍后补一次即可。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.apply() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.apply() }
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            apply()
        }

        func apply() {
            guard let scrollView = enclosingScrollView else { return }
            if scrollView.scrollerStyle != .overlay { scrollView.scrollerStyle = .overlay }
            if !scrollView.autohidesScrollers { scrollView.autohidesScrollers = true }
            if !scrollView.hasVerticalScroller { scrollView.hasVerticalScroller = true }
        }
    }

    func makeNSView(context: Context) -> NSView { ProbeView(frame: .zero) }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { [weak view] in
            (view as? ProbeView)?.apply()
        }
    }
}

// MARK: - 列表行

private struct SwitcherListRow: View {
    let item: SwitcherWindow
    let titleFormatter: WindowTitleFormatter
    let selected: Bool
    let action: () -> Void
    @State private var isHovered = false

    private var displayTitle: String { titleFormatter.displayTitle(item.title, bundleID: item.application.bundleIdentifier) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(nsImage: item.icon).resizable().scaledToFit().frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.appName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text(displayTitle).font(.system(size: 13)).lineLimit(1)
                }
                Spacer(minLength: 4)
                if selected { Text("⌘⇥").font(.caption2).foregroundStyle(.secondary) }
            }
            .padding(.vertical, 5).padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(rowBackground, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.08), value: isHovered)
        .accessibilityLabel(DockHoverLanguage.format("Switch to %@", displayTitle))
    }

    private var rowBackground: Color {
        if selected { return Color.accentColor.opacity(isHovered ? 0.36 : 0.28) }
        if isHovered { return Color.primary.opacity(0.10) }
        return .clear
    }
}

// MARK: - 缩略图卡片

private struct SwitcherCard: View {
    let item: SwitcherWindow
    let thumbnail: Thumbnail
    let titleFormatter: WindowTitleFormatter
    let selected: Bool
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let imageHeight: CGFloat
    let action: () -> Void
    @State private var isHovered = false

    private var displayTitle: String { titleFormatter.displayTitle(item.title, bundleID: item.application.bundleIdentifier) }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(nsImage: item.icon).resizable().scaledToFit().frame(width: 17, height: 17)
                    Text(displayTitle)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .frame(height: 22)
                preview
            }
            .padding(8)
            .frame(width: cardWidth, height: cardHeight)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(borderColor, lineWidth: selected ? 2 : 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.08), value: isHovered)
        .accessibilityLabel(DockHoverLanguage.format("Switch to %@", displayTitle))
    }

    private var cardBackground: Color {
        if selected { return Color.accentColor.opacity(isHovered ? 0.26 : 0.18) }
        if isHovered { return Color.primary.opacity(0.14) }
        return Color.primary.opacity(0.035)
    }

    private var borderColor: Color {
        if selected { return .accentColor }
        if isHovered { return Color.primary.opacity(0.35) }
        return .clear
    }

    @ViewBuilder private var preview: some View {
        ZStack {
            Color.primary.opacity(0.055)
            if let image = thumbnail.image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else if thumbnail.state == .loading {
                ProgressView().controlSize(.small)
            } else {
                VStack(spacing: 6) {
                    Image(nsImage: item.icon).resizable().scaledToFit().frame(width: 34, height: 34)
                    Text(item.appName).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .frame(width: cardWidth - 16, height: imageHeight)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }
}
