import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ApplicationTile: View {
    @ObservedObject var model: LauncherModel
    let item: LauncherItem
    let iconSize: CGFloat
    let width: CGFloat
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // 大图标同时放大名称和图文间距，保持完整的图标单元比例；普通尺寸沿用原值。
    private var captionSize: CGFloat { GridMetrics.captionFontSize(for: iconSize) }
    private var captionSpacing: CGFloat { GridMetrics.captionSpacing(for: iconSize) }

    var body: some View {
        Group {
            if model.query.isEmpty {
                tile
                    .overlay { LauncherDragSource(model: model, item: item, iconSize: iconSize) }
            } else { tile }
        }
        .opacity(model.draggedItemID == item.id ? 0.32 : 1)
        .scaleEffect(model.draggedItemID == item.id && !reduceMotion ? 0.94 : 1)
        .overlay(alignment: model.dropAfter ? .trailing : .leading) {
            if model.dropTargetID == item.id && !model.isGroupingDrop {
                Capsule().fill(.white.opacity(0.9)).frame(width: 3).padding(.vertical, 12).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topTrailing) {
            if model.dropTargetID == item.id && model.isGroupingDrop {
                Image(systemName: "plus.circle.fill").font(.system(size: 22)).symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .blue).padding(4).allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.isGroupingDrop)
        .contextMenu { contextMenu }
    }

    private var tile: some View {
        Button { model.activate(item) } label: {
            VStack(spacing: captionSpacing) {
                Group {
                    if item.isFolder { FolderIcon(model: model, item: item, size: iconSize) }
                    else if let application = model.application(for: item) {
                        Image(nsImage: model.icons.image(for: application))
                            .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    }
                }
                .frame(width: iconSize, height: iconSize)
                .shadow(color: .black.opacity(0.2), radius: 5, y: 3)
                .scaleEffect(!reduceMotion && (hovering || (model.dropTargetID == item.id && model.isGroupingDrop)) ? 1.055 : 1)
                Text(model.title(for: item))
                    .font(.system(size: captionSize, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1).truncationMode(.tail)
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(RoundedRectangle(cornerRadius: 15))
            .background(tileHighlight, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(model.selectedItemID == item.id ? .white.opacity(0.5) : .clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        .help(model.title(for: item))
        .accessibilityLabel(model.title(for: item))
        .accessibilityIdentifier(item.id)
    }

    private var tileHighlight: Color {
        if model.dropTargetID == item.id { return .white.opacity(model.isGroupingDrop ? 0.25 : 0.12) }
        if model.selectedItemID == item.id { return .white.opacity(0.11) }
        return .clear
    }

    @ViewBuilder private var contextMenu: some View {
        if item.isFolder {
            Button(model.text(.openFolder)) { model.activate(item) }
            Button(model.text(.renameFolder)) { model.activate(item); model.isRenamingFolder = true }
            Divider()
            Button(model.text(.dissolveFolder)) { model.dissolveFolder(item) }
        } else {
            Button(model.text(.openApplication)) { model.activate(item) }
            Button(model.text(.revealInFinder)) { model.reveal(item) }
            Divider()
            if model.openFolderID != nil { Button(model.text(.moveOutOfFolder)) { model.removeFromFolder(item) } }
            else if model.query.isEmpty { Button(model.text(.newFolder)) { model.createFolder(for: item) } }
            Button(model.text(.hideApplication)) { model.hideApplication(item) }
        }
    }
}

struct FolderIcon: View {
    @ObservedObject var model: LauncherModel
    let item: LauncherItem
    let size: CGFloat

    var body: some View {
        let spacing = max(3, size * 3 / 78)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: 3), spacing: spacing) {
            ForEach(0..<9, id: \.self) { index in
                if index < item.applicationIDs.count, let app = model.application(id: item.applicationIDs[index]) {
                    Image(nsImage: model.icons.image(for: app)).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: size * 0.22, height: size * 0.22)
                } else { Color.clear.frame(width: size * 0.22, height: size * 0.22) }
            }
        }
        .padding(size * 0.1)
        .frame(width: size, height: size)
        .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: size * 0.23))
        .overlay(RoundedRectangle(cornerRadius: size * 0.23).stroke(.white.opacity(0.16), lineWidth: 1))
    }
}


struct PageDots: View {
    let localizer: Localizer
    let count: Int
    let current: Int
    var hidden = false
    let select: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                Button { select(index) } label: {
                    Circle().fill(.white.opacity(index == current ? 0.95 : 0.27)).frame(width: 7, height: 7).padding(7)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localizer.text(.pageDescription, arguments: [index + 1, count]))
                .accessibilityValue(index == current ? localizer.text(.currentPage) : "")
                .accessibilityIdentifier("page-\(index + 1)")
            }
        }
        .frame(height: 22)
        .opacity(count > 1 ? 1 : 0)
        .accessibilityHidden(hidden || count <= 1)
        .allowsHitTesting(!hidden && count > 1)
    }
}

struct PageEdge: View {
    @ObservedObject var model: LauncherModel
    let direction: Int
    let enabled: Bool
    @State private var hovering = false

    var body: some View {
        Button { model.turnPage(by: direction) } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 21, weight: .light))
                .frame(width: 32, height: 180)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? (hovering ? 0.8 : 0.17) : 0)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .onDrop(of: [UTType.launcherItem], delegate: PageEdgeDropDelegate(model: model, direction: direction))
        .accessibilityLabel(direction < 0 ? model.text(.previousPage) : model.text(.nextPage))
    }
}


@MainActor
struct PageEdgeDropDelegate: DropDelegate {
    let model: LauncherModel
    let direction: Int
    func validateDrop(info: DropInfo) -> Bool { model.draggedItemID != nil }
    func dropEntered(info: DropInfo) { model.beginPageHover(direction: direction) }
    func dropExited(info: DropInfo) { model.endPageHover() }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { model.endDragging(); return false }
}

