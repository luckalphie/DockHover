import CoreGraphics

/// 剪贴板面板与浮层的布局常量。
enum ClipboardLayout {
    static let panelWidth: CGFloat = 320
    /// 取不到屏幕信息时的兜底上限；正常显示时按当前屏幕高度计算。
    static let fallbackMaxPanelHeight: CGFloat = 440
    static let minPanelHeight: CGFloat = 150
    /// 面板与屏幕可见区域边缘保留的间距。
    static let screenMargin: CGFloat = 8
    /// 文本卡片行高度（行高 26、行间距 0，与快速粘贴面板一致），供面板高度自适应计算。
    static let panelRowHeight: CGFloat = 26
    /// 收藏里带备注的条目行：备注 + 原文预览两行。
    static let panelNotedRowHeight: CGFloat = 41
    /// 图片卡片行高度（48pt 缩略图 + 上下留白，与文本行间距一致）。
    static let imageRowHeight: CGFloat = 58
    /// 搜索框 + 标签栏 + 两条分割线 + 底栏的实际高度（实测约 93~94），
    /// 另留余量：预算略大时多余空间全部给列表，避免行数刚好放下却差 1~2pt 而出现滚动条。
    static let panelChromeHeight: CGFloat = 96

    static func rowHeight(hasNote: Bool) -> CGFloat {
        hasNote ? panelNotedRowHeight : panelRowHeight
    }

    /// 面板最大高度为屏幕高度的一半，同时保证不超出屏幕可见区域（上下各留 screenMargin）。
    static func maximumPanelHeight(screenHeight: CGFloat, visibleHeight: CGFloat) -> CGFloat {
        guard screenHeight > 0, visibleHeight > 0 else { return fallbackMaxPanelHeight }
        let halfScreen = screenHeight / 2
        let usableHeight = max(minPanelHeight, visibleHeight - screenMargin * 2)
        return max(minPanelHeight, min(halfScreen, usableHeight))
    }

    /// 列表行内可用于显示文本的宽度（扣除序号、收藏按钮、间距与内边距）。
    static func rowTextAvailableWidth(listWidth: CGFloat) -> CGFloat {
        listWidth - 80
    }
}
