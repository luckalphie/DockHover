import AppKit

/// 窗口卡片上最小化 / 关闭按钮的共用执行逻辑，Dock 预览与切换器缩略图共用。
/// 只负责系统动作和关闭后的确认轮询；移除卡片、提示条、结束会话等 UI 收尾由各自控制器处理。
@MainActor
enum WindowCardActionRunner {
    enum Action { case minimize, close }

    enum Outcome {
        /// 最小化完成；`wasMinimized` 为 true 表示动作前已最小化（实际是恢复窗口）。
        case minimized(wasMinimized: Bool)
        /// 关闭已确认：窗口已从 WindowServer 消失。
        case closed
        /// 关闭已发出，但约 1.5 秒后窗口仍未消失（例如弹出了未保存提示）。
        case closeTimedOut
    }

    /// 执行窗口动作。最小化失败时向上抛错；关闭吞掉 `close` 自身的错误
    /// （窗口正在消失时 AX element 常已失效），以轮询 `isWindowPresent` 的结果为准。
    /// 任务被取消时抛出 `CancellationError`。
    static func run(_ action: Action, window: AccessibleWindow, application: NSRunningApplication,
                    catalog: WindowCatalog, intent: UUID) async throws -> Outcome {
        switch action {
        case .minimize:
            let wasMinimized = window.isMinimized
            try await catalog.toggleMinimized(window, application: application, intent: intent)
            return .minimized(wasMinimized: wasMinimized)
        case .close:
            try? await catalog.close(window, application: application)
            // 给窗口关闭留出生效时间；最多约 1.5 秒。
            for _ in 0..<15 {
                try await Task.sleep(for: .milliseconds(100))
                if !(await catalog.isWindowPresent(window, application: application)) {
                    return .closed
                }
            }
            return .closeTimedOut
        }
    }
}
