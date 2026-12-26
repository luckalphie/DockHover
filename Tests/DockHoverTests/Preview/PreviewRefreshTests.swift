import Foundation
import Testing
@testable import DockHover

@Test("截图按窗口限频，连续失败两次重试后停止，窗口移除时清理状态")
func previewRefreshPolicy() {
    var schedule = ThumbnailRefreshSchedule<UUID>()
    let key = UUID()
    schedule.record(key, success: true, now: 0)
    #expect(!schedule.isDue(key, now: 4))
    #expect(schedule.isDue(key, now: 5))
    schedule.record(key, success: false, now: 5)
    #expect(schedule.isDue(key, now: 6))
    schedule.record(key, success: false, now: 6)
    #expect(!schedule.isDue(key, now: 7))
    schedule.record(key, success: false, now: 8)
    #expect(!schedule.isDue(key, now: 100))
    schedule.retain([])
    #expect(schedule.isDue(key, now: 100))
}

@MainActor
@Test("结束悬停取消任务并清空重试状态")
func previewSessionReset() {
    var session = PreviewSession()
    let token = session.id
    let id = UUID()
    let page = Task<Void, Never> {}
    let refresh = Task<Void, Never> {}
    session.pageTask = page
    session.refreshTask = refresh
    session.schedule.record(id, success: true, now: 0)
    session.reset()
    #expect(session.id != token)
    #expect(page.isCancelled && refresh.isCancelled)
    #expect(session.schedule.isDue(id, now: 1))
    #expect(session.refreshTask == nil && session.pageTask == nil)
}
