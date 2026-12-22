import AppKit
import Testing
@testable import DockHover

@Suite("窗口归属解析")
struct WindowOwnerTests {
    @Test("默认归属包含应用的全部窗口")
    func defaultOwnerIncludesEverything() {
        let owner = WindowOwner(application: .current)
        #expect(owner.includes(makeWindow("任意标题")))
    }

    @Test("自定义 scope 只包含匹配的窗口")
    func scopedOwnerFilters() {
        let owner = WindowOwner(application: .current) { $0.title.hasPrefix("Bing - ") }
        #expect(owner.includes(makeWindow("Bing - 首页")))
        #expect(!owner.includes(makeWindow("工作负荷 - Jira")))
    }

    @Test("未命中特殊容器时归属应用自身")
    func fallsBackToApplication() {
        let owner = WindowOwnerResolver().owner(for: .current)
        #expect(owner.application.processIdentifier == NSRunningApplication.current.processIdentifier)
        #expect(owner.includes(makeWindow("任意标题")))
    }

    private func makeWindow(_ title: String) -> AccessibleWindow {
        AccessibleWindow(id: UUID(), element: nil, title: title, frame: .zero,
                         windowNumber: nil, isMinimized: false, canClose: true, canMinimize: true)
    }
}
