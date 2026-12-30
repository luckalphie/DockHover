import AppKit

/// 窗口卡片上最小化 / 关闭按钮的共用执行逻辑，Dock 预览与切换器（缩略图卡片、列表行）共用。
/// 只负责系统动作和关闭后的确认轮询；移除卡片、提示条、结束会话等 UI 收尾由各自控制器处理。
@MainActor
enum WindowCardActionRunner {
    enum Action { case minimize, close }

    enum Outcome {
        /// 最小化完成；`wasMinimized` 为 true 表示动作前已最小化（实际是恢复窗口）。
        case minimized(wasMinimized: Bool)
        /// 关闭已确认：窗口已销毁或失去原进程归属。
        case closed
        /// 关闭已发出，但约 1.5 秒后窗口仍未消失（例如弹出了未保存提示）。
        case closeTimedOut
    }

    static func run(_ action: Action, window: AccessibleWindow, application: NSRunningApplication,
                    catalog: WindowCatalog, intent: UUID) async throws -> Outcome {
        switch action {
        case .minimize:
            let wasMinimized = window.isMinimized
            try await catalog.toggleMinimized(window, application: application, intent: intent)
            return .minimized(wasMinimized: wasMinimized)
        case .close:
            let previous = try await catalog.close(window, application: application)
            if previous == .gone { return .closed }
            for attempt in 1...75 {
                try await Task.sleep(for: .milliseconds(20))
                if await catalog.confirmClose(window, application: application, previous: previous, checkAX: attempt.isMultiple(of: 15)) {
                    return .closed
                }
            }
            return .closeTimedOut
        }
    }
}
