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
    private var keys: [WindowKey] = []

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
        let requested = visible.map(\.key)
        guard requested != keys else { return }
        cancel()
        keys = requested
        let generation = store.generation
        let seeded = store.seed(for: visible.map { ($0.key, $0.pid) })
        model.thumbnails = seeded.images
        let pending = visible.filter { !seeded.fresh.contains($0.key) }
        guard !pending.isEmpty else { return }
        task = Task { [weak self] in
            guard let self, !Task.isCancelled, allowed, generation == store.generation else { return }
            let windows = (try? await capture.loadShareableWindows(for: Set(pending.map(\.pid)))) ?? []
            guard !Task.isCancelled, allowed, generation == store.generation else { return }
            let sources = Dictionary(windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
            for item in pending {
                guard !Task.isCancelled, allowed, generation == store.generation else { return }
                guard !item.application.isTerminated, !preferences.isExcluded(item.application.bundleIdentifier) else { continue }
                let source = item.window.windowNumber.flatMap { sources[$0] }.flatMap { $0.owningApplication?.processID == item.pid ? $0 : nil }
                let cached = model.thumbnails[item.key]
                let thumbnail = await capture.capturePreview(item.window, source: source, cached: cached,
                                                             catalog: catalog, application: item.application)
                guard !Task.isCancelled, allowed, generation == store.generation else { return }
                guard thumbnail.state != .permissionRequired, CGPreflightScreenCaptureAccess() else {
                    cancel()
                    store.removeAll()
                    permissions.refresh()
                    return
                }
                guard !item.application.isTerminated else { continue }
                store.store(thumbnail, key: item.key, pid: item.pid)
                model.thumbnails[item.key] = thumbnail
            }
        }
    }
}
