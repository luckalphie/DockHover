import AppKit

/// 条目操作：复制、收藏、删除、撤销与键盘选择移动。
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
        let visible = visibleItems
        guard visible.indices.contains(selectedIndex) else { return }
        copy(visible[selectedIndex])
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
            recordDeleted(item, index: index, isFavorite: false)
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
            recordDeleted(item, index: index, isFavorite: true)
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

    private func recordDeleted(_ item: ClipboardItem, index: Int, isFavorite: Bool) {
        lastDeleted = DeletedEntry(item: item, index: index, isFavorite: isFavorite)
        undoAvailable = true
        undoTask?.cancel()
        undoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.clearUndo()
        }
    }

    private func clearUndo() {
        undoTask?.cancel()
        undoTask = nil
        lastDeleted = nil
        undoAvailable = false
    }

    /// 撤销最近一次删除，按原位置放回所在列表。
    func undoLastDelete() {
        guard let entry = lastDeleted else { return }
        if entry.isFavorite {
            if !pinned.contains(where: { $0.id == entry.item.id }) {
                var list = pinned
                list.insert(entry.item, at: min(entry.index, list.count))
                pinned = list
            }
        } else {
            if !items.contains(where: { $0.id == entry.item.id }) {
                var list = items
                list.insert(entry.item, at: min(entry.index, list.count))
                items = list
            }
        }
        clearUndo()
        persist()
        resizePanelIfNeeded()
    }

    // MARK: - Keyboard actions

    /// ⌘F：收藏/取消收藏当前选中的条目。收藏标签页下取消收藏。
    func toggleFavoriteForSelection() {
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
        let visible = visibleItems
        guard visible.indices.contains(selectedIndex) else { return }
        let item = visible[selectedIndex]
        if selectedTab == .favorites { removeFavorite(item) } else { remove(item) }
        let count = visibleItems.count
        selectedIndex = count == 0 ? 0 : min(selectedIndex, count - 1)
    }

    func moveSelection(_ delta: Int) {
        let count = visibleItems.count
        guard count > 0 else { selectedIndex = 0; return }
        selectedIndex = max(0, min(count - 1, selectedIndex + delta))
    }
}
