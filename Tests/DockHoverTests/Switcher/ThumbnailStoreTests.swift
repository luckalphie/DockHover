import Testing
import Foundation
import CoreGraphics
import ApplicationServices
@testable import DockHover

@MainActor
struct ThumbnailStoreTests {

    private func sampleImage() -> CGImage {
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 8))
        return context.makeImage()!
    }

    @Test("正常图不按时间过期，pid 不匹配不命中")
    func freshnessAndPIDCheck() {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(CGWindowID(101))
        store.store(image: sampleImage(), key: key, pid: 42, at: 100)

        let entry = store.entry(for: key, pid: 42)
        #expect(entry != nil)
        #expect(entry?.capturedAt == 100)
        #expect(store.entry(for: key, pid: 43) == nil)
    }

    @Test("超过容量时淘汰最早截图的条目")
    func evictsOldestWhenOverCapacity() {
        let store = ThumbnailStore()
        store.maxEntries = 3
        for index in 0..<4 {
            store.store(image: sampleImage(), key: WindowKey.windowNumber(CGWindowID(200 + UInt32(index))),
                        pid: 7, at: TimeInterval(index))
        }
        #expect(store.count == 3)
        #expect(store.entry(for: WindowKey.windowNumber(CGWindowID(200)), pid: 7) == nil)
        #expect(store.entry(for: WindowKey.windowNumber(CGWindowID(203)), pid: 7) != nil)
    }

    @Test("会话预填只包含 pid 匹配的当前候选")
    func seedMatchesCandidates() {
        let store = ThumbnailStore()
        let first = WindowKey.windowNumber(CGWindowID(301))
        let second = WindowKey.windowNumber(CGWindowID(302))
        store.store(image: sampleImage(), key: first, pid: 9, at: 100)
        store.store(image: sampleImage(), key: second, pid: 9, at: 100)

        var schedule = ThumbnailRefreshSchedule<WindowKey>()
        let seeded = schedule.prepare(first, minimized: false, saved: nil, store: store, key: first, pid: 9, now: 104)
        #expect(seeded?.state == .ready)
        #expect(seeded?.state.label == "")
        #expect(!schedule.shouldCapture(first, minimized: false, now: 104))
        #expect(!schedule.shouldCapture(first, minimized: false, now: 105))
        #expect(schedule.nextRefresh(for: first) == nil)
        #expect(schedule.prepare(second, minimized: false, saved: nil, store: store, key: second, pid: 10, now: 104) == nil)
        let reused = schedule.prepare(first, minimized: false, saved: nil, store: store, key: first, pid: 9, now: 160)
        #expect(reused?.state == .ready)
        #expect(!schedule.shouldCapture(first, minimized: false, now: 160))
    }

    @Test("两个面板重复打开复用截图且不按时间过期，移动不刷新，尺寸变化保留旧图并重新截图")
    func sharedImageAndResize() {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(10)
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let image = sampleImage()
        store.store(image: image, key: key, pid: 42, size: frame.size, at: 100)
        for now in [105.0, 120, 159.99, 160, 86400] {
            var schedule = ThumbnailRefreshSchedule<UUID>()
            let id = UUID()
            let result = schedule.prepare(id, minimized: false, saved: nil, store: store, key: key, pid: 42,
                                          size: frame.offsetBy(dx: 120, dy: 0).size, now: now)
            #expect(result?.image === image)
            #expect(result?.state == .ready)
            #expect(!schedule.shouldCapture(id, minimized: false, now: now))
        }
        var schedule = ThumbnailRefreshSchedule<WindowKey>()
        let first = schedule.prepare(key, minimized: false, saved: nil, store: store, key: key, pid: 42, size: frame.size, now: 101)
        let resized = schedule.prepare(key, minimized: false, saved: first, store: store, key: key, pid: 42,
                                       size: CGSize(width: 850, height: 600), now: 102)
        #expect(resized?.state == .cached)
        #expect(resized?.image === image)
        #expect(schedule.shouldCapture(key, minimized: false, now: 102))
        #expect(store.entry(for: key, pid: 42)?.capturedAt == 100)
    }

    @Test("同一进程窗口只截一次，另一个进程独立截图，清空后旧结果失效")
    func sharedCapture() async {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(21)
        let image = sampleImage()
        var calls = 0
        var resume: CheckedContinuation<Void, Never>?
        let first = Task {
            await store.captureOnce(key: key, pid: 42, size: nil) {
                calls += 1
                await withCheckedContinuation { resume = $0 }
                return Thumbnail(image: image, state: .ready)
            }
        }
        while resume == nil { await Task.yield() }
        let other = await store.captureOnce(key: key, pid: 43, size: nil) {
            calls += 1
            return Thumbnail(image: nil, state: .unavailable)
        }
        #expect(other?.state == .unavailable)
        Task { @MainActor in resume?.resume() }
        let joined = await store.captureOnce(key: key, pid: 42, size: nil) {
            calls += 1
            return Thumbnail(image: nil, state: .unavailable)
        }
        #expect(await first.value?.image === image)
        #expect(joined?.image === image)
        #expect(calls == 2)
        let cleared = await store.captureOnce(key: key, pid: 42, size: nil) {
            store.removeAll()
            return Thumbnail(image: image, state: .ready)
        }
        #expect(cleared == nil)
    }

    @Test("缩放前的截图晚到，不能覆盖新尺寸的结果")
    func lateCaptureAfterResize() async {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(21)
        let image = sampleImage()
        var resume: CheckedContinuation<Void, Never>?
        let pending = Task {
            await store.captureOnce(key: key, pid: 42, size: CGSize(width: 800, height: 600)) {
                await withCheckedContinuation { resume = $0 }
                return Thumbnail(image: image, state: .ready)
            }
        }
        while resume == nil { await Task.yield() }
        let replacement = await store.captureOnce(key: key, pid: 42, size: CGSize(width: 900, height: 600)) {
            Thumbnail(image: image, state: .ready)
        }
        resume?.resume()
        #expect(replacement?.state == .ready)
        #expect(await pending.value == nil)
    }

    @Test("最小化只显示缓存，恢复后重新判断，权限优先于缓存")
    func minimizedAndPermission() {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(12)
        let id = UUID()
        store.store(image: sampleImage(), key: key, pid: 8, at: 100)
        var schedule = ThumbnailRefreshSchedule<UUID>()
        schedule.record(id, success: true, now: 105)
        let cached = schedule.prepare(id, minimized: true, saved: nil, store: store, key: key, pid: 8, now: 106)
        #expect(!schedule.shouldCapture(id, minimized: true, now: 106))
        #expect(schedule.nextRefresh(for: id) == nil)
        #expect(schedule.shouldCapture(id, minimized: false, now: 106))
        #expect(Thumbnail.display(cached, minimized: true, requiresPermission: false).state == .cached)
        #expect(Thumbnail.display(nil, minimized: true, requiresPermission: false).state == .minimized)
        let blocked = Thumbnail.display(cached, minimized: true, requiresPermission: true)
        #expect(blocked.image == nil && blocked.state == .permissionRequired)
    }

    @Test("失败保留旧图，两次重试后停止，校正截图清除失败次数")
    func retryWithFallback() {
        let key = WindowKey.windowNumber(12)
        var schedule = ThumbnailRefreshSchedule<WindowKey>()
        let previous = Thumbnail(image: sampleImage(), state: .ready)
        let failed = Thumbnail(image: nil, state: .unavailable)
        for _ in 0..<3 {
            let result = schedule.finish(key, result: failed, previous: previous)
            #expect(result.state == .cached && result.image === previous.image)
        }
        #expect(schedule.nextRefresh(for: key) == nil)
        let corrected = Thumbnail(image: previous.image, state: .corrected)
        #expect(schedule.finish(key, result: corrected, previous: previous).state == .corrected)
        #expect(schedule.nextRefresh(for: key) == nil)
    }

    @Test("应用退出时清理该进程的截图")
    func removesWindowsForTerminatedPID() {
        let store = ThumbnailStore()
        let first = WindowKey.windowNumber(CGWindowID(401))
        let second = WindowKey.windowNumber(CGWindowID(402))
        store.store(image: sampleImage(), key: first, pid: 11, at: 100)
        store.store(image: sampleImage(), key: second, pid: 12, at: 100)

        store.removeWindows(for: 11)
        #expect(store.entry(for: first, pid: 11) == nil)
        #expect(store.entry(for: second, pid: 12) != nil)
        #expect(store.count == 1)
    }

    @Test("WindowServer 集成：排除无效窗口号",
          .enabled(if: CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) != nil, "需要 WindowServer"))
    func windowServerQuery() {
        #expect(ThumbnailStore.liveWindowIDs([0xFFFF_FFFE]) == [])
    }

    @Test("清理已关闭窗口时保留 AX key 条目")
    func removesClosedWindowsKeepsAccessibilityKeys() {
        let store = ThumbnailStore()
        let closed = WindowKey.windowNumber(CGWindowID(0xFFFF_FFFE))
        let axKey = WindowKey.accessibility(AXUIElementCreateApplication(getpid()))
        store.store(image: sampleImage(), key: closed, pid: 13, at: 100)
        store.store(image: sampleImage(), key: axKey, pid: 13, at: 100)

        store.removeClosedWindows { _ in nil }
        #expect(store.entry(for: closed, pid: 13) != nil)
        store.removeClosedWindows { numbers in
            #expect(numbers == [0xFFFF_FFFE])
            return []
        }
        #expect(store.entry(for: closed, pid: 13) == nil)
        #expect(store.entry(for: axKey, pid: 13) != nil)
    }

    @Test("台前调度校正图跨会话直接显示，激活后正常截图优先且不能降级")
    func correctedPreviewAcrossSessions() throws {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(52)
        let size = CGSize(width: 800, height: 600)
        let corrected = Thumbnail(image: sampleImage(), state: .corrected)
        store.store(corrected, key: key, pid: 7, size: size, at: 10)
        let entry = try #require(store.entry(for: key, pid: 7))
        #expect(entry.isCorrected)
        #expect(entry.satisfiesForegroundEvent(0))
        #expect(!entry.satisfiesForegroundEvent(9))
        store.store(Thumbnail(image: nil, state: .unavailable), key: key, pid: 7, at: 11)
        for now in [12.0, 86400] {
            var session = ThumbnailRefreshSchedule<WindowKey>()
            let reused = session.prepare(key, minimized: false, saved: nil, store: store, key: key, pid: 7, size: size, now: now)
            #expect(reused?.image === corrected.image)
            #expect(reused?.state == .ready)
            #expect(reused?.state.label == "")
            #expect(!session.shouldCapture(key, minimized: false, now: now))
        }
        let normal = sampleImage()
        store.store(Thumbnail(image: normal, state: .ready), key: key, pid: 7, size: size, at: 86401)
        store.store(corrected, key: key, pid: 7, size: size, at: 86402)
        let upgraded = try #require(store.entry(for: key, pid: 7))
        #expect(!upgraded.isCorrected)
        #expect(upgraded.image === normal)
        #expect(upgraded.satisfiesForegroundEvent(86400))
        store.removeClosedWindows { _ in [] }
        #expect(store.count == 0)
    }

    @Test("历史图、校正图、透明图和纯色图都不能刷新正常图的时间")
    func invalidReplacements() throws {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(51)
        let image = sampleImage()
        store.store(image: image, key: key, pid: 7, at: 5)
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        store.store(image: try #require(context.makeImage()), key: key, pid: 7, at: 60)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        store.store(image: try #require(context.makeImage()), key: key, pid: 7, at: 60)
        for state in [ThumbnailState.corrected, .cached, .loading, .unavailable, .protected, .permissionRequired] {
            store.store(Thumbnail(image: sampleImage(), state: state), key: key, pid: 7, at: 65)
        }
        let entry = try #require(store.entry(for: key, pid: 7))
        #expect(entry.capturedAt == 5)
        #expect(entry.image === image)
    }

    @Test("按实际行宽限制内存，近期访问优先，清空作废旧请求")
    func byteLimitAndLRU() {
        let store = ThumbnailStore()
        #expect(store.maxEntries == 60)
        #expect(store.maxBytes == 80 * 1024 * 1024)
        let image = sampleImage()
        let cost = image.bytesPerRow * image.height
        store.maxBytes = 2 * cost
        store.store(image: image, key: .windowNumber(1), pid: 7)
        store.store(image: image, key: .windowNumber(2), pid: 7)
        _ = store.entry(for: .windowNumber(1), pid: 7)
        store.store(image: image, key: .windowNumber(3), pid: 7)
        #expect(store.byteCount == cost * 2)
        #expect(store.entry(for: .windowNumber(2), pid: 7) == nil)
        #expect(store.entry(for: .windowNumber(1), pid: 7) != nil)
        let token = store.generation
        store.removeAll()
        #expect(store.byteCount == 0)
        #expect(token != store.generation)
        store.maxBytes = cost - 1
        store.store(image: image, key: .windowNumber(1), pid: 7)
        #expect(store.count == 0)
    }

    @Test("正常图优先，随后使用历史图、校正图，最终显示不可用")
    func fallbackPriority() {
        let fresh = sampleImage()
        let historical = Thumbnail(image: sampleImage(), state: .cached)
        let corrected = sampleImage()
        let normal = WindowCapture.preferredThumbnail(.straight(fresh), cached: historical)
        #expect(normal.state == .ready)
        #expect(normal.image === fresh)
        let reused = WindowCapture.preferredThumbnail(.corrected(corrected), cached: historical)
        #expect(reused.state == .cached)
        #expect(reused.image === historical.image)
        #expect(WindowCapture.preferredThumbnail(.unavailable, cached: historical).state == .cached)
        #expect(WindowCapture.preferredThumbnail(.corrected(corrected), cached: nil).state == .corrected)
        #expect(WindowCapture.preferredThumbnail(.unavailable, cached: nil).state == .unavailable)
    }

    @Test("透明或纯色画面不能作为正常图，仍优先展示历史图")
    func blankCaptureFallsBackToHistory() throws {
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let transparent = try #require(context.makeImage())
        let historical = Thumbnail(image: sampleImage(), state: .cached)
        let reused = WindowCapture.preferredThumbnail(.straight(transparent), cached: historical)
        #expect(reused.state == .cached)
        #expect(reused.image === historical.image)
        #expect(WindowCapture.preferredThumbnail(.straight(transparent), cached: nil).state == .unavailable)
    }

    @Test("受保护窗口显示专属文案，不回落到旧预览，重试后停止")
    func protectedWindowState() {
        var schedule = ThumbnailRefreshSchedule<Int>()
        let historical = Thumbnail(image: sampleImage(), state: .cached)
        let protected = Thumbnail(image: nil, state: .protected)
        let finished = schedule.finish(1, result: protected, previous: historical)
        #expect(finished.state == .protected)
        #expect(finished.image == nil)
        #expect(finished.state.label == DockHoverLanguage.text("Window protected from capture"))
        #expect(finished.state.label != Thumbnail(image: nil, state: .unavailable).state.label)
        _ = schedule.finish(1, result: protected, previous: historical)
        _ = schedule.finish(1, result: protected, previous: historical)
        #expect(schedule.nextRefresh(for: 1) == nil)
    }
    @Test("全透明窗口跨会话跳过，激活或改变尺寸后允许重试")
    func blankWindowRecovery() async {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(900)
        let size = CGSize(width: 600, height: 500)
        var calls = 0
        for _ in 0..<3 {
            _ = await store.captureOnce(key: key, pid: 10, size: size) {
                calls += 1
                return Thumbnail(image: nil, state: .unavailable, failure: .blank)
            }
        }
        #expect(calls == 1)
        var next = ThumbnailRefreshSchedule<WindowKey>()
        let card = next.prepare(key, minimized: false, saved: nil, store: store, key: key, pid: 10, size: size)
        #expect(card?.state == .unavailable)
        #expect(!next.shouldCapture(key, minimized: false))
        #expect(store.blocked(key, pid: 11, size: size) == nil)
        #expect(store.blocked(key, pid: 10, size: CGSize(width: 700, height: 500)) == nil)
        _ = await store.captureOnce(key: key, pid: 10, size: size) {
            Thumbnail(image: nil, state: .unavailable, failure: .blank)
        }
        store.markChanged(key, pid: 10, event: .activation)
        #expect(store.blocked(key, pid: 10, size: size) == nil)
    }

    @Test("前台点击只解除本窗口的空白记录，普通标记不解除")
    func foregroundClickRetriesBlank() async {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(101)
        _ = await store.captureOnce(key: key, pid: 42, size: nil) {
            Thumbnail(image: nil, state: .unavailable, failure: .blank)
        }
        store.markChanged(key, pid: 42)
        store.markChanged(key, pid: 43, event: .click)
        #expect(store.blocked(key, pid: 42, size: nil) == .unavailable)
        store.markChanged(key, pid: 42, event: .click)
        let image = sampleImage()
        let result = await store.captureOnce(key: key, pid: 42, size: nil) {
            Thumbnail(image: image, state: .ready)
        }
        #expect(result?.image === image)
        #expect(store.attempts == 2)
    }

    @Test("临时错误冷却，权限错误不记忆，保护状态淘汰旧图")
    func failurePolicies() async {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(0xffff_fffe)
        _ = await store.captureOnce(key: key, pid: 1, size: nil) { Thumbnail(image: nil, state: .permissionRequired) }
        #expect(store.blocked(key, pid: 1, size: nil) == nil)
        _ = await store.captureOnce(key: key, pid: 1, size: nil) { Thumbnail(image: nil, state: .unavailable) }
        store.markChanged(key, pid: 1, event: .click)
        #expect(store.blocked(key, pid: 1, size: nil) == .unavailable)
        #expect(store.blocked(key, pid: 1, size: nil, now: ProcessInfo.processInfo.systemUptime + 31) == nil)
        store.store(image: sampleImage(), key: key, pid: 1)
        _ = await store.captureOnce(key: key, pid: 1, size: nil) { Thumbnail(image: nil, state: .protected) }
        #expect(store.count == 0)
        store.markChanged(key, pid: 1, event: .click)
        #expect(store.blocked(key, pid: 1, size: nil) == .protected)
        store.markChanged(key, pid: 1, event: .activation)
        #expect(store.blocked(key, pid: 1, size: nil) == .protected)
        store.removeAll()
        #expect(store.blocked(key, pid: 1, size: nil) == nil)
    }

    @Test("只有变化事件触发按需更新，冷却期间仍有图，激活缩短等待")
    func dirtyEntry() {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(9)
        store.store(image: sampleImage(), key: key, pid: 9, at: 100)
        #expect(!store.needsRefresh(key, pid: 9, now: 9999))
        store.markChanged(key, pid: 9, at: 101)
        #expect(!store.needsRefresh(key, pid: 9, now: 109))
        #expect(store.needsRefresh(key, pid: 9, now: 110))
        store.markChanged(key, pid: 9, event: .activation, at: 104)
        var schedule = ThumbnailRefreshSchedule<WindowKey>()
        let image = schedule.prepare(key, minimized: false, saved: nil, store: store, key: key, pid: 9, now: 105)
        #expect(image?.state == .ready)
        #expect(schedule.shouldCapture(key, minimized: false, now: 105))
        store.store(image: sampleImage(), key: key, pid: 9, at: 106)
        #expect(!store.needsRefresh(key, pid: 9, now: 9999))
    }
    @Test("关闭台前调度后只补缺图和校正图，保护状态及正常截图保留")
    func stageManagerRecovery() async {
        let store = ThumbnailStore()
        store.stageManagerEnabled = true
        let normal = sampleImage()
        store.store(image: normal, key: .windowNumber(1), pid: 7)
        store.store(Thumbnail(image: sampleImage(), state: .corrected), key: .windowNumber(2), pid: 7)
        let protected = WindowKey.windowNumber(0xffff_fffe)
        _ = await store.captureOnce(key: protected, pid: 7, size: nil) { Thumbnail(image: nil, state: .protected) }
        for id: CGWindowID in [3, 4] {
            _ = await store.captureOnce(key: .windowNumber(id), pid: 7, size: nil) {
                Thumbnail(image: nil, state: .unavailable, failure: id == 3 ? .blank : nil)
            }
        }
        store.stageManagerEnabled = false
        let targets = store.recoverAfterStageManager(candidates: [
            .init(key: .windowNumber(5), pid: 7), .init(key: .windowNumber(1), pid: 7),
            .init(key: protected, pid: 7)
        ])
        #expect(targets == [7: [2, 3, 4, 5]])
        #expect(store.blocked(protected, pid: 7, size: nil) == .protected)
        #expect(store.entry(for: .windowNumber(1), pid: 7)?.image === normal)
        var schedule = ThumbnailRefreshSchedule<WindowKey>()
        for id: CGWindowID in 1...4 {
            let key = WindowKey.windowNumber(id)
            let thumbnail = schedule.prepare(key, minimized: false, saved: nil, store: store, key: key, pid: 7)
            #expect((thumbnail?.image != nil) == (id <= 2))
            #expect(schedule.shouldCapture(key, minimized: false) == (id != 1))
        }
    }

    @Test("空白图按模式冷却，不会因计时主动发起截图", arguments: [true, false])
    func blankRetryDeadline(stageManager: Bool) async {
        let store = ThumbnailStore()
        store.stageManagerEnabled = stageManager
        let key = WindowKey.windowNumber(5)
        let before = ProcessInfo.processInfo.systemUptime
        _ = await store.captureOnce(key: key, pid: 8, size: nil) {
            Thumbnail(image: nil, state: .unavailable, failure: .blank)
        }
        let delay: TimeInterval = stageManager ? 120 : 10
        #expect(store.blocked(key, pid: 8, size: nil, now: before + delay - 1) == .unavailable)
        #expect(store.blocked(key, pid: 8, size: nil, now: ProcessInfo.processInfo.systemUptime + delay) == nil)
        #expect(store.attempts == 1)
    }

    @Test("台前调度切换前的空白结果不能重新阻止截图")
    func discardPreviousModeCapture() async {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(6)
        let result = await store.captureOnce(key: key, pid: 9, size: nil) {
            _ = store.recoverAfterStageManager()
            return Thumbnail(image: nil, state: .unavailable, failure: .blank)
        }
        #expect(result == nil)
        #expect(store.blocked(key, pid: 9, size: nil) == nil)
    }
    @Test("截图开始后的变化仍需刷新，质量优先回退不进入失败冷却")
    func interactionDuringCapture() async throws {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(35)
        let image = sampleImage()
        let capture = await store.captureOnce(key: key, pid: 1, size: nil) {
            store.markChanged(key, pid: 1)
            return Thumbnail(image: image, state: .ready)
        }
        store.store(try #require(capture), key: key, pid: 1)
        #expect(store.needsRefresh(key, pid: 1, now: ProcessInfo.processInfo.systemUptime + 11))
        let fallback = await store.captureOnce(key: key, pid: 1, size: nil) {
            WindowCapture.preferredThumbnail(.corrected(image), cached: store.thumbnail(for: key, pid: 1))
        }
        #expect(fallback?.state == .cached)
        #expect(store.blocked(key, pid: 1, size: nil) == nil)
    }
    @Test("前台连续点击不会重复重试刚失败的空白图")
    func foregroundAttemptCooldown() async {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(10)
        _ = await store.captureOnce(priority: .foreground, key: key, pid: 3, size: nil) {
            Thumbnail(image: nil, state: .unavailable, failure: .blank)
        }
        store.markChanged(key, pid: 3, event: .click)
        #expect(store.blocked(key, pid: 3, size: nil) == .unavailable)
        store.markChanged(key, pid: 3, event: .activation, at: ProcessInfo.processInfo.systemUptime + 6)
        #expect(store.blocked(key, pid: 3, size: nil) == nil)
    }

    @Test("可见窗口可替换后台请求，取消排队的任务不会占用名额")
    func interactiveUpgrade() async {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(16)
        let gate = AsyncStream<Void>.makeStream()
        let started = AsyncStream<Void>.makeStream()
        let first = Task {
            await store.captureOnce(priority: .maintenance, key: key, pid: 3, size: nil) {
                started.continuation.yield(())
                for await _ in gate.stream { break }
                return Thumbnail(image: nil, state: .unavailable)
            }
        }
        for await _ in started.stream { break }
        let queued = Task {
            await store.captureOnce(priority: .foreground, key: .windowNumber(17), pid: 3, size: nil) {
                Issue.record("已取消的后台任务不应进入捕获")
                return Thumbnail(image: nil, state: .unavailable)
            }
        }
        await Task.yield()
        queued.cancel()
        let image = sampleImage()
        let result = await store.captureOnce(priority: .selected, key: key, pid: 3, size: nil) {
            Thumbnail(image: image, state: .ready)
        }
        gate.continuation.finish()
        #expect(await queued.value == nil)
        #expect(await first.value == nil)
        #expect(result?.image === image)
        #expect(store.blocked(key, pid: 3, size: nil) == nil)
    }

    @Test("后台尺寸变更请求不能取消进行中的可见窗口截图")
    func backgroundResizeDoesNotCancelVisibleCapture() async {
        let store = ThumbnailStore()
        let key = WindowKey.windowNumber(18)
        let image = sampleImage()
        let started = AsyncStream<Void>.makeStream()
        var resume: CheckedContinuation<Void, Never>?
        let visible = Task {
            await store.captureOnce(priority: .visible, key: key, pid: 42, size: CGSize(width: 800, height: 600)) {
                started.continuation.yield(())
                await withCheckedContinuation { resume = $0 }
                return Thumbnail(image: image, state: .ready)
            }
        }
        for await _ in started.stream { break }
        let background = await store.captureOnce(priority: .maintenance, key: key, pid: 42, size: CGSize(width: 900, height: 600)) {
            Issue.record("不应启动新尺寸的后台截图")
            return Thumbnail(image: image, state: .ready)
        }
        resume?.resume()
        let visibleResult = await visible.value
        #expect(visibleResult?.image === image)
        #expect(background == nil)
    }
}
