import AppKit
import ScreenCaptureKit
import os

/// 0 表示首次观察或恢复观察，只补缺图。真实事件在最后一次操作后合并处理。
struct ForegroundObservation {
    private var pending: TimeInterval? = 0

    // 持续点击时最多合并一秒，避免防抖一直等不到空闲。
    private var firstEvent: TimeInterval?
    private(set) var activation = false
    mutating func schedule(at time: TimeInterval, activation: Bool = false) {
        self.activation = activation || (pending != nil && self.activation)
        firstEvent = min(firstEvent ?? time, time)
        pending = max(pending ?? 0, time)
    }

    mutating func requestCheck() {
        if pending == nil { pending = 0; activation = false }
    }

    mutating func takeIfDue(now: TimeInterval, busy: Bool = false) -> TimeInterval? {
        guard !busy, let pending else { return nil }
        let deadline = min(pending + (activation ? ThumbnailRefreshPolicy.activationDebounce : ThumbnailRefreshPolicy.clickDebounce), (firstEvent ?? pending) + 1)
        guard pending == 0 || now >= deadline else { return nil }
        firstEvent = nil
        self.pending = nil
        return pending
    }
}

/// 跟踪前台窗口并按事件截图写入共享缩略图存储，供台前调度隐藏窗口和切换器复用。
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

    private let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "ForegroundCapture")
    private let catalog: WindowCatalog
    private let capture: WindowCapture
    /// 与切换器共用的缩略图存储，淘汰与清理逻辑统一在 ThumbnailStore。
    let thumbnailStore: ThumbnailStore
    private var focus: Focus?
    private(set) var pendingEvent: (time: TimeInterval, activation: Bool)?
    private var observationTask: Task<Void, Never>?
    private var captureTask: Task<Void, Never>?
    private var generation = UUID()
    private(set) var enabled = false
    private var nextFallbackObservationAt: TimeInterval = 0
    private var fallbackPID: pid_t?
    private var fallbackSource: SCWindow?
    private var fallbackFocus: (CGWindowID, CGRect)?
    private var nextCleanupAt: TimeInterval = 0
    private let memoryPressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)

    init(catalog: WindowCatalog, store: ThumbnailStore? = nil, capture: WindowCapture = WindowCapture()) {
        self.catalog = catalog
        self.capture = capture
        self.thumbnailStore = store ?? ThumbnailStore(coordinator: capture.coordinator)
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
        if pendingEvent != nil { logger.info("skip=cancelled") }
        pendingEvent = nil
        generation = UUID()
        observationTask?.cancel()
        observationTask = nil
        cancelPending()
        focus = nil
    }

    func clear() {
        suspendObservation()
        nextFallbackObservationAt = 0
        fallbackSource = nil
        fallbackPID = nil
        fallbackFocus = nil
        nextCleanupAt = 0
        thumbnailStore.removeAll()
    }

    /// 点击或激活后只更新事件发生前的旧图。普通观察仅补缺图或尺寸变化。
    func observe(eventAt: TimeInterval, activation: Bool, excluding: (String?) -> Bool) {
        suspendObservation()
        let now = ProcessInfo.processInfo.systemUptime
        if enabled, now >= nextCleanupAt {
            thumbnailStore.scheduleWindowCheck()
            nextCleanupAt = now + 15
        }
        guard enabled, CGPreflightScreenCaptureAccess(), let app = NSWorkspace.shared.frontmostApplication,
              app.activationPolicy == .regular, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !excluding(app.bundleIdentifier) else {
            cancelPending()
            focus = nil
            return
        }
        let trigger = eventAt == 0 ? "check" : (activation ? "activation" : "click")
        logger.info("trigger=\(trigger, privacy: .public) pid=\(app.processIdentifier)")
        pendingEvent = (eventAt, activation)
        let currentGeneration = generation
        observationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == currentGeneration {
                    observationTask = nil
                    if captureTask == nil { pendingEvent = nil }
                }
            }
            guard let (windowID, frame) = await focusedWindow(for: app, refresh: eventAt > 0),
                  !Task.isCancelled, enabled, generation == currentGeneration,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
                if generation == currentGeneration {
                    logger.info("skip=focusUnavailable pid=\(app.processIdentifier)")
                    cancelPending()
                    focus = nil
                }
                return
            }
            let next = Focus(key: Key(pid: app.processIdentifier, windowID: windowID), size: frame.size)
            let key = WindowKey.windowNumber(windowID)
            if let entry = thumbnailStore.entry(for: key, pid: next.key.pid),
               entry.satisfiesForegroundEvent(eventAt), thumbnailStore.matchesSize(entry, size: next.size) {
                logger.info("skip=alreadyUpdated window=\(windowID)")
                return
            }
            if eventAt > 0 {
                thumbnailStore.markChanged(key, pid: next.key.pid, event: activation ? .activation : .click)
            }
            if let reason = thumbnailStore.blocked(key, pid: next.key.pid, size: next.size) {
                logger.info("skip=blocked window=\(windowID) state=\(String(describing: reason), privacy: .public)")
                return
            }
            focus = next
            let storeGeneration = thumbnailStore.generation
            captureTask = Task { [weak self] in
                guard let self else { return }
                defer {
                    if generation == currentGeneration { pendingEvent = nil; captureTask = nil }
                }
                await captureFocused(app, focus: next, frame: frame, generation: currentGeneration,
                                     storeGeneration: storeGeneration, eventAt: eventAt, activation: activation)
            }
        }
    }

    private func focusedWindow(for app: NSRunningApplication, refresh: Bool = false) async -> (CGWindowID, CGRect)? {
        fallbackSource = nil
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
        fallbackSource = window
        fallbackFocus = window.map { ($0.windowID, $0.frame) }
        return fallbackFocus
    }

    private func captureFocused(_ app: NSRunningApplication, focus next: Focus, frame: CGRect,
                                generation currentGeneration: UUID, storeGeneration: UUID, eventAt: TimeInterval, activation: Bool) async {
        // 点击与激活已经在观察入口防抖，首次观察再等待窗口稳定。
        var waited = eventAt == 0
        if eventAt == 0 {
            do { try await Task.sleep(for: .milliseconds(500)) }
            catch { return }
        }
        let key = WindowKey.windowNumber(next.key.windowID)
        // 连续交互只保留最后一次更新，限频不会令缓存自动过期。
        // 窗口回到前台时尽快用正常画面替换侧栏校正图。
        if eventAt > 0, let entry = thumbnailStore.entry(for: key, pid: next.key.pid),
           thumbnailStore.matchesSize(entry, size: next.size) {
            let delay = entry.refreshAfter(activation: activation) - ProcessInfo.processInfo.systemUptime
            if delay > 0 {
                logger.info("window=\(next.key.windowID) waitMs=\(Int(delay * 1000))")
                waited = true
                do { try await Task.sleep(for: .seconds(delay)) }
                catch { return }
            }
        }
        guard enabled, generation == currentGeneration, thumbnailStore.generation == storeGeneration,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
              !Task.isCancelled else { return }
        if waited {
            guard let (id, current) = await focusedWindow(for: app, refresh: true),
                  id == next.key.windowID, current.size == frame.size, !Task.isCancelled,
                  enabled, generation == currentGeneration, thumbnailStore.generation == storeGeneration else {
                logger.info("skip=focusOrSizeChanged window=\(next.key.windowID)")
                return
            }
        }
        if let entry = thumbnailStore.entry(for: key, pid: next.key.pid),
           entry.satisfiesForegroundEvent(eventAt), thumbnailStore.matchesSize(entry, size: next.size) { return }
        let source = fallbackSource
        fallbackSource = nil
        let result = await thumbnailStore.captureOnce(priority: .foreground, key: key, pid: next.key.pid, size: next.size) { [capture, logger] in
            let unavailable = Thumbnail(image: nil, state: .unavailable)
            let window: SCWindow?
            if let source, !waited {
                window = source
            } else {
                window = try? await capture.loadShareableWindows(for: app.processIdentifier).first { $0.windowID == next.key.windowID }
            }
            guard !Task.isCancelled, CGPreflightScreenCaptureAccess(), !app.isTerminated,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                  let window, window.windowID == next.key.windowID, window.owningApplication?.processID == next.key.pid,
                  !WindowCapture.isStageManagerProxy(capturedFrame: window.frame, accessibilityFrame: frame) else {
                logger.info("skip=sourceOrFocusInvalid window=\(next.key.windowID)")
                return unavailable
            }
            // AX 已确认焦点和窗口归属，台前调度切换时 isOnScreen 可能滞后。
            guard let image = try? await capture.capture(window) else {
                logger.info("skip=captureFailed window=\(next.key.windowID)")
                return unavailable
            }
            if WindowCapture.isLikelyBlank(image) {
                logger.info("skip=blank window=\(next.key.windowID)")
                return Thumbnail(image: nil, state: .unavailable, failure: .blank)
            }
            let prepared = await capture.prepareThumbnail(image, capturedFrame: window.frame, accessibilityFrame: frame)
            return WindowCapture.preferredThumbnail(prepared, cached: nil)
        }
        guard let result, !Task.isCancelled, enabled, generation == currentGeneration, focus == next,
              thumbnailStore.generation == storeGeneration, CGPreflightScreenCaptureAccess(), !app.isTerminated,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return }
        let written = thumbnailStore.store(result, key: key, pid: next.key.pid, size: next.size)
        logger.info("window=\(next.key.windowID) result=\(String(describing: result.state), privacy: .public) written=\(written)")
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
