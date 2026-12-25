import AppKit
import Testing
@testable import DockHover

@Suite("剪贴板图片本地存储")
struct ClipboardImageStoreTests {
    private func makeStore() -> (store: ClipboardImageStore, directory: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockHoverTests-\(UUID().uuidString)", isDirectory: true)
        return (ClipboardImageStore(directory: directory), directory)
    }

    private func makeItem(n: Int = 1) -> ClipboardImageItem {
        ClipboardImageItem(contentHash: String(format: "%064d", n), pixelWidth: 100, pixelHeight: 50,
                           byteCount: 10, sourceApp: nil, sourceBundleID: nil)
    }

    private func makePNG(width: Int, height: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    @Test("写入 PNG：创建 0700 目录与 0600 文件，删除时一并清理")
    func writeAndDelete() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let item = makeItem()
        let png = makePNG(width: 4, height: 3)
        #expect(store.write(png, for: item))
        let fileURL = try #require(store.fileURL(for: item))
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
        let directoryPermissions = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber
        let filePermissions = try FileManager.default.attributesOfItem(atPath: fileURL.path)[.posixPermissions] as? NSNumber
        #expect(directoryPermissions?.intValue == 0o700)
        #expect(filePermissions?.intValue == 0o600)

        store.delete(item)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test("写入失败返回 false 且不留下文件")
    func writeFailure() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockHoverTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        // 目录路径被同名普通文件占用，无法创建目录。
        try Data("occupied".utf8).write(to: directory)
        let store = ClipboardImageStore(directory: directory)
        let item = makeItem()
        #expect(!store.write(makePNG(width: 2, height: 2), for: item))
        #expect(store.existingItems(from: [item], limit: 10).isEmpty)
        #expect(ClipboardImageStore(directory: nil).write(Data(), for: item) == false)
    }

    @Test("启动加载：跳过文件已缺失的条目并按上限截断")
    func existingItemsFiltersMissingFilesAndTrims() {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let a = makeItem(n: 1), b = makeItem(n: 2), c = makeItem(n: 3)
        let png = makePNG(width: 2, height: 2)
        #expect(store.write(png, for: a))
        #expect(store.write(png, for: c))
        // b 的 PNG 文件不存在。
        #expect(store.existingItems(from: [a, b, c], limit: 10).map(\.id) == [a.id, c.id])
        #expect(store.existingItems(from: [a, b, c], limit: 1).map(\.id) == [a.id])
    }

    @Test("启动清理：删除无主 PNG，保留被引用 PNG 与非图片文件")
    func removeOrphans() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let kept = makeItem(n: 1)
        #expect(store.write(makePNG(width: 2, height: 2), for: kept))
        let orphan = directory.appendingPathComponent("\(UUID().uuidString).png")
        let note = directory.appendingPathComponent("note.txt")
        try Data([1, 2, 3]).write(to: orphan)
        try Data("keep".utf8).write(to: note)

        store.removeOrphans(keeping: [kept])

        let keptURL = try #require(store.fileURL(for: kept))
        #expect(FileManager.default.fileExists(atPath: keptURL.path))
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(FileManager.default.fileExists(atPath: note.path))
    }

    @Test("缩略图按最大边长降采样并缓存，删除后缓存失效")
    func thumbnailDownsamplesAndCaches() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let item = makeItem()
        #expect(store.write(makePNG(width: 600, height: 300), for: item))
        let first = try #require(store.thumbnail(for: item))
        let cgImage = try #require(first.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(max(cgImage.width, cgImage.height) <= Int(ClipboardImageStore.defaultThumbnailMaxPixelSize))
        #expect(cgImage.width == 240)
        #expect(cgImage.height == 120)
        // 命中缓存返回同一对象。
        #expect(store.thumbnail(for: item) === first)

        store.delete(item)
        #expect(store.thumbnail(for: item) == nil)
    }

    @Test("悬停预览图：长边不超过上限、小图不放大，单独缓存并在删除后失效")
    func previewImageDownsamplesAndCaches() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let large = makeItem(n: 1)
        #expect(store.write(makePNG(width: 3200, height: 1600), for: large))
        let preview = try #require(store.previewImage(for: large))
        let cgImage = try #require(preview.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(max(cgImage.width, cgImage.height) <= Int(ClipboardImageStore.defaultPreviewMaxPixelSize))
        #expect(cgImage.width == 1600)
        #expect(cgImage.height == 800)
        // 预览图与缩略图分别缓存，不互相复用。
        #expect(store.previewImage(for: large) === preview)
        let thumb = try #require(store.thumbnail(for: large))
        #expect(thumb !== preview)

        let small = makeItem(n: 2)
        #expect(store.write(makePNG(width: 200, height: 100), for: small))
        let smallPreview = try #require(store.previewImage(for: small))
        let smallCG = try #require(smallPreview.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(smallCG.width == 200)
        #expect(smallCG.height == 100)

        store.delete(large)
        #expect(store.previewImage(for: large) == nil)
    }
}
