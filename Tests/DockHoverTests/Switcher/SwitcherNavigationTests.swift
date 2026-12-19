import Testing
import Foundation
@testable import DockHover

struct SwitcherNavigationTests {
    @Test("列表模式上下移动，左右不移动")
    func listDelta() {
        #expect(SwitcherNavigation.delta(for: SwitcherNavigation.upKey, columns: 6, isList: true) == -1)
        #expect(SwitcherNavigation.delta(for: SwitcherNavigation.downKey, columns: 6, isList: true) == 1)
        #expect(SwitcherNavigation.delta(for: SwitcherNavigation.leftKey, columns: 6, isList: true) == 0)
        #expect(SwitcherNavigation.delta(for: SwitcherNavigation.rightKey, columns: 6, isList: true) == 0)
    }

    @Test("网格模式左右一列、上下一行")
    func gridDelta() {
        #expect(SwitcherNavigation.delta(for: SwitcherNavigation.leftKey, columns: 4, isList: false) == -1)
        #expect(SwitcherNavigation.delta(for: SwitcherNavigation.rightKey, columns: 4, isList: false) == 1)
        #expect(SwitcherNavigation.delta(for: SwitcherNavigation.upKey, columns: 4, isList: false) == -4)
        #expect(SwitcherNavigation.delta(for: SwitcherNavigation.downKey, columns: 4, isList: false) == 4)
        #expect(SwitcherNavigation.delta(for: 36, columns: 4, isList: false) == nil)
    }

    @Test("边界处停住不循环")
    func clampAtBounds() {
        #expect(SwitcherNavigation.movedIndex(from: 0, delta: -1, count: 5) == 0)
        #expect(SwitcherNavigation.movedIndex(from: 4, delta: 1, count: 5) == 4)
        #expect(SwitcherNavigation.movedIndex(from: 2, delta: 4, count: 5) == 4)
        #expect(SwitcherNavigation.movedIndex(from: 0, delta: 0, count: 0) == 0)
    }
}
