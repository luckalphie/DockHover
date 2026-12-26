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

    @Test("TTL 内视为新鲜，超过后视为陈旧，pid 不匹配不命中")
    func freshnessAndPIDCheck() {
        let store = ThumbnailStore()
        store.ttl = 60
        let key = WindowKey.windowNumber(CGWindowID(101))
        store.store(image: sampleImage(), key: key, pid: 42, at: 100)

        let entry = store.entry(for: key, pid: 42)
        #expect(entry != nil)
        #expect(store.isFresh(entry!, now: 159))
        #expect(!store.isFresh(entry!, now: 161))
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

        let seeded = store.seed(for: [(key: first, pid: 9), (key: second, pid: 10)], now: 159)
        #expect(seeded.images.count == 1)
        #expect(seeded.images[first]?.state == .cached)
        #expect(seeded.images[second] == nil)
        #expect(seeded.fresh == [first])
        let stale = store.seed(for: [(first, 9)], now: 160)
        #expect(stale.images[first]?.state == .cached)
        #expect(stale.fresh.isEmpty)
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
        for state in [ThumbnailState.corrected, .cached, .loading, .unavailable, .permissionRequired] {
            store.store(Thumbnail(image: sampleImage(), state: state), key: key, pid: 7, at: 65)
        }
        let entry = try #require(store.entry(for: key, pid: 7))
        #expect(entry.capturedAt == 5)
        #expect(!store.isFresh(entry, now: 65))
        #expect(entry.image === image)
    }

    @Test("按实际行宽限制内存，近期访问优先，清空作废旧请求")
    func byteLimitAndLRU() {
        let store = ThumbnailStore()
        #expect(store.maxEntries == 30)
        #expect(store.maxBytes == 40 * 1024 * 1024)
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
}
