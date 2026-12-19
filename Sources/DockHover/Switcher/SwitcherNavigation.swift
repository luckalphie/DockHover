import Foundation

/// 方向键移动选中的步长：列表模式只上下移动，缩略图网格左右一列、上下一行。
enum SwitcherNavigation {
    static let leftKey: Int64 = 123
    static let rightKey: Int64 = 124
    static let downKey: Int64 = 125
    static let upKey: Int64 = 126

    /// 返回 nil 表示不是方向键；返回 0 表示该方向在当前布局下不移动（但仍吞掉按键）。
    static func delta(for keyCode: Int64, columns: Int, isList: Bool) -> Int? {
        let step = max(1, columns)
        switch keyCode {
        case leftKey: return isList ? 0 : -1
        case rightKey: return isList ? 0 : 1
        case upKey: return isList ? -1 : -step
        case downKey: return isList ? 1 : step
        default: return nil
        }
    }

    /// 边界处停住，不循环；Tab 循环语义仍由 cycleSelection 保留。
    static func movedIndex(from current: Int, delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(0, current + delta), count - 1)
    }
}
