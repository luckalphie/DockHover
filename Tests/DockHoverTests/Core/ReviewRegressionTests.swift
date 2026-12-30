import AppKit
import Testing
@testable import DockHover

@Suite("稳定性回归")
struct ReviewRegressionTests {
    @Test("隐藏窗口需要 AX 销毁或从可见转为隐藏且窗口列表确认移除")
    func hiddenWindowConfirmation() {
        typealias Presence = WindowCatalog.Presence
        #expect(!Presence.hidden.confirmsClose(previous: .hidden, invalidElement: false, listed: false))
        #expect(!Presence.hidden.confirmsClose(previous: .visible, invalidElement: false, listed: nil))
        #expect(!Presence.hidden.confirmsClose(previous: .visible, invalidElement: false, listed: true))
        #expect(Presence.hidden.confirmsClose(previous: .visible, invalidElement: false, listed: false))
        #expect(!Presence.hidden.confirmsClose(previous: .hidden, invalidElement: true, listed: nil))
        #expect(Presence.hidden.confirmsClose(previous: .visible, invalidElement: true, listed: nil))
        #expect(!Presence.unknown.confirmsClose(previous: .visible, invalidElement: false, listed: nil))
    }

    @Test("批量查询去重且不对空集合发起请求，区分空结果和失败")
    func windowDescriptionBatch() throws {
        var calls = 0
        let rows = WindowServerDescriptions.indexed([11, 11, 0, 12]) { ids in
            calls += 1
            #expect(ids.sorted() == [11, 12])
            return [[kCGWindowNumber: 11, kCGWindowOwnerPID: 7, kCGWindowLayer: 0, kCGWindowSharingState: 1]]
        }
        let row = try #require(rows?[11])
        guard case .shareable = WindowSharingCheck.check(description: row, windowNumber: 11, pid: 7) else {
            Issue.record("未复用有效窗口描述")
            return
        }
        guard case .unavailable = WindowSharingCheck.check(description: row, windowNumber: 11, pid: 8) else {
            Issue.record("不应使用其他进程的窗口")
            return
        }
        let empty = WindowServerDescriptions.indexed([]) { _ in calls += 1; return nil }
        #expect(empty?.isEmpty == true)
        #expect(calls == 1)
        #expect(WindowServerDescriptions.indexed([12]) { _ in nil } == nil)
        #expect(WindowServerDescriptions.indexed([12]) { _ in [] }?.isEmpty == true)
    }

    @MainActor
    @Test("关闭确认区分隐藏、销毁、查询失败与窗口归属变化")
    func windowPresence() {
        typealias Presence = WindowCatalog.Presence
        let visible: [CFString: Any] = [
            kCGWindowNumber: NSNumber(value: 42),
            kCGWindowOwnerPID: NSNumber(value: 7),
            kCGWindowIsOnscreen: NSNumber(value: true),
            kCGWindowAlpha: NSNumber(value: 1),
        ]
        var hidden = visible
        hidden[kCGWindowIsOnscreen] = NSNumber(value: false)
        var transparent = visible
        transparent[kCGWindowAlpha] = NSNumber(value: 0)
        #expect(Presence.resolve([visible], number: 42, pid: 7) == .visible)
        #expect(Presence.resolve([hidden], number: 42, pid: 7) == .hidden)
        #expect(Presence.resolve([transparent], number: 42, pid: 7) == .hidden)
        #expect(Presence.resolve([visible], number: 42, pid: 8) == .gone)
        #expect(Presence.resolve([], number: 42, pid: 7) == .gone)
        #expect(Presence.resolve(nil, number: 42, pid: 7) == .unknown)
        #expect(Presence.resolve([visible], number: 43, pid: 7) == .unknown)
    }

    @Test("启动器保留多个命令的顺序，仅合并连续刷新")
    func launcherCommandQueue() {
        var queue = LauncherCommandQueue()
        queue.enqueue("restoreHidden", identifier: "first")
        queue.enqueue("restoreHidden", identifier: "second")
        queue.enqueue("refresh")
        queue.enqueue("refresh")
        queue.enqueue("resetLayout")
        queue.enqueue("refresh")
        let commands = queue.drain()
        #expect(commands.map(\.name) == ["restoreHidden", "restoreHidden", "refresh", "resetLayout", "refresh"])
        #expect(commands.prefix(2).map(\.identifier) == ["first", "second"])
        #expect(queue.drain().isEmpty)
    }
}
