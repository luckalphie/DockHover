import Foundation

/// 共享缓存维护生命周期。面板打开时可恢复地暂停，隐私重置则丢弃全部待办。
@MainActor
final class ThumbnailMaintenance {
    private let cache: ForegroundPreviewCache
    private let keeper: ThumbnailKeeper
    private var observation = ForegroundObservation()

    init(cache: ForegroundPreviewCache, keeper: ThumbnailKeeper) {
        self.cache = cache
        self.keeper = keeper
    }

    func reset() {
        keeper.reset()
        cache.setEnabled(false)
        cache.clear()
        observation = ForegroundObservation()
    }

    func requestCheck() { observation.requestCheck() }

    func schedule(activation: Bool) {
        if activation { cache.suspendObservation() }
        observation.schedule(at: ProcessInfo.processInfo.systemUptime, activation: activation)
    }

    func pause(_ paused: Bool) {
        let store = cache.thumbnailStore
        guard paused != store.backgroundPaused else { return }
        store.backgroundPaused = paused
        keeper.pause(paused)
        if paused {
            if let event = cache.pendingEvent, event.time > 0 {
                observation.schedule(at: event.time, activation: event.activation)
            } else { observation.requestCheck() }
            cache.suspendObservation()
        }
    }

    func update(now: TimeInterval, enabled: Bool, paused: Bool, excluding: (String?) -> Bool) -> Bool {
        pause(paused)
        cache.setEnabled(enabled)
        guard enabled, !paused, !ThumbnailKeeper.isThrottled,
              let eventAt = observation.takeIfDue(now: now, busy: cache.pendingEvent != nil) else { return false }
        cache.observe(eventAt: eventAt, activation: observation.activation, excluding: excluding)
        return true
    }
}
