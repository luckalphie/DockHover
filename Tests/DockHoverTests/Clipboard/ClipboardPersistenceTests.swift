import AppKit
import Testing
@testable import DockHover

@MainActor
@Suite("剪贴板持久化与重启恢复")
struct ClipboardPersistenceTests {
    private func makeDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DockHoverPersistenceTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func makeOptions(maxImageItems: Int? = nil) -> ClipboardOptions {
        let suite = "DockHoverPersistenceTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let options = ClipboardOptions(defaults: defaults)
        if let maxImageItems { options.maxImageItems = maxImageItems }
        return options
    }

    private func makeController(directory: URL, options: ClipboardOptions? = nil) -> ClipboardController {
        let suite = "DockHoverPersistenceTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let resolvedOptions = options ?? ClipboardOptions(defaults: defaults)
        let store = ClipboardImageStore(directory: directory.appendingPathComponent("ClipboardImages", isDirectory: true))
        return ClipboardController(preferences: AppPreferences(defaults: defaults), options: resolvedOptions,
                                   imageStore: store, supportDirectory: directory)
    }

    private func makePNG(width: Int, height: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    private func makeImage(n: Int) -> ClipboardImageItem {
        ClipboardImageItem(contentHash: String(format: "%064d", n), pixelWidth: 100, pixelHeight: 50,
                           byteCount: 10, sourceApp: nil, sourceBundleID: nil)
    }

    @Test("重启恢复：PNG 文件完整时图片列表与文本列表都保留")
    func restoresImagesAndItems() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = makeImage(n: 1), second = makeImage(n: 2)
        let textItem = ClipboardItem(text: "hello clipboard")
        let writer = makeController(directory: directory)
        #expect(writer.imageStore.write(makePNG(width: 10, height: 6), for: first))
        #expect(writer.imageStore.write(makePNG(width: 10, height: 6), for: second))
        writer.applyImages([first, second])
        writer.items = [textItem]
        writer.persist()
        writer.flushPersistence()

        let reader = makeController(directory: directory)
        #expect(reader.images.map(\.id) == [first.id, second.id])
        #expect(reader.items.map(\.id) == [textItem.id])
    }

    @Test("重启恢复：PNG 文件暂时缺失时条目仍保留，后续 persist 不会把列表写空")
    func missingPNGKeepsEntryAndDoesNotOverwrite() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let kept = makeImage(n: 1), missing = makeImage(n: 2)
        let writer = makeController(directory: directory)
        #expect(writer.imageStore.write(makePNG(width: 10, height: 6), for: kept))
        #expect(writer.imageStore.write(makePNG(width: 10, height: 6), for: missing))
        writer.applyImages([kept, missing])
        writer.persist()
        writer.flushPersistence()
        // 模拟 PNG 文件被外部删除（例如目录被替换、清理工具误删）。
        writer.imageStore.delete(missing)

        let reader = makeController(directory: directory)
        // 缺失 PNG 的条目不应被静默丢弃。
        #expect(reader.images.map(\.id) == [kept.id, missing.id])

        // 任意一次持久化（例如复制文本）后，图片条目仍保留在 clipboard.json 中。
        reader.persist()
        reader.flushPersistence()
        let reloaded = makeController(directory: directory)
        #expect(reloaded.images.map(\.id) == [kept.id, missing.id])
    }

    @Test("启动清理：只删除已不在列表中的残留 PNG，保留被引用与超限条目的文件")
    func removeOrphansKeepsReferencedAndOverLimitFiles() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let kept = makeImage(n: 1)
        let overLimit = makeImage(n: 2)
        let imagesDirectory = directory.appendingPathComponent("ClipboardImages", isDirectory: true)
        let store = ClipboardImageStore(directory: imagesDirectory)
        let writer = makeController(directory: directory, options: makeOptions(maxImageItems: 10))
        #expect(writer.imageStore.write(makePNG(width: 10, height: 6), for: kept))
        #expect(writer.imageStore.write(makePNG(width: 10, height: 6), for: overLimit))
        writer.applyImages([kept, overLimit])
        writer.persist()
        writer.flushPersistence()
        let orphan = imagesDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try Data([1, 2, 3]).write(to: orphan)

        // 上限调成 1：overLimit 被截断出当前列表。截断结果会立即写回持久化，
        // 之后它的 PNG 不再被引用，作为残留文件一并清理。
        let reader = makeController(directory: directory, options: makeOptions(maxImageItems: 1))
        #expect(reader.images.map(\.id) == [kept.id])
        #expect(FileManager.default.fileExists(atPath: store.fileURL(for: kept)!.path))
        #expect(!FileManager.default.fileExists(atPath: store.fileURL(for: overLimit)!.path))
        #expect(!FileManager.default.fileExists(atPath: orphan.path))

        // 再次重启：持久化文件已经是截断后的列表，不会重新出现被淘汰的条目。
        let reloaded = makeController(directory: directory, options: makeOptions(maxImageItems: 1))
        #expect(reloaded.images.map(\.id) == [kept.id])
        let persisted = ClipboardController.loadPersisted(from: directory)
        #expect(persisted.images.map(\.id) == [kept.id])
    }

    @Test("自愈：元数据丢失但 PNG 仍在时，按文件名与创建时间恢复图片列表")
    func recoversImagesWhenMetadataMissingButPNGsRemain() async throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let older = makeImage(n: 1), newer = makeImage(n: 2)
        let writer = makeController(directory: directory)
        #expect(writer.imageStore.write(makePNG(width: 10, height: 6), for: older))
        #expect(writer.imageStore.write(makePNG(width: 14, height: 8), for: newer))
        writer.applyImages([newer, older])
        writer.persist()
        writer.flushPersistence()
        try FileManager.default.removeItem(at: directory.appendingPathComponent("clipboard.json"))
        // 把创建时间拉开，恢复顺序应新在前。
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSinceNow: -600)],
                                              ofItemAtPath: try #require(writer.imageStore.fileURL(for: older)).path)
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSinceNow: -60)],
                                              ofItemAtPath: try #require(writer.imageStore.fileURL(for: newer)).path)
        #expect(ClipboardController.loadPersisted(from: directory).images.isEmpty)

        let reader = makeController(directory: directory)
        #expect(reader.images.map(\.id) == [newer.id, older.id])
        let restored = try #require(reader.images.first)
        #expect(restored.pixelWidth == 14 && restored.pixelHeight == 8)
        // 恢复结果立即写回持久化，且哈希是真实 PNG 的 SHA-256（不是占位 ID）。
        #expect(ClipboardController.loadPersisted(from: directory).images.map(\.id) == [newer.id, older.id])
        let expectedHash = try #require(ClipboardImagePasteboard.pastedImage(pngData: makePNG(width: 14, height: 8))).contentHash
        #expect(reader.images.first(where: { $0.id == newer.id })?.contentHash == expectedHash)
        // 再次复制同一张图时按内容哈希去重（移到顶部而不是新增一条）。
        let pasted = try #require(ClipboardImagePasteboard.pastedImage(pngData: makePNG(width: 14, height: 8)))
        await reader.recordImage(pasted, sourceApp: nil, sourceBundleID: nil)
        reader.flushPersistence()
        #expect(reader.images.count == 2)
        #expect(reader.images.first?.id == newer.id)
    }

    @Test("测试隔离：未传 supportDirectory 时测试进程回退到临时目录，不触碰真实 clipboard.json")
    func defaultSupportDirectoryIsolatedDuringTests() async throws {
        #expect(ClipboardController.isRunningTests)
        let isolatedDefault = try #require(ClipboardController.defaultSupportDirectoryForCurrentProcess())
        #expect(isolatedDefault != ClipboardController.supportDirectoryURL)

        let realURL = try #require(ClipboardController.supportDirectoryURL?.appendingPathComponent("clipboard.json"))
        let before = try? Data(contentsOf: realURL)

        let tempRoot = makeDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let store = ClipboardImageStore(directory: tempRoot.appendingPathComponent("Images", isDirectory: true))
        let options = makeOptions()
        // 故意不传 supportDirectory，模拟测试漏传参数的场景：也必须落到隔离目录。
        let controller = ClipboardController(preferences: AppPreferences(defaults: .standard),
                                             options: options, imageStore: store)
        defer { controller.closeAllPinnedImages() }
        #expect(controller.supportDirectory != ClipboardController.supportDirectoryURL)
        #expect(controller.supportDirectory != nil)
        let pasted = try #require(ClipboardImagePasteboard.pastedImage(pngData: makePNG(width: 12, height: 8)))
        await controller.recordImage(pasted, sourceApp: nil, sourceBundleID: nil)
        controller.flushPersistence()

        if let written = controller.supportDirectory?.appendingPathComponent("clipboard.json") {
            #expect(FileManager.default.fileExists(atPath: written.path))
            #expect(ClipboardController.loadPersisted(from: controller.supportDirectory).images.count == 1)
        }
        // 真实持久化文件保持不变（字节一致，包括不存在的情况）。
        let after = try? Data(contentsOf: realURL)
        #expect(after == before)
    }

    @Test("撤销期内重启不会恢复已删除的最后一张图")
    func explicitEmptyListWins() async throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = makeController(directory: directory)
        let image = try #require(ClipboardImagePasteboard.pastedImage(pngData: makePNG(width: 6, height: 5)))
        await writer.recordImage(image, sourceApp: nil, sourceBundleID: nil)
        let item = try #require(writer.images.first)
        writer.removeImage(item)
        writer.flushPersistence()
        let file = try #require(writer.imageStore.fileURL(for: item))
        let pending = ClipboardImageStore.undoURL(for: file)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(FileManager.default.fileExists(atPath: pending.path))
        #expect(makeController(directory: directory).images.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: pending.path))
        writer.stop()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("重复复制修复丢失文件并保留原 ID，撤销恢复后仍可读取")
    func repairAndUndo() async throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = makeController(directory: directory)
        let image = try #require(ClipboardImagePasteboard.pastedImage(pngData: makePNG(width: 6, height: 5)))
        await writer.recordImage(image, sourceApp: nil, sourceBundleID: nil)
        let item = try #require(writer.images.first)
        writer.imageStore.delete(item)
        await writer.recordImage(image, sourceApp: nil, sourceBundleID: nil)
        writer.removeImage(item)
        writer.undoLastDelete()
        writer.flushPersistence()
        #expect(writer.images.map(\.id) == [item.id])
        let file = try #require(writer.imageStore.fileURL(for: item))
        #expect(try Data(contentsOf: file) == image.data)
    }

    @Test("损坏的元数据被备份，后续写入不覆盖原始字节")
    func archivesBadMetadata() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bad = Data("invalid".utf8)
        try bad.write(to: directory.appendingPathComponent("clipboard.json"))
        let writer = makeController(directory: directory)
        writer.persist()
        writer.flushPersistence()
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let backup = try #require(files.first { $0.lastPathComponent.hasPrefix("clipboard-corrupt-") })
        #expect(try Data(contentsOf: backup) == bad)
    }

    @Test("写入失败不删除旧图片")
    func failedCommitPreservesFiles() async throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = makeController(directory: directory)
        let image = try #require(ClipboardImagePasteboard.pastedImage(pngData: makePNG(width: 5, height: 4)))
        await writer.recordImage(image, sourceApp: nil, sourceBundleID: nil)
        writer.flushPersistence()
        let item = try #require(writer.images.first)
        let file = try #require(writer.imageStore.fileURL(for: item))
        let metadata = directory.appendingPathComponent("clipboard.json")
        try FileManager.default.removeItem(at: metadata)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: false)
        writer.clearImages()
        writer.flushPersistence()
        #expect(try Data(contentsOf: file) == image.data)
    }

    @Test("连续复制按提交顺序保存，清空取消尚未完成的记录")
    func orderedImages() async throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = makeController(directory: directory)
        for width in [5, 7] {
            writer.enqueueImage(png: makePNG(width: width, height: 4), tiff: nil, sourceApp: nil, sourceBundleID: nil)
        }
        await writer.imageTask?.value
        #expect(writer.images.map(\.pixelWidth) == [7, 5])
        writer.enqueueImage(png: makePNG(width: 9, height: 4), tiff: nil, sourceApp: nil, sourceBundleID: nil)
        let pending = writer.imageTask
        writer.clearImages()
        await pending?.value
        writer.flushPersistence()
        #expect(writer.images.isEmpty)
        #expect(makeController(directory: directory).images.isEmpty)
    }
}
