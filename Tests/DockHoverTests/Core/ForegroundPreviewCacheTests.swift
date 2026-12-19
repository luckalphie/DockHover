import Testing
import Foundation
import AppKit
import CoreGraphics
@testable import DockHover

@Suite("共享缩略图缓存")
struct ForegroundPreviewCacheTests {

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

    @MainActor
    @Test("ready 截图写入后按进程与窗口号读回，禁用后不再对外暴露但保留共享存储")
    func storeAndReadThumbnail() {
        let cache = ForegroundPreviewCache(catalog: WindowCatalog())
        cache.setEnabled(true)
        cache.store(Thumbnail(image: sampleImage(), state: .ready), pid: 1234, windowID: 5678)

        #expect(cache.thumbnail(pid: 1234, windowID: 5678)?.state == .cached)
        #expect(cache.thumbnail(pid: 1234, windowID: 9999) == nil)
        #expect(cache.thumbnail(pid: 9999, windowID: 5678) == nil)

        cache.setEnabled(false)
        #expect(cache.thumbnail(pid: 1234, windowID: 5678) == nil)
        // 共享存储保留画面，关闭预览不影响切换器复用。
        #expect(cache.thumbnailStore.count == 1)
    }

    @MainActor
    @Test("未就绪或禁用时不写入共享缓存")
    func ignoresUnreadyThumbnails() {
        let cache = ForegroundPreviewCache(catalog: WindowCatalog())
        cache.store(Thumbnail(image: sampleImage(), state: .ready), pid: 1234, windowID: 5678)
        #expect(cache.thumbnail(pid: 1234, windowID: 5678) == nil)

        cache.setEnabled(true)
        cache.store(Thumbnail(image: sampleImage(), state: .loading), pid: 1234, windowID: 5678)
        cache.store(Thumbnail(image: nil, state: .ready), pid: 1234, windowID: 5679)
        #expect(cache.thumbnail(pid: 1234, windowID: 5678) == nil)
        #expect(cache.thumbnail(pid: 1234, windowID: 5679) == nil)
    }
}
