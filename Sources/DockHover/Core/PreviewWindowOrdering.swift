import CoreGraphics
import Foundation

/// 预览窗口的手动排序逻辑。
///
/// 排序键用 `CGWindowID`（窗口号），按应用 bundle id 保存。刷新时新出现的窗口
/// 排在已排序窗口之后，已关闭的窗口自然从顺序里消失，不影响后续刷新。
enum PreviewWindowOrdering {
    /// 按保存的窗口号顺序排列；未在保存列表里的窗口保持原有相对顺序。
    static func ordered(_ windows: [AccessibleWindow], by saved: [CGWindowID]) -> [AccessibleWindow] {
        guard !saved.isEmpty else { return windows }
        let rank = Dictionary(saved.enumerated().map { ($0.element, $0.offset) },
                              uniquingKeysWith: { first, _ in first })
        return windows.enumerated().sorted { lhs, rhs in
            let leftRank = lhs.element.windowNumber.flatMap { rank[$0] } ?? Int.max
            let rightRank = rhs.element.windowNumber.flatMap { rank[$0] } ?? Int.max
            if leftRank != rightRank { return leftRank < rightRank }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// 把 `number` 对应的窗口移动到数组的 `toIndex` 下标（移动后的最终下标）。
    static func moving(_ windows: [AccessibleWindow], number: CGWindowID,
                       toIndex: Int) -> [AccessibleWindow] {
        guard let source = windows.firstIndex(where: { $0.windowNumber == number }),
              toIndex >= 0, toIndex < windows.count, source != toIndex else { return windows }
        var result = windows
        let moved = result.remove(at: source)
        result.insert(moved, at: toIndex)
        return result
    }

    static func key(for bundleID: String) -> String { "previewWindowOrder.\(bundleID)" }

    static func decode(_ raw: Any?) -> [CGWindowID] {
        guard let numbers = raw as? [NSNumber] else { return [] }
        return numbers.map(\.uint32Value)
    }

    static func encode(_ order: [CGWindowID]) -> [NSNumber] {
        order.map { NSNumber(value: $0) }
    }
}
