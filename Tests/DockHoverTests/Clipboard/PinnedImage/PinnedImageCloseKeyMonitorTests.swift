import AppKit
import Testing
@testable import DockHover

@MainActor
@Suite("固定窗悬停 ⌘W 关闭")
struct PinnedImageCloseKeyMonitorTests {
    @Test("只识别单独的 ⌘W，排除带 Shift/Control/Option 的组合与其他按键")
    func recognizesOnlyPlainCommandW() {
        #expect(PinnedImageCloseKeyMonitor.isPlainCommandW(keyCode: 13, flags: .maskCommand))
        #expect(!PinnedImageCloseKeyMonitor.isPlainCommandW(keyCode: 13, flags: [.maskCommand, .maskShift]))
        #expect(!PinnedImageCloseKeyMonitor.isPlainCommandW(keyCode: 13, flags: [.maskCommand, .maskControl]))
        #expect(!PinnedImageCloseKeyMonitor.isPlainCommandW(keyCode: 13, flags: [.maskCommand, .maskAlternate]))
        #expect(!PinnedImageCloseKeyMonitor.isPlainCommandW(keyCode: 13, flags: []))
        #expect(!PinnedImageCloseKeyMonitor.isPlainCommandW(keyCode: 12, flags: .maskCommand))
    }

    @Test("命中固定窗时吞掉事件并关闭，长按重复不连关多扇，松开 W 后再按才关闭下一扇")
    func consumesOnlyWhenHitAndIgnoresAutorepeat() {
        let monitor = PinnedImageCloseKeyMonitor()
        var closeCalls = 0
        // 模拟只有 x < 500 区域存在固定窗；其余位置没有固定窗。
        monitor.onShouldCloseAt = { point in
            guard point.x < 500 else { return false }
            closeCalls += 1
            return true
        }

        let inside = CGPoint(x: 100, y: 100)
        // 首次按下：关闭并吞掉，防止其他 App 同时收到 ⌘W。
        #expect(monitor.handle(keyKind: .keyDown, keyCode: 13, flags: .maskCommand, isAutorepeat: false, mouseLocation: inside))
        #expect(closeCalls == 1)
        #expect(monitor.isConsumingChord)

        // 长按自动重复：仍吞掉，但不重复触发关闭。
        for _ in 0..<5 {
            #expect(monitor.handle(keyKind: .keyDown, keyCode: 13, flags: .maskCommand, isAutorepeat: true, mouseLocation: inside))
        }
        #expect(closeCalls == 1)

        // 松开 W：吞掉 keyUp 并解除本次接管。
        #expect(monitor.handle(keyKind: .keyUp, keyCode: 13, flags: .maskCommand, isAutorepeat: false, mouseLocation: inside))
        #expect(!monitor.isConsumingChord)

        // 再次按下：正常关闭下一个。
        #expect(monitor.handle(keyKind: .keyDown, keyCode: 13, flags: .maskCommand, isAutorepeat: false, mouseLocation: inside))
        #expect(closeCalls == 2)
    }

    @Test("鼠标不在固定窗上时完全放行，⌘W 照常传给当前激活的 App")
    func passesThroughWhenCursorNotOverPinnedWindow() {
        let monitor = PinnedImageCloseKeyMonitor()
        var closeCalls = 0
        monitor.onShouldCloseAt = { _ in
            closeCalls += 1
            return false // 没有命中任何固定窗
        }

        let outside = CGPoint(x: 900, y: 900)
        #expect(!monitor.handle(keyKind: .keyDown, keyCode: 13, flags: .maskCommand, isAutorepeat: false, mouseLocation: outside))
        #expect(!monitor.isConsumingChord)
        #expect(!monitor.handle(keyKind: .keyUp, keyCode: 13, flags: .maskCommand, isAutorepeat: false, mouseLocation: outside))
        #expect(closeCalls == 1)
    }

    @Test("先松开 Command 再松开 W 不会把后续的普通字母 w 误吞掉")
    func releasingCommandEarlyResetsChordState() {
        let monitor = PinnedImageCloseKeyMonitor()
        monitor.onShouldCloseAt = { _ in true }

        #expect(monitor.handle(keyKind: .keyDown, keyCode: 13, flags: .maskCommand, isAutorepeat: false, mouseLocation: .zero))
        #expect(monitor.isConsumingChord)
        // Command 先松开（flagsChanged 不含 maskCommand）
        #expect(!monitor.handle(keyKind: .flagsChanged, keyCode: 55, flags: [], isAutorepeat: false, mouseLocation: .zero))
        #expect(!monitor.isConsumingChord)
        // 之后松开 W 不吞掉
        #expect(!monitor.handle(keyKind: .keyUp, keyCode: 13, flags: [], isAutorepeat: false, mouseLocation: .zero))
    }

    @Test("与固定窗控制器集成：按屏幕坐标只关闭重叠窗口中最上面的一扇，并清理快照")
    func closesTopmostPinnedWindowAtPointAndCleansSnapshot() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockHoverTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "DockHoverPinnedCmdWTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ClipboardImageStore(directory: root.appendingPathComponent("ClipboardImages"))
        let controller = ClipboardController(preferences: AppPreferences(defaults: defaults),
                                             options: ClipboardOptions(defaults: defaults),
                                             imageStore: store,
                                             supportDirectory: root.appendingPathComponent("Support"))
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 40,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = rep.representation(using: .png, properties: [:])!

        let item1 = ClipboardImageItem(contentHash: "hash-a", pixelWidth: 40, pixelHeight: 40, byteCount: png.count)
        let item2 = ClipboardImageItem(contentHash: "hash-b", pixelWidth: 40, pixelHeight: 40, byteCount: png.count)
        #expect(store.write(png, for: item1))
        #expect(store.write(png, for: item2))
        controller.applyImages([item1, item2])

        controller.pinImage(item1)
        controller.pinImage(item2)
        #expect(controller.pinnedImageWindows.count == 2)
        #expect(controller.pinnedImageOrder.count == 2)

        let ids = controller.pinnedImageOrder
        let firstWindow = try #require(controller.pinnedImageWindows[ids[0]])
        let secondWindow = try #require(controller.pinnedImageWindows[ids[1]])
        firstWindow.panel.setFrame(NSRect(x: 1000, y: 500, width: 200, height: 200), display: false)
        secondWindow.panel.setFrame(NSRect(x: 1050, y: 520, width: 200, height: 200), display: false)
        secondWindow.panel.orderFrontRegardless()

        let secondSnapshotURL = try #require(secondWindow.snapshot.fileURL)

        // 重叠区：关最后创建（最上面）的 secondWindow，firstWindow 不受影响。
        #expect(controller.closePinnedImageWindow(atScreenPoint: CGPoint(x: 1100, y: 600)))
        #expect(controller.pinnedImageWindows.count == 1)
        #expect(controller.pinnedImageWindows[firstWindow.id] != nil)
        #expect(controller.pinnedImageWindows[secondWindow.id] == nil)
        #expect(!FileManager.default.fileExists(atPath: secondSnapshotURL.path))

        // 空白处：不关闭也不报错。
        #expect(!controller.closePinnedImageWindow(atScreenPoint: CGPoint(x: 300, y: 300)))
        #expect(controller.pinnedImageWindows.count == 1)

        // 再次点击剩余窗口位置：关闭最后一扇。
        #expect(controller.closePinnedImageWindow(atScreenPoint: CGPoint(x: 1020, y: 550)))
        #expect(controller.pinnedImageWindows.isEmpty)
        #expect(controller.pinnedImageOrder.isEmpty)
    }
}
