import AppKit
import Testing
@testable import DockHover

@MainActor
@Suite("固定图片窗口控制器")
struct PinnedImageWindowTests {
    private func makeController() -> (controller: ClipboardController, directory: URL, options: ClipboardOptions) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockHoverTests-\(UUID().uuidString)", isDirectory: true)
        let imagesDirectory = root.appendingPathComponent("ClipboardImages", isDirectory: true)
        let supportDirectory = root.appendingPathComponent("Support", isDirectory: true)
        let store = ClipboardImageStore(directory: imagesDirectory)
        let suite = "DockHoverPinnedImageTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let options = ClipboardOptions(defaults: defaults)
        // 必须显式隔离 supportDirectory：否则 persist() 会覆盖用户真实的 clipboard.json。
        let controller = ClipboardController(preferences: AppPreferences(defaults: defaults), options: options,
                                             imageStore: store, supportDirectory: supportDirectory)
        // 测试用控制器直接 applyImages 绕过上限淘汰，避免默认 10 张上限干扰。
        return (controller, root, options)
    }

    private func makePNG(width: Int, height: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    @Test("固定图片：每次创建独立的新窗口，可拖动、可关闭、不抢焦点")
    func pinCreatesFloatingWindow() throws {
        let (controller, directory, _) = makeController()
        defer { try? FileManager.default.removeItem(at: directory) }
        let item = ClipboardImageItem(contentHash: "hash-1", pixelWidth: 40, pixelHeight: 20, byteCount: 10)
        #expect(controller.imageStore.write(makePNG(width: 40, height: 20), for: item))
        controller.applyImages([item])

        controller.pinImage(item)
        #expect(controller.pinnedImageWindows.count == 1)
        let window = try #require(controller.pinnedImageWindows.values.first)
        #expect(window.panel.isVisible)
        #expect(window.panel.isMovableByWindowBackground)
        #expect(window.panel.isMovable)
        #expect(window.panel.level == .floating)
        #expect(window.panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(window.panel.collectionBehavior.contains(.stationary))
        #expect(!window.panel.collectionBehavior.contains(.transient))
        #expect(!window.panel.canBecomeKey)
        #expect(!window.panel.canBecomeMain)
        #expect(window.panel.acceptsMouseMovedEvents)
        #expect(window.panel.frame.width > 0 && window.panel.frame.height > 0)

        // 同一张图再次固定：每次都是新建的独立窗口，可多次创建。
        controller.pinImage(item)
        #expect(controller.pinnedImageWindows.count == 2)
        let second = try #require(controller.pinnedImageWindows.values.first(where: { $0.id != window.id }))
        #expect(second.panel !== window.panel)
        #expect(second.panel.isVisible)

        // 关闭其中一个窗口只移除它自己，不影响另一个。
        window.onClose?(window.id)
        #expect(controller.pinnedImageWindows[window.id] == nil)
        #expect(controller.pinnedImageWindows[second.id] != nil)
        #expect(!window.panel.isVisible)
        #expect(second.panel.isVisible)
    }

    @Test("固定窗口与图片列表解耦：删除、清空图片列表不影响已固定窗口")
    func removingImageKeepsPinnedWindows() throws {
        let (controller, directory, options) = makeController()
        defer { try? FileManager.default.removeItem(at: directory) }
        // 图片上限调大到足以同时容纳多张，避免 2 张以上被上限淘汰干扰断言。
        options.maxImageItems = 10
        let first = ClipboardImageItem(contentHash: "hash-a", pixelWidth: 20, pixelHeight: 20, byteCount: 5)
        let second = ClipboardImageItem(contentHash: "hash-b", pixelWidth: 20, pixelHeight: 20, byteCount: 5)
        #expect(controller.imageStore.write(makePNG(width: 20, height: 20), for: first))
        #expect(controller.imageStore.write(makePNG(width: 20, height: 20), for: second))
        controller.applyImages([first, second])
        controller.pinImage(first)
        controller.pinImage(first)
        controller.pinImage(second)
        #expect(controller.pinnedImageWindows.count == 3)

        // 删除条目不会关闭已固定的窗口（窗口持有图片副本）。
        controller.removeImage(first)
        #expect(controller.pinnedImageWindows.count == 3)
        // 清空图片列表也不会关闭已固定的窗口。
        controller.clearImages()
        #expect(controller.pinnedImageWindows.count == 3)
        #expect(controller.pinnedImageWindows.values.allSatisfy { $0.panel.isVisible })

        // 关闭全部（例如退出应用或停用剪贴板历史）。
        controller.closeAllPinnedImages()
        #expect(controller.pinnedImageWindows.isEmpty)
    }

    @Test("固定窗口内容视图不拦截边缘事件，光标缩放由面板统一处理")
    func pinnedWindowUsesFirstMouseHostingView() throws {
        let (controller, directory, _) = makeController()
        defer { try? FileManager.default.removeItem(at: directory) }
        let item = ClipboardImageItem(contentHash: "hash-host", pixelWidth: 40, pixelHeight: 20, byteCount: 10)
        #expect(controller.imageStore.write(makePNG(width: 40, height: 20), for: item))
        controller.applyImages([item])
        controller.pinImage(item)
        defer { controller.closeAllPinnedImages() }
        let window = try #require(controller.pinnedImageWindows.values.first)
        #expect(window.panel.contentView is FirstMouseHostingView<ClipboardPinnedImageView>)
        #expect(window.panel.acceptsMouseMovedEvents)
    }

    @Test("缩放光标区域覆盖八向且避开右上角按钮组（系统 Cursor Rects 几何）")
    func cursorRectZonesCoverEightDirectionsAndExcludeButtons() {
        let size = CGSize(width: 300, height: 240)
        let controls = PinnedImagePanel.controlsRect(contentSize: size)
        let zones = ClipboardPreviewLayout.cursorRectZones(contentSize: size, controlsExclusion: controls)
            .filter { $0.rect.width >= 1 && $0.rect.height >= 1 }
        #expect(zones.count == 8)

        let samples: [CGPoint] = [
            CGPoint(x: 3, y: size.height / 2), CGPoint(x: size.width - 3, y: size.height / 2),
            CGPoint(x: size.width / 2, y: 3), CGPoint(x: size.width / 2, y: size.height - 3),
            CGPoint(x: 3, y: 3), CGPoint(x: size.width - 3, y: 3),
            CGPoint(x: 3, y: size.height - 3), CGPoint(x: size.width - 1, y: size.height - 1),
        ]
        for point in samples {
            let hit = zones.last(where: { $0.rect.contains(point) })
            let matchedEdges = hit?.edges
            #expect(matchedEdges != nil, "点 \(point) 应命中一个缩放区域")
            if let matchedEdges {
                #expect(PinnedImagePanel.cursor(for: matchedEdges) !== NSCursor.arrow)
            }
        }

        // 关闭按钮中心与「更多」按钮中心不被任何缩放区域覆盖。
        for index in [0, 1] {
            let rect = ClipboardPreviewLayout.controlButtonRect(indexFromTrailing: index, contentSize: size)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            #expect(!zones.contains(where: { $0.rect.contains(center) }))
        }
        #expect(PinnedImagePanel.cursor(forContentPoint: CGPoint(x: controls.midX, y: controls.midY), contentSize: size) === NSCursor.arrow)
    }

    @Test("启动清理：上次异常退出残留的 PinnedImages 副本在启动时被清空，正常快照不受影响")
    func startupRemovesStaleSnapshotCopies() throws {
        let directory = makeTempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let imagesDir = directory.appendingPathComponent("ClipboardImages", isDirectory: true)
        let store = ClipboardImageStore(directory: imagesDir)
        let staleFolder = imagesDir.appendingPathComponent("PinnedImages", isDirectory: true)
        try FileManager.default.createDirectory(at: staleFolder, withIntermediateDirectories: true)
        let staleFile = staleFolder.appendingPathComponent("pin-stale.png")
        try Data([1, 2, 3]).write(to: staleFile)

        // 启动一个控制器即触发残留快照清理。
        let controller = makeIsolatedController(store: store, support: directory)
        #expect(!FileManager.default.fileExists(atPath: staleFile.path))

        // 运行中创建的固定窗口快照在关闭窗口时被删除，目录路径只含一层 PinnedImages。
        let item = ClipboardImageItem(contentHash: "hash-snap", pixelWidth: 40, pixelHeight: 20, byteCount: 10)
        #expect(controller.imageStore.write(makePNG(width: 40, height: 20), for: item))
        controller.applyImages([item])
        controller.pinImage(item)
        let window = try #require(controller.pinnedImageWindows.values.first)
        let snapshotURL = try #require(window.snapshot.fileURL)
        #expect(FileManager.default.fileExists(atPath: snapshotURL.path))
        #expect(snapshotURL.deletingLastPathComponent().lastPathComponent == "PinnedImages")
        #expect(!snapshotURL.path.contains("PinnedImages/PinnedImages"))
        controller.closeAllPinnedImages()
        #expect(!FileManager.default.fileExists(atPath: snapshotURL.path))
    }

    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DockHoverPinnedSnapTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func makeIsolatedController(store: ClipboardImageStore, support: URL) -> ClipboardController {
        let suite = "DockHoverPinnedSnapTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return ClipboardController(preferences: AppPreferences(defaults: defaults), options: ClipboardOptions(defaults: defaults),
                                   imageStore: store, supportDirectory: support)
    }
}
