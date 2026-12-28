import CoreGraphics
import Foundation

/// 切换器缩略图网格的排布算法：容量计算、按屏幕比例挑行数、行内尽量等分。
/// 只做纯计算，不持有界面状态；`SwitcherModel` 用当前卡片尺寸与屏幕容量实例化它。
struct SwitcherGridLayout: Sendable {
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let spacing: CGFloat
    /// 最大列数（按屏幕可用宽度算出的容量）。
    let columns: Int
    /// 最大行数（按屏幕可用高度算出的容量）。
    let maxRows: Int
    /// 屏幕可用区域宽高比。
    let screenAspect: CGFloat

    /// 横向倾斜系数：目标比例在屏幕可用宽高比基础上略微放大，让网格偏好更少行、更宽扁的排布。
    static let horizontalBias: CGFloat = 1.35

    init(cardWidth: CGFloat = 196, cardHeight: CGFloat = 156, spacing: CGFloat = 10,
         columns: Int, maxRows: Int, screenAspect: CGFloat) {
        self.cardWidth = cardWidth
        self.cardHeight = cardHeight
        self.spacing = spacing
        self.columns = columns
        self.maxRows = maxRows
        self.screenAspect = screenAspect
    }

    /// 按屏幕可用区域与卡片尺寸计算网格容量；高度不足一行时退化为单行。
    init(visibleFrame: CGRect, cardWidth: CGFloat = 196, cardHeight: CGFloat = 156, spacing: CGFloat = 10) {
        let columns = max(1, Int((visibleFrame.width - 80 + spacing) / (cardWidth + spacing)))
        let rows = max(1, Int((visibleFrame.height - 80 + spacing) / (cardHeight + spacing)))
        let aspect = visibleFrame.width > 0 && visibleFrame.height > 0 ? visibleFrame.width / visibleFrame.height : 1.6
        self.init(cardWidth: cardWidth, cardHeight: cardHeight, spacing: spacing,
                  columns: columns, maxRows: rows, screenAspect: aspect)
    }

    /// 保留当前卡片尺寸，按新的屏幕可用区域重新计算容量与比例。
    func fitting(visibleFrame: CGRect) -> SwitcherGridLayout {
        SwitcherGridLayout(visibleFrame: visibleFrame, cardWidth: cardWidth, cardHeight: cardHeight, spacing: spacing)
    }

    /// 每页容量：最大列数 × 最大行数。
    var pageSize: Int { max(1, columns) * max(1, maxRows) }

    /// 每页的均衡分行：在不超过最大列数/行数的候选里，取网格内容宽高比最接近目标比例的行数
    /// （目标比例 = 屏幕可用区域宽高比 × 横向倾斜系数；误差相同取行数更少）；行内再尽量等分。
    func rows(count: Int) -> [Range<Int>] {
        guard count > 0 else { return [] }
        let limit = max(1, columns)
        let rowLimit = max(1, min(maxRows, count))
        let aspect = max(0.1, screenAspect) * Self.horizontalBias
        var chosenRows = 1
        var bestError = CGFloat.infinity
        for rows in 1...rowLimit {
            let columnsNeeded = Int((Double(count) / Double(rows)).rounded(.up))
            guard columnsNeeded <= limit else { continue }
            // 前 rows-1 行各取满后要剩下非空末行，避免选出实际会缩水的行数。
            guard columnsNeeded * (rows - 1) < count else { continue }
            let width = CGFloat(columnsNeeded) * cardWidth + CGFloat(columnsNeeded - 1) * spacing
            let height = CGFloat(rows) * cardHeight + CGFloat(rows - 1) * spacing
            let error = abs(log(Double(width / height) / Double(aspect)))
            if error < bestError - 0.0001 {
                bestError = error
                chosenRows = rows
            }
        }
        return Self.split(count: count, rows: chosenRows)
    }

    /// 最长行长度，面板宽度按它计算。
    func columnCount(count: Int) -> Int {
        rows(count: count).map(\.count).max() ?? 1
    }

    /// 全部候选按页切分后的全局行序号，供方向键上下按真实行结构移动。
    func allRows(count: Int, pageSize: Int) -> [[Int]] {
        let pageSize = max(1, pageSize)
        var result: [[Int]] = []
        var start = 0
        while start < count {
            let end = min(start + pageSize, count)
            for range in rows(count: end - start) {
                result.append(Array((start + range.lowerBound)..<(start + range.upperBound)))
            }
            start = end
        }
        return result
    }

    /// 把数量切成指定行数：前面的行按最长行取满，余数留给最后一行（如 13 → 5/5/3），
    /// 让前面的行长度一致、与首行左对齐，视觉上更整齐。
    static func split(count: Int, rows: Int) -> [Range<Int>] {
        guard count > 0 else { return [] }
        let rowCount = max(1, min(rows, count))
        let maxLength = max(1, Int((Double(count) / Double(rowCount)).rounded(.up)))
        var ranges: [Range<Int>] = []
        var start = 0
        for row in 0..<rowCount {
            let remaining = count - start
            let length = row == rowCount - 1 ? remaining : min(maxLength, remaining)
            guard length > 0 else { break }
            ranges.append(start..<(start + length))
            start += length
        }
        return ranges
    }
}
