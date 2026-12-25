import AppKit

/// 「更多」菜单三个操作的统一执行入口：预览窗与固定窗口都调用这里，
/// 保证两个入口（用「预览」打开 / 保存到下载 / 另存为）行为一致。
/// 条目可能已从图片列表删除或文件缺失，此时操作静默忽略。
@MainActor
extension ClipboardController {
    func performImageMenuAction(_ action: ClipboardImageMenuItem, for item: ClipboardImageItem) {
        switch action {
        case .openInPreview:
            // 先收起悬停预览窗：预览窗位于 statusBar 层级，打开 Preview 后会压在预览 App 窗口上方。
            cancelImagePreview()
            guard let url = ClipboardImageExport.openInPreview(for: item, store: imageStore) else { return }
            NSWorkspace.shared.open(url)
        case .saveToDownloads:
            guard let url = ClipboardImageExport.saveToDownloads(for: item, store: imageStore) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .saveAs:
            // NSSavePanel 是 modal 层级（低于 statusBar），先收起预览窗避免它浮在保存面板上面。
            cancelImagePreview()
            ClipboardImageExport.saveAs(for: item, store: imageStore)
        }
    }
}
