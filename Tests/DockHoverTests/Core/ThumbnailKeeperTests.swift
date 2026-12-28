import Foundation
import Testing
@testable import DockHover

@Test("前台点击和激活只处理末次事件，空闲不再按时间触发")
func foregroundEventCoalescing() {
    var events = ForegroundObservation()
    #expect(events.takeIfDue(now: 1) == 0)
    #expect(events.takeIfDue(now: 120) == nil)
    events.schedule(at: 121)
    events.schedule(at: 121.3)
    events.requestCheck()
    #expect(events.takeIfDue(now: 121.5) == nil)
    #expect(events.takeIfDue(now: 122) == 121.3)
    #expect(events.takeIfDue(now: 86400) == nil)
}

@Test("连续点击不会无限推迟首次检查，限频中的任务保留后续点击")
func foregroundClickDeadline() {
    var events = ForegroundObservation()
    for time in [100.0, 100.3, 100.6, 100.9] {
        events.schedule(at: time)
        #expect(events.takeIfDue(now: time) == nil)
    }
    #expect(events.takeIfDue(now: 101) == 100.9)
    events.schedule(at: 102)
    events.schedule(at: 108)
    #expect(events.takeIfDue(now: 109, busy: true) == nil)
    #expect(events.takeIfDue(now: 110, busy: false) == 108)
    #expect(events.takeIfDue(now: 120) == nil)
}

@Test("暂停恢复旧事件不会覆盖之后的点击")
func resumeForegroundClicks() {
    var events = ForegroundObservation()
    events.schedule(at: 20)
    events.schedule(at: 14)
    #expect(events.takeIfDue(now: 21) == 20)
}

@MainActor
@Test("后台截图要求全部开关及权限有效且系统未挂起")
func thumbnailKeeperPrivacy() {
    for mask in 0..<32 {
        let allowed = ThumbnailKeeper.allowsCaching(suspended: mask & 1 != 0, preview: mask & 2 != 0,
                                                    caching: mask & 4 != 0, accessibility: mask & 8 != 0,
                                                    recording: mask & 16 != 0)
        #expect(allowed == (mask == 30))
    }
}

@MainActor
@Test("多应用窗口事件合并，扫描期间不并行，重置取消执行中的扫描")
func thumbnailQueueReset() async {
    let queue = ThumbnailScanQueue(delay: .zero)
    var batches: [Set<pid_t>] = []
    let events = AsyncStream<Bool>.makeStream()
    var iterator = events.stream.makeAsyncIterator()
    let scan: @MainActor (Set<pid_t>) async -> Void = { batch in
        batches.append(batch)
        events.continuation.yield(false)
        do { try await Task.sleep(for: .seconds(5)) }
        catch { events.continuation.yield(Task.isCancelled) }
        events.continuation.finish()
    }
    for pid: pid_t in [1, 2, 1] { queue.enqueue(pid, scan: scan) }
    let started = await iterator.next()
    #expect(started == false)
    queue.enqueue(3, scan: scan)
    await Task.yield()
    queue.reset()
    let cancelled = await iterator.next()
    #expect(cancelled == true)
    #expect(batches == [[1, 2]])
}

@MainActor
@Test("暂停保留待处理窗口，恢复后执行，重置丢弃积压任务")
func pausedWindowQueue() async {
    let queue = ThumbnailScanQueue(delay: .zero)
    queue.paused = true
    var batches: [Set<pid_t>] = []
    let delivered = AsyncStream<Void>.makeStream()
    queue.enqueue(42) { batches.append($0); delivered.continuation.finish() }
    await Task.yield()
    #expect(batches.isEmpty)
    queue.paused = false
    for await _ in delivered.stream {}
    #expect(batches == [[42]])
    queue.paused = true
    queue.enqueue(43) { batches.append($0) }
    await Task.yield()
    queue.reset()
    queue.paused = false
    await Task.yield()
    #expect(batches == [[42]])
}

@MainActor
@Test("可见页最多同时抓两张，慢窗口不阻塞其余窗口")
func boundedPreviewWorkers() async {
    var active = 0, peak = 0
    var completed: [Int] = []
    let gate = AsyncStream<Void>.makeStream()
    let timeout = Task {
        try? await Task.sleep(for: .seconds(3))
        gate.continuation.finish()
    }
    defer { timeout.cancel() }
    await loadPreviewBatch(count: 6) { index in
        active += 1
        peak = max(active, peak)
        if index < 2 {
            if active == 1 {
                for await _ in gate.stream { break }
            } else {
                gate.continuation.yield(())
            }
        }
        completed.append(index)
        active -= 1
    }
    #expect(peak == 2)
    #expect(completed.sorted() == Array(0..<6))
    #expect(active == 0)
}

@Test("台前调度关闭稳定后只恢复一次，快速重新开启取消恢复")
func stageManagerTransition() {
    var mode = StageManagerTransition()
    mode.observe(false, now: 0)
    #expect(mode.takeRecovery(now: 1) == false)
    mode.observe(true, now: 2)
    mode.observe(nil, now: 3)
    #expect(mode.enabled)
    mode.observe(false, now: 4)
    #expect(mode.takeRecovery(now: 4.7) == false)
    mode.observe(true, now: 4.75)
    #expect(mode.takeRecovery(now: 6) == false)
    mode.observe(false, now: 7)
    mode.observe(false, now: 7.5)
    #expect(mode.takeRecovery(now: 7.81) == true)
    #expect(mode.takeRecovery(now: 10) == false)
}
