import AppKit
import ScreenCaptureKit

enum WindowMutation {
    case moved, closed, changed(CGWindowID?), restored(CGWindowID?)
}

/// 合并窗口事件。扫描期间的新事件留到下一批，重置时取消等待和执行中的任务。
@MainActor
final class ThumbnailKeeper {
    private let store: ThumbnailStore
    private let capture: WindowCapture
    private let catalog: WindowCatalog
    private let allowed: (NSRunningApplication) -> Bool
    private let queue = ThumbnailScanQueue()
    private var targets: [pid_t: Set<CGWindowID>] = [:]
    private var scanAll: Set<pid_t> = []
    private var cleanup = false

    func pause(_ paused: Bool) { queue.paused = paused }

    init(store: ThumbnailStore, capture: WindowCapture, catalog: WindowCatalog,
         allowed: @escaping (NSRunningApplication) -> Bool) {
        self.store = store
        self.capture = capture
        self.catalog = catalog
        self.allowed = allowed
    }

    static func allowsCaching(suspended: Bool, preview: Bool, caching: Bool, accessibility: Bool, recording: Bool) -> Bool {
        !suspended && preview && caching && accessibility && recording
    }

    static var isThrottled: Bool {
        let process = ProcessInfo.processInfo
        return process.isLowPowerModeEnabled || process.thermalState == .serious || process.thermalState == .critical
    }

    private func eligible(_ app: NSRunningApplication, generation: UUID) -> Bool {
        !Task.isCancelled && store.generation == generation && !app.isTerminated &&
            app.activationPolicy == .regular && app.processIdentifier != ProcessInfo.processInfo.processIdentifier &&
            allowed(app) && !Self.isThrottled && CGPreflightScreenCaptureAccess()
    }

    func windowMutation(pid: pid_t, mutation: WindowMutation) {
        switch mutation {
        case .moved: return
        case .closed: cleanup = true
        case .restored(let number), .changed(let number):
            if case .restored = mutation, let number {
                store.markChanged(.windowNumber(number), pid: pid, event: .activation)
            }
            guard let app = NSRunningApplication(processIdentifier: pid), allowed(app), !Self.isThrottled else { return }
            if let number {
                targets[pid, default: []].insert(number)
            } else { scanAll.insert(pid) }
        }
        schedule(pid)
    }

    func recover(_ windows: [pid_t: Set<CGWindowID>]) {
        for (pid, ids) in windows {
            guard let app = NSRunningApplication(processIdentifier: pid), allowed(app) else { continue }
            targets[pid, default: []].formUnion(ids)
            schedule(pid)
        }
    }

    private func schedule(_ pid: pid_t) {
        queue.enqueue(pid) { [weak self] pids in await self?.refresh(pids) }
    }

    func reset() {
        queue.reset()
        targets.removeAll()
        scanAll.removeAll()
        cleanup = false
    }

    private func refresh(_ pids: Set<pid_t>) async {
        let generation = store.generation
        if cleanup {
            cleanup = false
            store.scheduleWindowCheck()
        }
        var candidates: [(NSRunningApplication, AccessibleWindow)] = []
        for pid in pids {
            let ids = targets.removeValue(forKey: pid) ?? []
            let all = scanAll.remove(pid) != nil
            guard all || !ids.isEmpty, let app = NSRunningApplication(processIdentifier: pid),
                  eligible(app, generation: generation) else { continue }
            let windows = await catalog.windows(for: app, previous: []).windows
            for window in windows {
                guard !window.isMinimized, let id = window.windowNumber, all || ids.contains(id),
                      store.blocked(.windowNumber(id), pid: pid, size: window.frame.size) == nil else { continue }
                let key = WindowKey.windowNumber(id)
                if let entry = store.entry(for: key, pid: app.processIdentifier),
                   store.matchesSize(entry, size: window.frame.size), !entry.isCorrected || store.stageManagerEnabled { continue }
                candidates.append((app, window))
            }
        }
        guard !candidates.isEmpty, !Task.isCancelled, generation == store.generation else { return }
        if queue.paused { deferBatch(candidates); return }
        let ids = Set(candidates.map { $0.0.processIdentifier })
        guard let sources = try? await capture.loadShareableWindows(for: ids) else { return }
        // 整批最多尝试四次，包括失败的请求。后台只预抓可见、经 AX 验证的正常窗口。
        var remaining = ThumbnailRefreshPolicy.scanBudget
        for (index, candidate) in candidates.enumerated() {
            guard !Task.isCancelled, generation == store.generation else { return }
            if remaining == 0 || queue.paused {
                deferBatch(Array(candidates[index...]))
                return
            }
            let (app, window) = candidate
            guard eligible(app, generation: generation) else { continue }
            let pid = app.processIdentifier
            guard !window.isMinimized, let id = window.windowNumber,
                  let source = sources.first(where: { $0.windowID == id && $0.owningApplication?.processID == pid }),
                  source.isOnScreen, !WindowCapture.isStageManagerProxy(capturedFrame: source.frame, accessibilityFrame: window.frame)
            else { continue }
            let key = WindowKey.windowNumber(id)
            let size = window.frame.size
            if let entry = store.entry(for: key, pid: pid),
               store.matchesSize(entry, size: size), !entry.isCorrected || store.stageManagerEnabled { continue }
            guard store.blocked(key, pid: pid, size: size) == nil else { continue }
            remaining -= 1
            let cached = store.thumbnail(for: key, pid: pid)
            let result = await store.captureOnce(priority: .maintenance, key: key, pid: pid, size: size) { [self] in
                guard eligible(app, generation: generation) else { return Thumbnail(image: nil, state: .unavailable) }
                return await capture.capturePreview(window, source: source, cached: cached, catalog: catalog, application: app)
            }
            if result == nil, queue.paused, !Task.isCancelled, generation == store.generation {
                deferBatch(Array(candidates[index...]))
                return
            }
            guard let result, eligible(app, generation: generation) else { continue }
            store.store(result, key: key, pid: pid, size: size)
        }
    }

    private func deferBatch(_ candidates: [(NSRunningApplication, AccessibleWindow)]) {
        // 仅保留窗口号，恢复时重读 AX，避免用暂停前的旧尺寸覆盖新截图。
        for (app, window) in candidates {
            guard let id = window.windowNumber else { continue }
            targets[app.processIdentifier, default: []].insert(id)
            schedule(app.processIdentifier)
        }
    }
}

@MainActor
final class ThumbnailScanQueue {
    private let delay: Duration
    private var resume: CheckedContinuation<Void, Never>?
    var paused = false {
        didSet {
            if !paused { resume?.resume(); resume = nil }
        }
    }
    private var pending: [pid_t: ContinuousClock.Instant] = [:]
    private var worker: Task<Void, Never>?

    init(delay: Duration = .milliseconds(500)) {
        self.delay = delay
    }

    func enqueue(_ pid: pid_t, scan: @escaping @MainActor (Set<pid_t>) async -> Void) {
        pending[pid] = .now + delay
        guard worker == nil else { return }
        worker = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { worker = nil } }
            while !Task.isCancelled, !pending.isEmpty {
                guard let deadline = pending.values.min() else { return }
                if paused {
                    await withCheckedContinuation { resume = $0 }
                    continue
                }
                if ContinuousClock.now < deadline {
                    do { try await Task.sleep(until: deadline, clock: .continuous) }
                    catch { return }
                    continue
                }
                let now = ContinuousClock.now
                let batch = Set(pending.compactMap { $0.value <= now ? $0.key : nil })
                for pid in batch { pending[pid] = nil }
                await scan(batch)
            }
        }
    }

    func reset() {
        worker?.cancel()
        resume?.resume()
        resume = nil
        worker = nil
        pending.removeAll()
    }
}
