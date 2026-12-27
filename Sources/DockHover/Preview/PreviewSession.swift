import Foundation
import ScreenCaptureKit

/// 一次悬停的所有临时状态。离开图标时统一取消查询和截图，并废弃旧结果。
@MainActor
struct PreviewSession {
    let id = UUID()
    var refreshTask: Task<Void, Never>?
    var pageTask: Task<Void, Never>?
    var sources: [CGWindowID: SCWindow] = [:]
    var schedule = ThumbnailRefreshSchedule<UUID>()

    mutating func reset() {
        refreshTask?.cancel()
        pageTask?.cancel()
        self = PreviewSession()
    }
}
