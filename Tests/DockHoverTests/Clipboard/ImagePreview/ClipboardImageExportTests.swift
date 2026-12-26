import AppKit
import Testing
@testable import DockHover

@MainActor
@Suite("图片「更多」菜单与导出")
struct ClipboardImageExportTests {
    private func makeItem(width: Int = 40, height: Int = 20) -> (item: ClipboardImageItem, store: ClipboardImageStore, directory: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockHoverExportTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = ClipboardImageStore(directory: directory)
        let item = ClipboardImageItem(contentHash: "hash-\(UUID().uuidString)", pixelWidth: width, pixelHeight: height, byteCount: 10)
        #expect(store.write(makePNG(width: width, height: height), for: item))
        return (item, store, directory)
    }

    private func makePNG(width: Int, height: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    @Test("菜单包含三个操作，顺序为：用「预览」打开、保存到下载、另存为")
    func menuItemsOrderAndTitles() {
        let items = ClipboardImageMenuItem.allCases
        #expect(items == [.openInPreview, .saveToDownloads, .saveAs])
        #expect(items.map(\.titleKey) == ["Open in Preview", "Save to Downloads", "Save As…"])
        // 每个菜单项都有本地化标题与图标。
        for item in items {
            #expect(!item.title.isEmpty)
            #expect(NSImage(systemSymbolName: item.systemImage, accessibilityDescription: nil) != nil)
        }
    }

    @Test("保存文件名带时间戳，重名时自动追加序号不覆盖")
    func defaultFileNameAndUniqueDestination() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let date = Date(timeIntervalSince1970: 1_703_000_000) // 2023-12-19 15:33:20 UTC → 23:33:20 +08
        #expect(ClipboardImageExport.defaultFileName(date: date, calendar: calendar) == "DockHover-20231219-233320.png")

        let directory = URL(fileURLWithPath: "/tmp/Downloads", isDirectory: true)
        let existing: Set<String> = [
            directory.appendingPathComponent("DockHover-20231219-233320.png").path,
            directory.appendingPathComponent("DockHover-20231219-233320-1.png").path,
        ]
        let destination = ClipboardImageExport.uniqueDestination(in: directory, fileName: "DockHover-20231219-233320.png") {
            existing.contains($0)
        }
        #expect(destination.lastPathComponent == "DockHover-20231219-233320-2.png")

        let free = ClipboardImageExport.uniqueDestination(in: directory, fileName: "DockHover-20231219-233320.png") { _ in false }
        #expect(free.lastPathComponent == "DockHover-20231219-233320.png")
    }

    @Test("保存到下载：写入 PNG、不覆盖同名文件，目录缺失时自动创建")
    func saveToDownloadsCopiesPNGWithoutOverwriting() throws {
        let (item, store, sourceDirectory) = makeItem()
        defer { try? FileManager.default.removeItem(at: sourceDirectory) }
        let downloads = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockHoverDownloads-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: downloads) }
        // 目录不存在时自动创建。
        let first = try #require(ClipboardImageExport.saveToDownloads(for: item, store: store, downloadsDirectory: downloads,
                                                                       fileName: "shot.png"))
        #expect(first.lastPathComponent == "shot.png")
        #expect(FileManager.default.fileExists(atPath: first.path))
        #expect(try Data(contentsOf: first) == (try Data(contentsOf: try #require(store.fileURL(for: item)))))

        // 同名文件已存在：追加序号，原文件保持不变。
        let original = try Data(contentsOf: first)
        let second = try #require(ClipboardImageExport.saveToDownloads(for: item, store: store, downloadsDirectory: downloads,
                                                                        fileName: "shot.png"))
        #expect(second.lastPathComponent == "shot-1.png")
        #expect(try Data(contentsOf: first) == original)
        #expect(FileManager.default.fileExists(atPath: second.path))
    }

    @Test("保存到下载：PNG 文件缺失时返回 nil，不留下空文件")
    func saveToDownloadsFailsWhenSourceMissing() throws {
        let (item, store, sourceDirectory) = makeItem()
        defer { try? FileManager.default.removeItem(at: sourceDirectory) }
        store.delete(item)
        let downloads = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockHoverDownloads-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: downloads) }
        let result = ClipboardImageExport.saveToDownloads(for: item, store: store, downloadsDirectory: downloads, fileName: "shot.png")
        #expect(result == nil)
        #expect(!FileManager.default.fileExists(atPath: downloads.appendingPathComponent("shot.png").path))
    }

    @Test("用「预览」打开：把原始 PNG 复制到临时目录，重复打开复用同一文件")
    func openInPreviewWritesTemporaryPNG() throws {
        let (item, store, sourceDirectory) = makeItem()
        defer { try? FileManager.default.removeItem(at: sourceDirectory) }
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockHoverOpenInPreview-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let url = try #require(ClipboardImageExport.openInPreview(for: item, store: store, temporaryDirectory: temp))
        #expect(url.lastPathComponent == item.fileName)
        #expect(url.pathExtension == "png")
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try Data(contentsOf: url) == (try Data(contentsOf: try #require(store.fileURL(for: item)))))

        let again = try #require(ClipboardImageExport.openInPreview(for: item, store: store, temporaryDirectory: temp))
        #expect(again == url)

        // 源文件缺失：返回 nil。
        store.delete(item)
        #expect(ClipboardImageExport.openInPreview(for: item, store: store, temporaryDirectory: temp) == nil)
    }

    @Test("「更多」按钮锚点位于右上角按钮组从右往左第 2 个按钮中心")
    func menuAnchorTargetsMoreButton() {
        let contentSize = CGSize(width: 400, height: 300)
        let frame = CGRect(origin: .zero, size: contentSize)
        let panel = PinnedImagePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = FirstMouseHostingView(rootView: ClipboardPinnedImageView(image: NSImage(), onClose: {}))
        host.frame = CGRect(origin: .zero, size: contentSize)
        panel.contentView = host
        let anchor = ClipboardImageMenuAction.anchor(for: host, window: panel)
        #expect(anchor?.view === host)
        let more = PinnedImagePanel.moreButtonRect(contentSize: contentSize)
        // 锚点取按钮下边缘左角：菜单顶边贴住按钮下边缘、左边缘与按钮对齐。
        #expect(anchor?.contentPoint.x == more.minX)
        #expect(anchor?.contentPoint.y == more.minY)
        // 宿主视图不是该窗口的内容视图时不返回锚点。
        let other = PinnedImagePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        #expect(ClipboardImageMenuAction.anchor(for: host, window: other) == nil)
        panel.orderOut(nil)
        other.orderOut(nil)
    }

    @Test("预览窗「更多」按钮锚点位于右上角按钮组从右往左第 2 个按钮中心，不依赖 keyWindow")
    func menuAnchorUsesHitHostNotKeyWindow() throws {
        let contentSize = CGSize(width: 400, height: 300)
        let frame = CGRect(origin: .zero, size: contentSize)
        let preview = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        preview.contentView = FirstMouseHostingView(rootView: ClipboardImagePreviewView(image: NSImage(), onPin: {}))
        preview.contentView?.frame = CGRect(origin: .zero, size: contentSize)
        // 另一个无关窗口（模拟 NSApp.keyWindow 是别的主面板）。
        let other = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        other.contentView = NSView(frame: CGRect(origin: .zero, size: contentSize))
        other.makeKey()
        defer {
            preview.orderOut(nil)
            other.orderOut(nil)
            FirstMouseHit.last = nil
        }
        let host = try #require(preview.contentView)
        // 命中测试模拟鼠标按下预览窗的宿主视图（不依赖 keyWindow）。
        _ = host.hitTest(NSPoint(x: 200, y: 150))
        let anchor = try #require(ClipboardImageMenuAction.anchorForCurrentHost())
        #expect(anchor.view === host)
        let more = ClipboardPreviewLayout.controlButtonRect(indexFromTrailing: 1, contentSize: contentSize)
        // 锚点取按钮下边缘左角（菜单顶边贴住按钮下边缘、左边缘对齐）。
        #expect(anchor.contentPoint.x == more.minX)
        #expect(anchor.contentPoint.y == more.minY)
        #expect(other.isKeyWindow || !preview.isKeyWindow)
    }

    @Test("固定窗口从列表删除条目后仍可导出自己的 PNG 副本")
    func pinnedWindowExportSurvivesListRemoval() async throws {
        let (_, store, sourceDirectory) = makeItem()
        defer { try? FileManager.default.removeItem(at: sourceDirectory) }
        let suite = "DockHoverExportActionTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let options = ClipboardOptions(defaults: defaults)
        let controller = ClipboardController(preferences: AppPreferences(defaults: defaults), options: options,
                                             imageStore: store,
                                             supportDirectory: sourceDirectory.appendingPathComponent("Support", isDirectory: true))
        // 走真实记录路径写入条目 PNG（applyImages 只切换列表，不会写文件）。
        let pasted = try #require(ClipboardImagePasteboard.pastedImage(pngData: makePNG(width: 40, height: 20)))
        await controller.recordImage(pasted, sourceApp: nil, sourceBundleID: nil)
        let recorded = try #require(controller.images.first)

        // 固定窗口：持有图片副本（与列表解耦），窗口模型持有条目快照与自己的 PNG 副本。
        controller.pinImage(recorded)
        let pinned = try #require(controller.pinnedImageWindows.values.first)
        #expect(pinned.snapshot.item.id == recorded.id)
        let snapshotURL = try #require(pinned.snapshot.fileURL)
        // 固定后新复制了一张图片：旧条目超出图片上限被淘汰（其 PNG 被删除），固定窗口仍能导出自己的副本。
        let another = try #require(ClipboardImagePasteboard.pastedImage(pngData: makePNG(width: 60, height: 30)))
        options.maxImageItems = 1
        await controller.recordImage(another, sourceApp: nil, sourceBundleID: nil)
        controller.flushPersistence()
        #expect(!controller.images.contains(where: { $0.id == recorded.id }))
        #expect(!FileManager.default.fileExists(atPath: try #require(store.fileURL(for: recorded)).path))
        #expect(FileManager.default.fileExists(atPath: snapshotURL.path))
        let downloads = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockHoverActionDownloads-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: downloads) }
        let saved = try #require(ClipboardImageExport.saveToDownloads(from: snapshotURL,
                                                                       downloadsDirectory: downloads, fileName: "action.png"))
        #expect(FileManager.default.fileExists(atPath: saved.path))
        #expect(saved.lastPathComponent == "action.png")
        // 菜单项执行入口与导出逻辑一致：openInPreview 生成临时 PNG。
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockHoverActionTemp-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let previewURL = try #require(ClipboardImageExport.openInPreview(from: snapshotURL, fileName: recorded.fileName,
                                                                         temporaryDirectory: temp))
        #expect(FileManager.default.fileExists(atPath: previewURL.path))
        // 关闭固定窗口会清理它自己的 PNG 副本。
        controller.closeAllPinnedImages()
        #expect(!FileManager.default.fileExists(atPath: snapshotURL.path))
    }

    @Test("菜单定位点用 flipped 视图坐标：菜单顶边落在按钮下边缘、正好在按钮下方")
    func menuPopUpPointIsBelowButton() throws {
        let contentSize = CGSize(width: 400, height: 300)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: contentSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = FirstMouseHostingView(rootView: ClipboardImagePreviewView(image: NSImage(), onPin: {}))
        host.frame = CGRect(origin: .zero, size: contentSize)
        panel.contentView = host
        defer { panel.orderOut(nil) }
        // SwiftUI 宿主视图是 flipped 的：原点在左上。
        #expect(host.isFlipped)

        // 按钮区域（窗口内容坐标，左下原点）。
        let more = ClipboardPreviewLayout.controlButtonRect(indexFromTrailing: 1, contentSize: contentSize)

        // 1) 锚点是按钮下边缘左角（窗口内容坐标）。
        let anchor = try #require(ClipboardImageMenuAction.anchor(for: host, window: panel))
        #expect(anchor.contentPoint.x == more.minX)
        #expect(anchor.contentPoint.y == more.minY)

        // 2) 窗口内容坐标 → 宿主 flipped 坐标（Y 轴翻转）。
        let flipped = FirstMouseHostingView<ClipboardImagePreviewView>.hostingPoint(fromContentPoint: anchor.contentPoint, in: host)
        #expect(flipped.y == contentSize.height - more.minY)
        #expect(flipped.x == more.minX)

        // 3) 菜单锚点：flipped 坐标下 NSMenu 的定位语义是 `menuTop(内容坐标) = 视图高 - 点.y + 5`，
        //    因此锚点要在 flipped 坐标里把 y 往下推 5，才能让菜单顶边正好落在按钮下边缘。
        let menuPoint = FirstMouseHostingView<ClipboardImagePreviewView>.menuAnchorPoint(flippedPoint: flipped, in: host)
        #expect(menuPoint.x == more.minX)
        #expect(menuPoint.y == flipped.y + 5)
        // 反推菜单顶边（窗口内容坐标）应等于按钮下边缘。
        let menuTop = contentSize.height - menuPoint.y + 5
        #expect(abs(menuTop - more.minY) < 0.5)
        // 菜单在按钮下方（内容坐标 Y 更小 = 更靠下）。
        #expect(menuTop < more.midY)
    }

    @Test("菜单选择回调把对应菜单项传回，且只回调一次")
    func menuSelectionCallback() {
        let presenter = ClipboardImageMenuPresenter()
        var selected: [ClipboardImageMenuItem] = []
        let menu = presenter.makeMenu { selected.append($0) }
        #expect(menu.items.count == 3)
        #expect(menu.items.map(\.title) == ClipboardImageMenuItem.allCases.map(\.title))
        #expect(menu.items.map(\.tag) == ClipboardImageMenuItem.allCases.map(\.rawValue))
        #expect(menu.items.allSatisfy { $0.target === presenter && $0.action != nil })

        // 模拟点击第 2 项（保存到下载），走与真实点击相同的回调路径。
        presenter.simulateSelection(of: .saveToDownloads, in: menu)
        #expect(selected == [.saveToDownloads])
        // 再次触发不会重复回调（回调已清空）。
        presenter.simulateSelection(of: .saveAs, in: menu)
        #expect(selected == [.saveToDownloads])
    }
}
