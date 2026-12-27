import AppKit
import ScreenCaptureKit

@MainActor
final class SwitcherThumbnails {
    private let store: ThumbnailStore
    private let model: SwitcherModel
    private let capture: WindowCapture
    private let catalog: WindowCatalog
    private let permissions: PermissionStore
    private let preferences: AppPreferences
    private var task: Task<Void, Never>?
    private struct Request: Equatable {
        let key: WindowKey
        let pid: pid_t
        let minimized: Bool
    }
    private var keys: [Request] = []

    init(store: ThumbnailStore, model: SwitcherModel, capture: WindowCapture, catalog: WindowCatalog,
         permissions: PermissionStore, preferences: AppPreferences) {
        self.store = store
        self.model = model
        self.capture = capture
        self.catalog = catalog
        self.permissions = permissions
        self.preferences = preferences
    }

    func cancel() {
        task?.cancel()
        task = nil
        keys = []
        model.thumbnails = [:]
    }

    private var allowed: Bool {
        permissions.accessibility && permissions.screenCapture && preferences.switcherEnabled &&
            preferences.switcherDisplayMode == .preview && preferences.switcherShowsThumbnails
    }

    func loadVisiblePage() {
        guard allowed, CGPreflightScreenCaptureAccess() else {
            let stalePermission = allowed
            cancel()
            if stalePermission { permissions.refresh() }
            return
        }
        let visible = model.visibleItems.filter { !preferences.isExcluded($0.application.bundleIdentifier) }
        let requested = visible.map { Request(key: $0.key, pid: $0.pid, minimized: $0.window.isMinimized) }
        guard requested != keys else { return }
        cancel()
        keys = requested
        let generation = store.generation
        task = Task { [weak self] in
            var schedule = ThumbnailRefreshSchedule<WindowKey>()
            while !Task.isCancelled, let next = await self?.refresh(visible, generation: generation, schedule: &schedule) {
                let delay = max(0, next - ProcessInfo.processInfo.systemUptime)
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
    }

    private func refresh(_ visible: [SwitcherWindow], generation: UUID,
                         schedule: inout ThumbnailRefreshSchedule<WindowKey>) async -> TimeInterval? {
        func valid() -> Bool { !Task.isCancelled && allowed && generation == store.generation }
        func eligible(_ item: SwitcherWindow) -> Bool {
            !item.application.isTerminated && !preferences.isExcluded(item.application.bundleIdentifier)
        }
        guard valid() else { return nil }
        guard CGPreflightScreenCaptureAccess() else {
            resetPermission()
            return nil
        }
        let now = ProcessInfo.processInfo.systemUptime
        var pending: [SwitcherWindow] = []
        for item in visible where eligible(item) {
            let saved = model.thumbnails[item.key]
            let prepared = schedule.prepare(item.key, minimized: item.window.isMinimized, saved: saved,
                                            store: store, key: item.key, pid: item.pid, now: now)
            if let prepared, saved?.image !== prepared.image || saved?.state != prepared.state {
                model.thumbnails[item.key] = prepared
            }
            if schedule.shouldCapture(item.key, minimized: item.window.isMinimized, now: now) {
                if item.window.windowNumber == nil {
                    model.thumbnails[item.key] = prepared?.fallback ?? Thumbnail(image: nil, state: .unavailable)
                } else {
                    pending.append(item)
                }
            }
        }
        if !pending.isEmpty {
            let windows = (try? await capture.loadShareableWindows(for: Set(pending.map(\.pid)))) ?? []
            guard valid() else { return nil }
            let sources = Dictionary(windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
            for item in pending {
                guard valid() else { return nil }
                guard eligible(item) else { continue }
                let source = item.window.windowNumber.flatMap { sources[$0] }.flatMap { $0.owningApplication?.processID == item.pid ? $0 : nil }
                let cached = model.thumbnails[item.key]?.fallback
                let thumbnail = await capture.capturePreview(item.window, source: source, cached: cached,
                                                             catalog: catalog, application: item.application)
                guard valid() else { return nil }
                guard thumbnail.state != .permissionRequired, CGPreflightScreenCaptureAccess() else {
                    resetPermission()
                    return nil
                }
                guard eligible(item) else { continue }
                store.store(thumbnail, key: item.key, pid: item.pid)
                model.thumbnails[item.key] = schedule.finish(item.key, result: thumbnail, previous: cached)
            }
        }
        return visible.filter { eligible($0) }.compactMap { schedule.nextRefresh(for: $0.key) }.min()
    }

    private func resetPermission() {
        cancel()
        store.removeAll()
        permissions.refresh()
    }
}
