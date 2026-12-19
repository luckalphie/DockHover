import Testing
@testable import DockHover

@Suite("窗口切换 MRU 历史")
struct WindowHistoryTests {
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
}
