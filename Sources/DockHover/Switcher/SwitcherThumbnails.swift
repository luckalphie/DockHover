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
        let size: CGSize
    }
    private var keys: [Request] = []
    private var schedule = ThumbnailRefreshSchedule<WindowKey>()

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
        schedule = ThumbnailRefreshSchedule()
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
        let visible = model.visibleItems.filter { !preferences.isSwitcherExcluded($0.application.bundleIdentifier) }
        let requested = visible.map { Request(key: $0.key, pid: $0.pid, minimized: $0.window.isMinimized, size: $0.window.frame.size) }
        guard requested != keys else { return }
        task?.cancel()
        let previous = Dictionary(keys.map { ($0.key, $0.pid) }, uniquingKeysWith: { first, _ in first })
        let retained = Set(requested.filter { previous[$0.key] == $0.pid }.map(\.key))
        schedule.retain(retained)
        keys = requested
        var images: [WindowKey: Thumbnail] = [:]
        for item in visible {
            let saved = retained.contains(item.key) ? model.thumbnails[item.key] : nil
            images[item.key] = schedule.prepare(item.key, minimized: item.window.isMinimized, saved: saved,
                                                store: store, key: item.key, pid: item.pid, size: item.window.frame.size)
        }
        model.thumbnails = images
        let generation = store.generation
        task = Task { [weak self] in
            while !Task.isCancelled, let next = await self?.refresh(visible, generation: generation) {
                let delay = max(0, next - ProcessInfo.processInfo.systemUptime)
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
    }

    private func refresh(_ visible: [SwitcherWindow], generation: UUID) async -> TimeInterval? {
        func valid() -> Bool { !Task.isCancelled && allowed && generation == store.generation }
        func eligible(_ item: SwitcherWindow) -> Bool {
            !item.application.isTerminated && !preferences.isSwitcherExcluded(item.application.bundleIdentifier)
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
                                            store: store, key: item.key, pid: item.pid, size: item.window.frame.size, now: now)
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
            let selected = model.items.indices.contains(model.selectedIndex) ? model.items[model.selectedIndex].key : nil
            if let index = pending.firstIndex(where: { $0.key == selected }) {
                pending.insert(pending.remove(at: index), at: 0)
            }
            await loadPreviewBatch(count: pending.count) { [self, pending] index in
                let item = pending[index]
                guard valid() else { return }
                guard eligible(item) else { return }
                let source = item.window.windowNumber.flatMap { sources[$0] }.flatMap { $0.owningApplication?.processID == item.pid ? $0 : nil }
                let cached = model.thumbnails[item.key]?.fallback
                let size = item.window.frame.size
                guard let thumbnail = await store.captureOnce(priority: item.key == selected ? .selected : .visible, key: item.key, pid: item.pid, size: size, capture: { [capture, catalog] in
                    await capture.capturePreview(item.window, source: source, cached: cached,
                                                 catalog: catalog, application: item.application)
                }) else {
                    guard valid() else { return }
                    schedule.record(item.key, success: false)
                    return
                }
                guard valid() else { return }
                guard thumbnail.state != .permissionRequired, CGPreflightScreenCaptureAccess() else {
                    resetPermission()
                    return
                }
                guard eligible(item) else { return }
                store.store(thumbnail, key: item.key, pid: item.pid, size: size)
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
