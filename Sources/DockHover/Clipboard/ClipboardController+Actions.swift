import AppKit

/// 条目操作：复制、收藏、删除、撤销与键盘选择移动（文本与图片按当前标签页分发）。
@MainActor
extension ClipboardController {
    func copy(_ item: ClipboardItem) {
        cancelTooltip()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(item.text, forType: .string)
        lastChangeCount = pasteboard.changeCount
        // 点击后把该条目移到所在列表的顶部。
        if items.contains(where: { $0.id == item.id }) {
            items = ClipboardHistoryLogic.movingToTop(items, id: item.id)
            persist()
        } else if pinned.contains(where: { $0.id == item.id }) {
            pinned = ClipboardHistoryLogic.movingToTop(pinned, id: item.id)
            persist()
        }
        hidePanel()
    }

    func copySelected() {
        if selectedTab == .images {
            let visible = visibleImages
            guard visible.indices.contains(selectedIndex) else { return }
            copyImage(visible[selectedIndex])
            return
        }
        let visible = visibleItems
        guard visible.indices.contains(selectedIndex) else { return }
        copy(visible[selectedIndex])
    }

    /// 只写剪贴板并同步防自记状态与列表重排，不隐藏面板。快速粘贴面板回车后由此写入，
    /// 再注入 ⌘V 完成粘贴；主面板的 copy（点击）走上方完整流程。
    func writeToPasteboard(_ item: ClipboardItem) {
        cancelTooltip()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(item.text, forType: .string)
        lastChangeCount = pasteboard.changeCount
        if items.contains(where: { $0.id == item.id }) {
            items = ClipboardHistoryLogic.movingToTop(items, id: item.id)
            persist()
        } else if pinned.contains(where: { $0.id == item.id }) {
            pinned = ClipboardHistoryLogic.movingToTop(pinned, id: item.id)
            persist()
        }
    }

    /// 置顶/取消置顶：置顶只影响置顶列表；取消置顶时把条目补回剪贴板列表（已有则原地不动）。
    func togglePin(_ item: ClipboardItem) {
        cancelTooltip()
        if let existing = pinned.first(where: { $0.text == item.text }) {
            pinned = ClipboardHistoryLogic.unpinning(pinned, id: existing.id)
            restoreToHistory(existing)
        } else {
            pinned = ClipboardHistoryLogic.pinning(pinned, item: item, limit: options.maxFavoriteItems)
        }
        persist()
        resizePanelIfNeeded()
    }

    /// 从收藏列表移除（取消收藏），并把条目补回剪贴板列表。
    func unpin(_ item: ClipboardItem) {
        cancelTooltip()
        if editingNoteID == item.id { cancelEditingNote() }
        pinned = ClipboardHistoryLogic.unpinning(pinned, id: item.id)
        restoreToHistory(item)
        persist()
        resizePanelIfNeeded()
    }

    /// 取消收藏后确保条目仍在历史列表：已有同文本则不动，缺失则插到顶部。
    private func restoreToHistory(_ item: ClipboardItem) {
        items = ClipboardHistoryLogic.restoringFromFavorite(
            items, item: item,
            limit: options.maxHistoryItems,
            maxTextLength: max(options.maxItemLength, item.text.count)
        )
    }

    /// 右键删除剪贴板列表中的条目；收藏列表不受影响，删除后可撤销。
    func remove(_ item: ClipboardItem) {
        cancelTooltip()
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            recordDeleted(.text(item, index: index, isFavorite: false))
        }
        items = ClipboardHistoryLogic.removing(items, id: item.id)
        persist()
        resizePanelIfNeeded()
    }

    /// 右键删除收藏列表中的条目；剪贴板列表不受影响，删除后可撤销。
    func removeFavorite(_ item: ClipboardItem) {
        cancelTooltip()
        if editingNoteID == item.id { cancelEditingNote() }
        if let index = pinned.firstIndex(where: { $0.id == item.id }) {
            recordDeleted(.text(item, index: index, isFavorite: true))
        }
        pinned = ClipboardHistoryLogic.removing(pinned, id: item.id)
        persist()
        resizePanelIfNeeded()
    }

    /// 清空剪贴板列表；置顶列表独立，不受影响。
    func clearHistory() {
        cancelTooltip()
        clearUndo()
        items = []
        persist()
        resizePanelIfNeeded()
    }

    // MARK: - Favorite notes

    /// 进入备注行内编辑（仅收藏列表）。
    func beginEditingNote(_ item: ClipboardItem) {
        guard selectedTab == .favorites, pinned.contains(where: { $0.id == item.id }) else { return }
        cancelTooltip()
        editingNoteID = item.id
        noteDraft = item.note ?? ""
    }

    func cancelEditingNote() {
        guard editingNoteID != nil || !noteDraft.isEmpty else { return }
        editingNoteID = nil
        noteDraft = ""
    }

    /// 保存备注草稿：空内容视为清除备注。
    func commitNoteDraft() {
        guard let id = editingNoteID else { return }
        pinned = ClipboardHistoryLogic.settingNote(pinned, id: id, note: noteDraft)
        editingNoteID = nil
        noteDraft = ""
        persist()
        resizePanelIfNeeded()
    }

    /// 清除收藏条目的备注。
    func clearNote(_ item: ClipboardItem) {
        cancelTooltip()
        if editingNoteID == item.id { cancelEditingNote() }
        pinned = ClipboardHistoryLogic.settingNote(pinned, id: item.id, note: nil)
        persist()
        resizePanelIfNeeded()
    }

    // MARK: - Delete undo

    func recordDeleted(_ entry: DeletedEntry) {
        // 上一次删除尚未撤销：先结束它的撤销窗口（若是图片，会同时清理其 PNG 文件）。
        clearUndo()
        lastDeleted = entry
        undoAvailable = true
        undoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.clearUndo()
        }
    }

    /// 结束撤销窗口；`discardPendingFile` 为 true 时一并删除待撤销图片的 PNG 文件。
    func clearUndo(discardPendingFile: Bool = true) {
        if discardPendingFile, case .image(let item, _) = lastDeleted {
            stageDeletion(item)
            persist()
        }
        undoTask?.cancel()
        undoTask = nil
        lastDeleted = nil
        undoAvailable = false
    }

    /// 撤销最近一次删除，按原位置放回所在列表。
    func undoLastDelete() {
        guard let entry = lastDeleted else { return }
        var restored: ClipboardImageItem?
        switch entry {
        case .text(let item, let index, let isFavorite):
            if isFavorite {
                if !pinned.contains(where: { $0.id == item.id }) {
                    var list = pinned
                    list.insert(item, at: min(index, list.count))
                    pinned = list
                }
            } else if !items.contains(where: { $0.id == item.id }) {
                var list = items
                list.insert(item, at: min(index, list.count))
                items = list
            }
        case .image(let item, let index):
            if images.contains(where: { $0.contentHash == item.contentHash && $0.id != item.id }) {
                stageDeletion(item)
            } else if !images.contains(where: { $0.id == item.id }) {
                var list = images
                list.insert(item, at: min(index, list.count))
                // 超出上限被挤掉的条目由 applyImages 统一删文件。
                applyImages(ClipboardImageHistoryLogic.trimmed(list, limit: options.maxImageItems))
                if images.contains(where: { $0.id == item.id }) {
                    restored = item
                } else {
                    stageDeletion(item)
                }
            }
        }
        // 恢复图片时不删除其 PNG 文件。
        clearUndo(discardPendingFile: false)
        persist(restoreImage: restored)
        resizePanelIfNeeded()
        clampSelectionToVisibleCount()
    }

    // MARK: - Keyboard actions

    /// ⌘F：收藏/取消收藏当前选中的文本条目。收藏标签页下取消收藏；图片标签页不支持收藏。
    func toggleFavoriteForSelection() {
        guard selectedTab != .images else { return }
        let visible = visibleItems
        guard visible.indices.contains(selectedIndex) else { return }
        let item = visible[selectedIndex]
        if selectedTab == .favorites {
            unpin(item)
        } else {
            togglePin(item)
        }
    }

    /// Delete / ⌘⌫：删除当前选中的条目（可撤销），按所在标签页处理。
    func deleteSelected() {
        if selectedTab == .images {
            let visible = visibleImages
            guard visible.indices.contains(selectedIndex) else { return }
            removeImage(visible[selectedIndex])
        } else {
            let visible = visibleItems
            guard visible.indices.contains(selectedIndex) else { return }
            let item = visible[selectedIndex]
            if selectedTab == .favorites { removeFavorite(item) } else { remove(item) }
        }
        clampSelectionToVisibleCount()
    }

    /// 列表变短（删除、清空、调低上限、撤销）后把选中项收回到可见范围内。
    func clampSelectionToVisibleCount() {
        let count = visibleCount
        selectedIndex = count == 0 ? 0 : min(max(0, selectedIndex), count - 1)
    }

    func moveSelection(_ delta: Int) {
        let count = visibleCount
        guard count > 0 else { selectedIndex = 0; return }
        selectedIndex = max(0, min(count - 1, selectedIndex + delta))
    }
}
