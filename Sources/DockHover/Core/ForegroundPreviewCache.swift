import AppKit
import ScreenCaptureKit

/// 在内存中保留窗口画面，供台前调度隐藏窗口复用。
@MainActor
final class ForegroundPreviewCache {
    private struct Key: Hashable {
        let pid: pid_t
        let windowID: CGWindowID
    }

    private struct Entry {
        let image: CGImage
        let capturedAt: TimeInterval
    }

    private struct Focus: Equatable {
        let key: Key
        let size: CGSize
    }

    private let catalog: WindowCatalog
    private let capture = WindowCapture()
    private var entries = [Key: Entry]()
    private var focus: Focus?
    private var observationTask: Task<Void, Never>?
    private var captureTask: Task<Void, Never>?
    private var generation = UUID()
    private var enabled = false
    private var nextFallbackObservationAt: TimeInterval = 0
    private var fallbackPID: pid_t?
    private var fallbackFocus: (CGWindowID, CGRect)?
    private var lastCaptureAttemptAt: TimeInterval = 0
    private var nextCleanupAt: TimeInterval = 0
    private let memoryPressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    private let maxEntries = 30
    private let maxBytes = 40 * 1024 * 1024

    init(catalog: WindowCatalog) {
        self.catalog = catalog
        memoryPressure.setEventHandler { [weak self] in
            Task { @MainActor in self?.clear() }
        }
        memoryPressure.resume()
    }

    func setEnabled(_ enabled: Bool) {
        guard self.enabled != enabled else { return }
        self.enabled = enabled
        if !enabled { clear() }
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
        entries.removeAll()
    }

    /// 定期读取 AX 焦点，仅在窗口或尺寸变化并稳定后截图一次。
    func observe(excluding: (String?) -> Bool) {
        guard observationTask == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if enabled, now >= nextCleanupAt {
            removeClosedWindows()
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
            guard focus != next || now - lastCaptureAttemptAt >= 15 else { return }
            cancelPending()
            focus = next
            lastCaptureAttemptAt = now
            captureTask = Task { [weak self] in
                guard let self else { return }
                await captureFocused(app, focus: next, frame: frame, generation: currentGeneration)
            }
        }
    }

    private func focusedWindow(for app: NSRunningApplication, refresh: Bool = false) async -> (CGWindowID, CGRect)? {
        if let focused = await catalog.focusedWindow(for: app) { return focused }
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
        guard fallbackPID == app.processIdentifier else { return nil }
        fallbackFocus = window.map { ($0.windowID, $0.frame) }
        return fallbackFocus
    }

    private func captureFocused(_ app: NSRunningApplication, focus next: Focus, frame: CGRect, generation currentGeneration: UUID) async {
        do { try await Task.sleep(for: .milliseconds(900)) }
        catch { return }
        guard enabled, generation == currentGeneration,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
              let (focusedID, focusedFrame) = await focusedWindow(for: app, refresh: true),
              focusedID == next.key.windowID, focusedFrame.size == frame.size else { return }
        do {
            let windows = try await capture.loadShareableWindows(for: app.processIdentifier)
            guard let window = windows.first(where: { $0.windowID == next.key.windowID }),
                  window.isOnScreen, !WindowCapture.isStageManagerProxy(capturedFrame: window.frame, accessibilityFrame: frame) else { return }
            let image = try await capture.capture(window)
            let result = await capture.prepareThumbnail(image, capturedFrame: window.frame, accessibilityFrame: frame)
            guard !Task.isCancelled, enabled, generation == currentGeneration, focus == next,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                  case .straight(let straight) = result else { return }
            entries[next.key] = Entry(image: straight, capturedAt: ProcessInfo.processInfo.systemUptime)
            prune()
        } catch {
            // 窗口切换和关闭期间截图可能失败，保留已有画面。
        }
    }

    func thumbnail(pid: pid_t, windowID: CGWindowID) -> Thumbnail? {
        guard enabled, let entry = entries[Key(pid: pid, windowID: windowID)] else { return nil }
        return Thumbnail(image: entry.image, state: .cached)
    }

    func store(_ thumbnail: Thumbnail, pid: pid_t, windowID: CGWindowID) {
        guard enabled, let image = thumbnail.image, thumbnail.state == .ready else { return }
        entries[Key(pid: pid, windowID: windowID)] = Entry(image: image, capturedAt: ProcessInfo.processInfo.systemUptime)
        prune()
    }

    private func cancelPending() {
        captureTask?.cancel()
        captureTask = nil
    }

    func removeWindows(for pid: pid_t) {
        entries = entries.filter { $0.key.pid != pid }
        if focus?.key.pid == pid {
            cancelPending()
            focus = nil
        }
    }

    /// 按窗口号和所属进程清理已关闭的窗口，避免窗口号复用时显示旧画面。
    private func removeClosedWindows() {
        guard !entries.isEmpty else { return }
        let ids = entries.keys.map { UnsafeRawPointer(bitPattern: UInt($0.windowID)) }
        let array = ids.withUnsafeBufferPointer {
            CFArrayCreate(nil, UnsafeMutablePointer(mutating: $0.baseAddress), $0.count, nil)
        }
        guard let descriptions = CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]] else { return }
        let live = Set(descriptions.compactMap { item -> Key? in
            guard let number = item[kCGWindowNumber] as? NSNumber,
                  let owner = item[kCGWindowOwnerPID] as? NSNumber else { return nil }
            return Key(pid: owner.int32Value, windowID: number.uint32Value)
        })
        entries = entries.filter { live.contains($0.key) }
    }

    private func prune() {
        var bytes = entries.values.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }
        for (key, entry) in entries.sorted(by: { $0.value.capturedAt < $1.value.capturedAt }) {
            guard entries.count > maxEntries || bytes > maxBytes else { break }
            bytes -= entry.image.bytesPerRow * entry.image.height
            entries.removeValue(forKey: key)
        }
    }
}
