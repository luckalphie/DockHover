import Foundation

/// 桌面指示器仅按显示器和 Space ID 导航。每次选择最多发送一次请求，随后只读确认。
@MainActor
enum DesktopNavigation {
    enum Result: Equatable { case reached, unavailable, timedOut, cancelled }

    static func switchSpace(
        displayID: String, spaceID: UInt64,
        isCurrent: () -> Bool,
        snapshots: () -> [DisplaySpaceSnapshot] = DisplaySpaces.snapshots,
        activate: @MainActor (UInt64, String) -> Bool = DisplaySpaces.activateSpace,
        interval: Duration = .milliseconds(50)
    ) async -> Result {
        func display() -> DisplaySpaceSnapshot? {
            snapshots().first { $0.displayID == displayID && $0.spaces.contains { $0.id == spaceID } }
        }

        guard !Task.isCancelled, isCurrent() else { return .cancelled }
        guard let target = display() else { return .unavailable }
        let source = target.currentSpaceID
        if source == spaceID { return .reached }
        guard activate(spaceID, displayID) else { return .unavailable }

        for _ in 0..<10 {
            do { try await Task.sleep(for: interval) } catch { return .cancelled }
            guard !Task.isCancelled, isCurrent() else { return .cancelled }
            guard let current = display()?.currentSpaceID else { continue }
            if current == spaceID { return .reached }
            // 用户已切到第三个桌面，避免旧操作继续干预。
            if let source, current != source { return .cancelled }
        }
        return .timedOut
    }
}
