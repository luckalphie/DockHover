import AppKit
import Testing
@testable import DockHover

@Suite("剪贴板图片列表逻辑")
struct ClipboardImageHistoryTests {
    private func hash(_ n: Int) -> String { String(format: "%064d", n) }

    private func inserting(_ items: [ClipboardImageItem], hash n: Int, at date: TimeInterval,
                           limit: Int = ClipboardImageHistoryLogic.defaultMaxItems,
                           app: String? = nil) -> ClipboardImageHistoryLogic.Insertion {
        ClipboardImageHistoryLogic.inserting(items, contentHash: hash(n), pixelWidth: 100 + n, pixelHeight: 50 + n,
                                      byteCount: 1000, sourceApp: app, sourceBundleID: nil,
                                      date: Date(timeIntervalSince1970: date), limit: limit)
    }

    @Test("新图片插入到最前，并标记需要写入文件")
    func insertsNewImageAtTop() {
        let result = inserting([], hash: 1, at: 100)
        #expect(result.items.count == 1)
        #expect(result.items[0].contentHash == hash(1))
        #expect(result.items[0].pixelWidth == 101)
        #expect(result.items[0].pixelHeight == 51)
        #expect(result.items[0].byteCount == 1000)
        #expect(result.items[0].fileName == "\(result.items[0].id.uuidString).png")
        #expect(result.storedItem == result.items[0])
        #expect(result.evicted.isEmpty)
    }

    @Test("相同内容去重：复用旧条目与文件并移到最前")
    func duplicateReusesExistingItem() {
        let first = inserting([], hash: 1, at: 100)
        let second = inserting(first.items, hash: 2, at: 200, app: "Safari")
        let existing = second.items[1]
        let result = inserting(second.items, hash: 1, at: 300, app: "Preview")
        #expect(result.items.count == 2)
        #expect(result.items[0].id == existing.id)
        #expect(result.items[0].contentHash == hash(1))
        #expect(result.items[0].createdAt == Date(timeIntervalSince1970: 300))
        #expect(result.items[0].sourceApp == "Preview")
        #expect(result.items[1].contentHash == hash(2))
        #expect(result.storedItem == nil)
        #expect(result.evicted.isEmpty)
    }

    @Test("默认最多保留 10 张，超出时淘汰最旧图片")
    func defaultLimitEvictsOldest() {
        var items: [ClipboardImageItem] = []
        var evicted: [ClipboardImageItem] = []
        for i in 1...11 {
            let result = inserting(items, hash: i, at: TimeInterval(i))
            items = result.items
            evicted = result.evicted
        }
        #expect(items.count == ClipboardImageHistoryLogic.defaultMaxItems)
        #expect(items.count == 10)
        #expect(items.first?.contentHash == hash(11))
        #expect(items.last?.contentHash == hash(2))
        #expect(evicted.map(\.contentHash) == [hash(1)])
    }

    @Test("上限可配置：limit 为 3 时只保留最新 3 张")
    func configurableLimit() {
        var items: [ClipboardImageItem] = []
        var evicted: [ClipboardImageItem] = []
        for i in 1...5 {
            let result = inserting(items, hash: i, at: TimeInterval(i), limit: 3)
            items = result.items
            evicted = result.evicted
        }
        #expect(items.map(\.contentHash) == [hash(5), hash(4), hash(3)])
        #expect(evicted.map(\.contentHash) == [hash(2)])
        #expect(ClipboardImageHistoryLogic.trimmed(items, limit: 2).map(\.contentHash) == [hash(5), hash(4)])
    }

    @Test("上限非正时不记录")
    func nonPositiveLimitIgnores() {
        let result = inserting([], hash: 1, at: 100, limit: 0)
        #expect(result.items.isEmpty)
        #expect(result.storedItem == nil)
    }

    @Test("删除与移到顶部")
    func removingAndMovingToTop() {
        let a = inserting([], hash: 1, at: 100)
        let b = inserting(a.items, hash: 2, at: 200)
        let c = inserting(b.items, hash: 3, at: 300)
        let targetID = c.items[2].id
        let moved = ClipboardImageHistoryLogic.movingToTop(c.items, id: targetID, date: Date(timeIntervalSince1970: 400))
        #expect(moved.first?.id == targetID)
        #expect(moved.first?.createdAt == Date(timeIntervalSince1970: 400))
        #expect(moved.count == 3)
        let removed = ClipboardImageHistoryLogic.removing(moved, id: targetID)
        #expect(removed.count == 2)
        #expect(!removed.contains { $0.id == targetID })
    }

    @Test("重复图片走截断时被挤掉的条目同样计入 evicted")
    func duplicatePathReportsEvicted() {
        var items: [ClipboardImageItem] = []
        for i in 1...5 {
            items = inserting(items, hash: i, at: TimeInterval(i), limit: 5).items
        }
        // 当前顺序 [5,4,3,2,1]，再次复制最旧的 1 并收紧上限到 3。
        let result = ClipboardImageHistoryLogic.inserting(items, contentHash: hash(1), pixelWidth: 101, pixelHeight: 51,
                                                          byteCount: 1000, sourceApp: nil, sourceBundleID: nil,
                                                          date: Date(timeIntervalSince1970: 600), limit: 3)
        #expect(result.storedItem == nil)
        #expect(result.items.map(\.contentHash) == [hash(1), hash(5), hash(4)])
        #expect(result.evicted.map(\.contentHash) == [hash(3), hash(2)])
    }

    @Test("removedIDs 返回被移除的条目，并可排除撤销窗口内暂留的条目")
    func removedIDs() {
        let a = inserting([], hash: 1, at: 100).items[0]
        let b = inserting([a], hash: 2, at: 200).items[0]
        let c = inserting([b, a], hash: 3, at: 300).items[0]
        let old = [c, b, a]
        #expect(ClipboardImageHistoryLogic.removedIDs(from: old, to: [c, a]) == [b.id])
        #expect(ClipboardImageHistoryLogic.removedIDs(from: old, to: [c, a], deferring: b.id).isEmpty)
        #expect(ClipboardImageHistoryLogic.removedIDs(from: old, to: old).isEmpty)
    }

    @Test("搜索按来源应用或尺寸过滤，不区分大小写")
    func filtering() {
        var items = inserting([], hash: 1, at: 100, app: "Safari").items
        items = inserting(items, hash: 2, at: 200, app: "Preview").items
        // 插入后最新在前：items[0] 是 Preview 的 hash(2)，items[1] 是 Safari 的 hash(1)。
        items[1].pixelWidth = 1920
        items[1].pixelHeight = 1080
        #expect(ClipboardImageHistoryLogic.filtered(items, query: "  ").count == 2)
        #expect(ClipboardImageHistoryLogic.filtered(items, query: "safari").map(\.contentHash) == [hash(1)])
        #expect(ClipboardImageHistoryLogic.filtered(items, query: "1920×1080").map(\.contentHash) == [hash(1)])
        #expect(ClipboardImageHistoryLogic.filtered(items, query: "1920x1080").map(\.contentHash) == [hash(1)])
        #expect(ClipboardImageHistoryLogic.filtered(items, query: "1920 × 1080").map(\.contentHash) == [hash(1)])
        #expect(ClipboardImageHistoryLogic.filtered(items, query: "1920 x 1080").map(\.contentHash) == [hash(1)])
        #expect(ClipboardImageHistoryLogic.filtered(items, query: "1920*1080").map(\.contentHash) == [hash(1)])
        #expect(ClipboardImageHistoryLogic.filtered(items, query: "nomatch").isEmpty)
    }

    @Test("PNG 数据解析出尺寸与内容哈希，相同内容哈希一致、不同内容哈希不同")
    func pngParsing() {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let png = rep.representation(using: .png, properties: [:]) else {
            Issue.record("无法生成测试 PNG")
            return
        }
        let first = ClipboardImagePasteboard.pastedImage(pngData: png)
        let second = ClipboardImagePasteboard.pastedImage(pngData: png)
        #expect(first != nil)
        #expect(first?.pixelWidth == 4)
        #expect(first?.pixelHeight == 3)
        #expect(first?.contentHash == second?.contentHash)
        #expect(first?.contentHash.count == 64)
        #expect(ClipboardImagePasteboard.pastedImage(pngData: Data([0x01, 0x02, 0x03])) == nil)
    }

    @Test("TIFF 与 PNG 可离线往返转换")
    func bitmapConversion() throws {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 6, pixelsHigh: 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let tiff = try #require(rep.representation(using: .tiff, properties: [:]))
        let image = try #require(ClipboardImagePasteboard.convert(png: nil, tiff: tiff))
        #expect(image.pixelWidth == 6)
        #expect(image.pixelHeight == 2)
        let restored = try #require(ClipboardImagePasteboard.tiffData(fromPNG: image.data))
        #expect(NSBitmapImageRep(data: restored)?.pixelsWide == 6)
    }

    private static var pasteboardAvailable: Bool {
        let probe = NSPasteboard.withUniqueName()
        defer { probe.releaseGlobally() }
        probe.clearContents()
        return probe.setString("probe", forType: .string) && probe.string(forType: .string) == "probe"
    }

    @Test("从剪贴板读取 TIFF 图片并转成 PNG 记录", .enabled(if: pasteboardAvailable, "需要系统剪贴板服务"))
    func readsImageFromPasteboard() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 6, pixelsHigh: 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let tiff = rep.representation(using: .tiff, properties: [:])!
        pasteboard.setData(tiff, forType: .tiff)
        let image = ClipboardImagePasteboard.pastedImage(from: pasteboard)
        #expect(image?.pixelWidth == 6)
        #expect(image?.pixelHeight == 2)
        #expect(image != nil)
        if let image, let decoded = NSBitmapImageRep(data: image.data) {
            #expect(decoded.pixelsWide == 6)
        } else {
            Issue.record("剪贴板图片应统一为可解码的 PNG")
        }
    }

    @Test("写回剪贴板：PNG 立即可读，TIFF 在读取时按需转换", .enabled(if: pasteboardAvailable, "需要系统剪贴板服务"))
    func pasteboardItemProvidesPNGAndLazyTIFF() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 5,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let png = rep.representation(using: .png, properties: [:]) else {
            Issue.record("无法生成测试 PNG")
            return
        }
        let item = ClipboardImagePasteboard.pasteboardItem(pngData: png)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        #expect(pasteboard.data(forType: .png) == png)
        guard let tiff = pasteboard.data(forType: .tiff), let decoded = NSBitmapImageRep(data: tiff) else {
            Issue.record("读取 TIFF 时应按需转换出可解码的数据")
            return
        }
        #expect(decoded.pixelsWide == 8)
        #expect(decoded.pixelsHigh == 5)
    }
}

@Test("两次轮询之间短暂激活被忽略应用也跳过，下一轮恢复")
func clipboardSwitchPrivacy() {
    var tracker = ClipboardSourceTracker()
    tracker.activated("secret")
    tracker.activated("browser")
    #expect(tracker.finishInterval(current: "editor", ignored: ["secret"]) == true)
    #expect(!tracker.finishInterval(current: "editor", ignored: ["secret"]) == true)
    #expect(tracker.finishInterval(current: nil, ignored: ["secret"]) == true)
}
