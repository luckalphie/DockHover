import CoreGraphics

/// 剪贴板面板与浮层的布局常量。
enum ClipboardLayout {
    static let panelWidth: CGFloat = 320
    static let maxPanelHeight: CGFloat = 440
    static let minPanelHeight: CGFloat = 150
    static let panelRowHeight: CGFloat = 22
    static let panelChromeHeight: CGFloat = 76

    static let flyoutWidth: CGFloat = 280
    static let flyoutRowHeight: CGFloat = 24
    static let flyoutChromeHeight: CGFloat = 86
    static let maxFlyoutHeight: CGFloat = 380

    /// 收藏二级列表高度：标题区 + 底部提示 + 行列表。
    static func flyoutHeight(count: Int) -> CGFloat {
        min(max(CGFloat(count), 1) * flyoutRowHeight + flyoutChromeHeight, maxFlyoutHeight)
    }

    /// 列表行内可用于显示文本的宽度（扣除序号、收藏按钮、间距与内边距）。
    static func rowTextAvailableWidth(listWidth: CGFloat) -> CGFloat {
        listWidth - 74
    }
}
