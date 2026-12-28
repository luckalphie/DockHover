import SwiftUI

/// 切换器没有可切换窗口时的默认空卡片：与窗口卡片同尺寸的占位。
struct SwitcherEmptyCard: View {
    let inset: CGFloat

    /// 空态面板尺寸：单张窗口卡片加内边距。
    static func panelSize(cardWidth: CGFloat, cardHeight: CGFloat, inset: CGFloat) -> CGSize {
        CGSize(width: cardWidth + inset * 2, height: cardHeight + inset * 2)
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "macwindow")
                .font(.system(size: 32, weight: .regular))
                .foregroundStyle(.tertiary)
            Text(DockHoverLanguage.text("No windows to switch to"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.12)))
        .padding(inset)
    }
}
