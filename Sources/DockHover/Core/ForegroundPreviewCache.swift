import AppKit
import ScreenCaptureKit

/// 跟踪前台窗口并定时截图写入共享缩略图存储，供台前调度隐藏窗口和切换器复用。
@MainActor
final class ForegroundPreviewCache {
    private struct Key: Hashable {
        let pid: pid_t
        let windowID: CGWindowID
    }

    private struct Focus: Equatable {
        let key: Key
        let size: CGSize
    }

    private let catalog: WindowCatalog
    private let capture = WindowCapture()
    /// 与切换器共用的缩略图存储，淘汰与清理逻辑统一在 ThumbnailStore。
    let thumbnailStore: ThumbnailStore
    private var focus: Focus?
    private var observationTask: Task<Void, Never>?
    private var captureTask: Task<Void, Never>?
    private var generation = UUID()
    private(set) var enabled = false
    private var nextFallbackObservationAt: TimeInterval = 0
    private var fallbackPID: pid_t?
    private var fallbackFocus: (CGWindowID, CGRect)?
    private var lastCaptureAttemptAt: TimeInterval = 0
    private var nextCleanupAt: TimeInterval = 0
    private let memoryPressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)

    init(catalog: WindowCatalog, store: ThumbnailStore? = nil) {
        self.catalog = catalog
        self.thumbnailStore = store ?? ThumbnailStore()
        memoryPressure.setEventHandler { [weak self] in
            Task { @MainActor in self?.clear() }
        }
        memoryPressure.resume()
    }

    /// 只控制是否观察前台窗口；不清空共享存储，避免关闭预览时连带清掉切换器缓存。
    func setEnabled(_ enabled: Bool) {
        guard self.enabled != enabled else { return }
        self.enabled = enabled
        if !enabled { suspendObservation() }
    }

    func suspendObservation() {
        generation = UUID()
        observationTask?.cancel()
        observationTask = nil
        cancelPending()
        focus = nil
    }

    func clear() {
        suspendObservation()
        nextFallbackObservationAt = 0
        fallbackPID = nil
        fallbackFocus = nil
        lastCaptureAttemptAt = 0
        nextCleanupAt = 0
        thumbnailStore.removeAll()
    }

    /// 定期读取 AX 焦点，仅在窗口或尺寸变化并稳定后截图一次。
    func observe(excluding: (String?) -> Bool) {
        guard observationTask == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if enabled, now >= nextCleanupAt {
            thumbnailStore.removeClosedWindows()
            nextCleanupAt = now + 15
        }
        guard enabled, let app = NSWorkspace.shared.frontmostApplication,
              app.activationPolicy == .regular, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !excluding(app.bundleIdentifier) else {
            cancelPending()
            focus = nil
            return
        }
        let currentGeneration = generation
        observationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == currentGeneration { observationTask = nil }
            }
            guard let (windowID, frame) = await focusedWindow(for: app),
                  !Task.isCancelled, enabled, generation == currentGeneration,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
                if generation == currentGeneration { cancelPending(); focus = nil }
                return
            }
            let next = Focus(key: Key(pid: app.processIdentifier, windowID: windowID), size: frame.size)
            let now = ProcessInfo.processInfo.systemUptime
            // 长时间停留在同一窗口时低频更新，避免切到侧栏后一直看到旧内容。
            let key = WindowKey.windowNumber(windowID)
            if let entry = thumbnailStore.entry(for: key, pid: next.key.pid),
               thumbnailStore.isFresh(entry, now: now, size: next.size) {
                if focus != next { cancelPending() }
                focus = next
                lastCaptureAttemptAt = entry.capturedAt
                return
            }
            guard focus != next || now - lastCaptureAttemptAt >= thumbnailStore.ttl else { return }
            cancelPending()
            focus = next
            lastCaptureAttemptAt = now
            let storeGeneration = thumbnailStore.generation
            captureTask = Task { [weak self] in
                guard let self else { return }
                await captureFocused(app, focus: next, frame: frame, generation: currentGeneration,
                                     storeGeneration: storeGeneration)
            }
        }
    }

    private func focusedWindow(for app: NSRunningApplication, refresh: Bool = false) async -> (CGWindowID, CGRect)? {
        if let focused = await catalog.focusedWindow(for: app) { return focused }
        guard !Task.isCancelled, enabled else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        if fallbackPID != app.processIdentifier {
            fallbackPID = app.processIdentifier
            fallbackFocus = nil
            nextFallbackObservationAt = 0
        }
        guard refresh || now >= nextFallbackObservationAt else { return fallbackFocus }
        nextFallbackObservationAt = now + 5
        let windows = try? await capture.loadShareableWindows(for: app.processIdentifier)
        let window = windows?.first(where: { $0.isActive && $0.isOnScreen && $0.frame.width >= 60 && $0.frame.height >= 40 })
        guard !Task.isCancelled, enabled, fallbackPID == app.processIdentifier else { return nil }
        fallbackFocus = window.map { ($0.windowID, $0.frame) }
        return fallbackFocus
    }

    private func captureFocused(_ app: NSRunningApplication, focus next: Focus, frame: CGRect,
                                generation currentGeneration: UUID, storeGeneration: UUID) async {
        do { try await Task.sleep(for: .milliseconds(500)) }
        catch { return }
        guard enabled, generation == currentGeneration, thumbnailStore.generation == storeGeneration,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
              let (focusedID, focusedFrame) = await focusedWindow(for: app, refresh: true),
              !Task.isCancelled, generation == currentGeneration, enabled, focusedID == next.key.windowID, focusedFrame.size == frame.size else { return }
        let key = WindowKey.windowNumber(focusedID)
        if let entry = thumbnailStore.entry(for: key, pid: next.key.pid),
           thumbnailStore.isFresh(entry, now: ProcessInfo.processInfo.systemUptime, size: next.size) { return }
        let result = await thumbnailStore.captureOnce(key: key, pid: next.key.pid, size: next.size) { [capture] in
            let unavailable = Thumbnail(image: nil, state: .unavailable)
            guard let windows = try? await capture.loadShareableWindows(for: app.processIdentifier),
                  !Task.isCancelled, CGPreflightScreenCaptureAccess(), !app.isTerminated,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                  let window = windows.first(where: { $0.windowID == next.key.windowID }),
                  window.isOnScreen, !WindowCapture.isStageManagerProxy(capturedFrame: window.frame, accessibilityFrame: frame),
                  let image = try? await capture.capture(window) else { return unavailable }
            let prepared = await capture.prepareThumbnail(image, capturedFrame: window.frame, accessibilityFrame: frame)
            return WindowCapture.preferredThumbnail(prepared, cached: nil)
        }
        guard let result, !Task.isCancelled, enabled, generation == currentGeneration, focus == next,
              thumbnailStore.generation == storeGeneration, CGPreflightScreenCaptureAccess(), !app.isTerminated,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return }
        thumbnailStore.store(result, key: key, pid: next.key.pid, size: next.size)
    }

    func thumbnail(pid: pid_t, windowID: CGWindowID) -> Thumbnail? {
        guard enabled else { return nil }
        return thumbnailStore.thumbnail(for: .windowNumber(windowID), pid: pid)
    }

    func store(_ thumbnail: Thumbnail, pid: pid_t, windowID: CGWindowID, size: CGSize? = nil) {
        guard enabled else { return }
        thumbnailStore.store(thumbnail, key: .windowNumber(windowID), pid: pid, size: size)
    }

    private func cancelPending() {
        captureTask?.cancel()
        captureTask = nil
    }

    func removeWindows(for pid: pid_t) {
        thumbnailStore.removeWindows(for: pid)
        if focus?.key.pid == pid {
            cancelPending()
            focus = nil
        }
    }
}
