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

        let seeded = store.seed(for: [(key: first, pid: 9), (key: second, pid: 10)])
        #expect(seeded.count == 1)
        #expect(seeded[first]?.state == .cached)
        #expect(seeded[second] == nil)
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

    @Test("清理已关闭窗口时保留 AX key 条目")
    func removesClosedWindowsKeepsAccessibilityKeys() {
        let store = ThumbnailStore()
        let closed = WindowKey.windowNumber(CGWindowID(0xFFFF_FFFE))
        let axKey = WindowKey.accessibility(AXUIElementCreateApplication(getpid()))
        store.store(image: sampleImage(), key: closed, pid: 13, at: 100)
        store.store(image: sampleImage(), key: axKey, pid: 13, at: 100)

        store.removeClosedWindows()
        #expect(store.entry(for: closed, pid: 13) == nil)
        #expect(store.entry(for: axKey, pid: 13) != nil)
    }
}
