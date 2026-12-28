import AppKit
import ScreenCaptureKit

extension DockHoverController {
    func loadVisiblePage() {
        guard previewSession.pageTask == nil, let owner = windowOwner, permissions.screenCapture else { return }
        let application = owner.application
        let currentSession = session
        let generation = foregroundCache.thumbnailStore.generation
        for window in model.visibleWindows {
            let saved = model.thumbnails[window.id]
            let prepared = previewSession.schedule.prepare(
                window.id, minimized: window.isMinimized, saved: saved,
                store: foregroundCache.enabled ? foregroundCache.thumbnailStore : nil,
                key: window.windowNumber.map(WindowKey.windowNumber), pid: application.processIdentifier, size: window.frame.size)
            if let prepared, saved?.image !== prepared.image || saved?.state != prepared.state {
                model.thumbnails[window.id] = prepared
            }
        }
        previewSession.pageTask = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled, session == currentSession { previewSession.pageTask = nil } }
            let pending = model.visibleWindows.filter { previewSession.schedule.shouldCapture($0.id, minimized: $0.isMinimized) }
            await loadPreviewBatch(count: pending.count) { [self] index in
                guard session == currentSession, !Task.isCancelled, !model.isOperating, permissions.screenCapture,
                      generation == foregroundCache.thumbnailStore.generation, !application.isTerminated else { return }
                let window = pending[index]
                guard let number = window.windowNumber else {
                    previewSession.schedule.record(window.id, success: false)
                    model.thumbnails[window.id] = Thumbnail(image: nil, state: .unavailable)
                    return
                }
                let cached = model.thumbnails[window.id]?.fallback
                let source = previewSession.sources[number]
                let size = window.frame.size
                guard let thumbnail = await foregroundCache.thumbnailStore.captureOnce(
                    key: .windowNumber(number), pid: application.processIdentifier, size: size, capture: { [capture, catalog] in
                        await capture.capturePreview(window, source: source, cached: cached, catalog: catalog, application: application)
                    }) else { return }
                guard session == currentSession, !Task.isCancelled, generation == foregroundCache.thumbnailStore.generation,
                      !application.isTerminated else { return }
                guard thumbnail.state != .permissionRequired, CGPreflightScreenCaptureAccess() else {
                    permissions.refresh()
                    if session == currentSession {
                        foregroundCache.clear()
                        onPrivacyReset?()
                        model.requiresScreenPermission = true
                        model.thumbnails = [:]
                    }
                    return
                }
                guard model.windows.contains(where: { $0.id == window.id && !$0.isMinimized && $0.windowNumber == number && $0.frame.size == size }) else { return }
                foregroundCache.store(thumbnail, pid: application.processIdentifier, windowID: number, size: size)
                model.thumbnails[window.id] = previewSession.schedule.finish(window.id, result: thumbnail,
                                                                             previous: model.thumbnails[window.id])
            }
        }
    }
}
