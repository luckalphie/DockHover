import Testing
@testable import DockHover

@MainActor
@Suite("桌面指示器直接切换")
struct DesktopNavigationTests {
    private func snapshot(_ current: UInt64?, display: String = "A") -> DisplaySpaceSnapshot {
        DisplaySpaceSnapshot(displayID: display, spaces: [
            DisplaySpace(id: 1, type: 0), DisplaySpace(id: 2, type: 0), DisplaySpace(id: 3, type: 4)
        ], currentSpaceID: current)
    }

    @Test("普通桌面和全屏空间都无需窗口，等待目标屏确认", arguments: [UInt64(2), 3])
    func direct(target: UInt64) async {
        var reads = 0
        var calls = 0
        let result = await DesktopNavigation.switchSpace(displayID: "A", spaceID: target, isCurrent: { true },
            snapshots: {
                reads += 1
                return [snapshot(target, display: "B"), snapshot(reads < 3 ? 1 : target)]
            }, activate: { id, screen in
                calls += 1
                return id == target && screen == "A"
            }, interval: .zero)
        #expect(result == .reached)
        #expect(calls == 1)
        #expect(reads == 3)
    }

    @Test("当前桌面、已删除目标和失效请求不发送切换")
    func noRequest() async {
        for (id, valid, expected) in [(UInt64(1), true, DesktopNavigation.Result.reached),
                                      (99, true, .unavailable), (2, false, .cancelled)] {
            let result = await DesktopNavigation.switchSpace(displayID: "A", spaceID: id, isCurrent: { valid },
                snapshots: { [snapshot(1)] }, activate: { _, _ in Issue.record("多余切换"); return false }, interval: .zero)
            #expect(result == expected)
        }
    }

    @Test("调用失败或系统未切换时不激活 App、不重复请求")
    func failure() async {
        for accepted in [false, true] {
            var count = 0
            let result = await DesktopNavigation.switchSpace(displayID: "A", spaceID: 2, isCurrent: { true },
                snapshots: { [snapshot(1)] }, activate: { _, _ in count += 1; return accepted }, interval: .zero)
            #expect(result == (accepted ? .timedOut : .unavailable))
            #expect(count == 1)
        }
    }

    @Test("新导航和手动切到第三个桌面均终止旧确认")
    func interrupted() async {
        for replaced in [true, false] {
            let navigation = NavigationIntent()
            let token = navigation.begin()
            var current: UInt64 = 1
            let result = await DesktopNavigation.switchSpace(displayID: "A", spaceID: 2,
                isCurrent: { navigation.isCurrent(token) }, snapshots: { [snapshot(current)] },
                activate: { _, _ in
                    if replaced { navigation.begin() }
                    current = replaced ? 2 : 3
                    return true
                }, interval: .zero)
            #expect(result == .cancelled)
        }
    }
}
