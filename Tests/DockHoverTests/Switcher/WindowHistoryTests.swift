import Testing
@testable import DockHover

@Suite("窗口切换 MRU 历史")
struct WindowHistoryTests {
    @Test("快速切换优先使用待激活目标，焦点未知时仅采用前台进程的历史")
    func switchingCurrentFallback() {
        let ids = ["A", "B", "C"]
        func resolve(_ pending: String?, _ focused: String?, _ history: String?) -> String? {
            WindowHistory.switchingCurrent(ids, pending: pending, focused: focused, history: history) { $0 != "C" }
        }
        #expect(resolve("B", "A", "A") == "B")
        #expect(resolve(nil, nil, "B") == "B")
        #expect(resolve(nil, "C", "B") == "B")
        #expect(resolve(nil, nil, "C") == "A")
        #expect(WindowHistory.initialIndex(ids, current: resolve(nil, nil, nil), reverse: false) == 1)
    }

    @Test("记录焦点提升到最前")
    func recordPromotesToFront() {
        var history = WindowHistory<String>()
        history.record("A", at: 1)
        history.record("B", at: 2)
        history.record("C", at: 3)
        #expect(history.recent == ["C", "B", "A"])
        #expect(history.current == "C")
        history.record("B", at: 4)
        #expect(history.recent == ["B", "C", "A"])
    }

    @Test("重复记录同一窗口不改变顺序")
    func repeatedRecordIsIdempotent() {
        var history = WindowHistory<String>()
        history.record("A", at: 1)
        history.record("B", at: 2)
        history.record("A", at: 3)
        #expect(history.recent == ["A", "B"])
    }

    @Test("reconcile 保留 30 秒内的窗口并追加新窗口")
    func reconcileKeepsRecentAndAppendsNew() {
        var history = WindowHistory<String>()
        history.record("A", at: 0)
        history.reconcile(["A", "B"], at: 1)
        #expect(history.recent == ["A", "B"])
        history.reconcile(["B", "C"], at: 32)
        #expect(history.recent == ["B", "C"])
        #expect(history.current == nil)
    }

    @Test("snapshot 只取可见窗口并预排 pending 目标")
    func snapshotFiltersVisibleAndPromotesPending() {
        var history = WindowHistory<String>()
        history.record("A", at: 1)
        history.record("B", at: 2)
        history.record("C", at: 3)
        let visible = Set(["A", "B", "D"])
        #expect(history.snapshot(visible: visible, pending: nil) == ["B", "A"])
        #expect(history.snapshot(visible: visible, pending: "A") == ["A", "B"])
        #expect(history.snapshot(visible: visible, pending: "C") == ["B", "A"])
    }

    @Test("初始选择：正向从当前窗口下一个开始，反向取末尾")
    func initialIndex() {
        let ids = ["A", "B", "C"]
        #expect(WindowHistory.initialIndex(ids, current: "A", reverse: false) == 1)
        #expect(WindowHistory.initialIndex(ids, current: "B", reverse: false) == 0)
        #expect(WindowHistory.initialIndex(ids, current: "A", reverse: true) == 2)
        #expect(WindowHistory.initialIndex(["A"], current: "A", reverse: false) == 0)
    }

    @Test("survivingSelection 处理选中项关闭、索引越界与空可见集合")
    func survivingSelectionBounds() {
        let afterClose = WindowHistory.survivingSelection(["A", "B", "C"], selected: 1, live: ["A", "C"])
        #expect(afterClose?.ids == ["A", "C"])
        #expect(afterClose?.index == 1)
        #expect(WindowHistory.survivingSelection(["A", "B", "C"], selected: 9, live: ["A", "C"])?.index == 1)
        #expect(WindowHistory.survivingSelection(["A", "B"], selected: 0, live: []) == nil)
    }

    @Test("initialIndex 在当前窗口未知或不在列表时从首位开始，反向仍取末项")
    func initialIndexUnknownCurrent() {
        #expect(WindowHistory.initialIndex(["A", "B", "C"], current: nil, reverse: false) == 0)
        #expect(WindowHistory.initialIndex(["A", "B", "C"], current: "Z", reverse: false) == 0)
        #expect(WindowHistory.initialIndex(["A", "B", "C"], current: "B", reverse: true) == 2)
        #expect(WindowHistory.initialIndex(["A"], current: nil, reverse: true) == 0)
    }
}
