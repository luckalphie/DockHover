import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FolderPanel: View {
    @ObservedObject var model: LauncherModel
    let folder: LauncherItem
    let availableSize: CGSize
    @State private var name = ""
    @State private var originalName = ""
    @FocusState private var editingName: Bool

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                TextField(model.text(.folderName), text: $name)
                    .textFieldStyle(.plain).font(.system(size: 24, weight: .medium))
                    .focused($editingName)
                    .onSubmit { commitName(); editingName = false }
                    .accessibilityIdentifier("folder-name")
                Button { model.closeFolder() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 21)).foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel(model.text(.closeFolder))
            }
            .padding(.horizontal, 12).padding(.top, 5)

            PagedApplicationGrid(model: model, items: model.folderItems, columns: 4, rows: 3, page: model.folderPage, iconSize: min(78, max(42, (availableSize.height - 260) / 6)), scrollOffset: model.scrollOffset, isFolderGrid: true)
                .overlay {
                    if model.folderPageCount > 1 {
                        HStack {
                            PageEdge(model: model, direction: -1, enabled: model.folderPage > 0)
                            Spacer()
                            PageEdge(model: model, direction: 1, enabled: model.folderPage < model.folderPageCount - 1)
                        }.padding(.horizontal, -28)
                    }
                }
            PageDots(localizer: model.localizer, count: model.folderPageCount, current: model.folderPage) { model.setPage($0) }
        }
        .padding(28)
        .frame(width: min(680, availableSize.width - 100), height: min(570, availableSize.height - 120))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 30, y: 12)
        .onAppear { name = model.title(for: folder); originalName = name; editingName = model.isRenamingFolder }
        .onChange(of: editingName) { _, editing in
            model.isRenamingFolder = editing
            if !editing { commitName() }
        }
        .onDisappear { commitName(); model.isRenamingFolder = false }
    }

    private func commitName() {
        // 展示层翻译不是用户重命名：仅编辑过的草稿才写回，避免打开英文分类后污染旧布局。
        guard name != originalName else { return }
        model.renameFolder(name, id: folder.id)
        originalName = name
    }
}


@MainActor
struct EmptySlotDropDelegate: DropDelegate {
    let model: LauncherModel
    func validateDrop(info: DropInfo) -> Bool { model.draggedItemID != nil }
    func dropEntered(info: DropInfo) { model.endPageHover(); model.updateDropTarget(nil, grouping: false) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { model.dropIntoEmptySlot() }
}

/// 面板外区域仅负责“返回主网格”，不立即修改布局；Esc 或投放失败仍可完整撤销本次拖动。
@MainActor
struct FolderExitDropDelegate: DropDelegate {
    let model: LauncherModel
    func validateDrop(info: DropInfo) -> Bool { model.draggedItemID != nil }
    func dropEntered(info: DropInfo) { model.beginFolderExitHover() }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { model.endFolderExitHover() }
    func performDrop(info: DropInfo) -> Bool {
        model.closeFolder()
        return model.dropIntoEmptySlot()
    }
}
