import AppKit
import ScreenCaptureKit

/// 按窗口单独计时。成功后每五秒更新，失败后隔一秒、两秒各重试一次。
struct PreviewRefreshSchedule {
    private var attempts: [UUID: (next: TimeInterval, failures: Int)] = [:]

    func isDue(_ id: UUID, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        now >= (attempts[id]?.next ?? 0)
    }

    mutating func record(_ id: UUID, success: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let failures = success ? 0 : (attempts[id]?.failures ?? 0) + 1
        let delay: TimeInterval = success ? 5 : (failures > 2 ? .infinity : Double(failures))
        attempts[id] = (now + delay, failures)
    }

    mutating func retain(_ ids: Set<UUID>) {
        attempts = attempts.filter { ids.contains($0.key) }
    }
}

extension DockHoverController {
    func loadVisiblePage() {
        guard previewSession.pageTask == nil, let owner = windowOwner, permissions.screenCapture else { return }
        let application = owner.application
        let currentSession = session
        let generation = foregroundCache.thumbnailStore.generation
        previewSession.pageTask = Task { [weak self] in
            guard let self else { return }
            defer { if session == currentSession { previewSession.pageTask = nil } }
            while session == currentSession, !Task.isCancelled, !model.isOperating, permissions.screenCapture,
                  generation == foregroundCache.thumbnailStore.generation, !application.isTerminated,
                  let window = model.visibleWindows.first(where: { !$0.isMinimized && self.previewSession.schedule.isDue($0.id) }) {
                guard let number = window.windowNumber else {
                    previewSession.schedule.record(window.id, success: false)
                    model.thumbnails[window.id] = Thumbnail(image: nil, state: .unavailable)
                    continue
                }
                let cached = foregroundCache.thumbnail(pid: application.processIdentifier, windowID: number)
                let thumbnail = await capture.capturePreview(window, source: previewSession.sources[number], cached: cached,
                                                             catalog: catalog, application: application)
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
                guard model.windows.contains(where: { $0.id == window.id }) else { continue }
                foregroundCache.store(thumbnail, pid: application.processIdentifier, windowID: number)
                previewSession.schedule.record(window.id, success: thumbnail.state == .ready || thumbnail.state == .corrected)
                if thumbnail.image != nil || model.thumbnails[window.id]?.image == nil {
                    model.thumbnails[window.id] = thumbnail
                } else if let image = model.thumbnails[window.id]?.image {
                    model.thumbnails[window.id] = Thumbnail(image: image, state: .cached)
                }
            }
        }
    }
}
