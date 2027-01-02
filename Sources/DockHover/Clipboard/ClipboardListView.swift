import SwiftUI

/// 列表顶部锚点：打开面板或选中第一项时滚动到这里。
private let clipboardListTopAnchorID = "clipboard-list-top"

/// 通用的剪贴板垂直列表：顶部锚点、面板打开回到顶部、方向键选中项滚动跟随。
/// 文本列表（最近 / 收藏）与图片列表共用，避免两处重复维护滚动逻辑。
struct ClipboardListView<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let selectedIndex: Int
    let scrollResetToken: Int
    @ViewBuilder let row: (_ index: Int, _ item: Item) -> Row

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear
                        .frame(height: 0)
                        .id(clipboardListTopAnchorID)
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        row(index, item)
                            .id(item.id)
                    }
                }
                // 与快速粘贴面板一致：行与行紧贴（spacing 0），上下留白 2，水平留白交给行内边距。
                .padding(.vertical, 2)
            }
            .onChange(of: scrollResetToken) { _, _ in
                // 每次打开面板都把滚动条回到最顶部。
                proxy.scrollTo(clipboardListTopAnchorID, anchor: .top)
            }
            .onChange(of: selectedIndex) { _, newValue in
                guard items.indices.contains(newValue) else { return }
                if newValue == 0 {
                    proxy.scrollTo(clipboardListTopAnchorID, anchor: .top)
                } else {
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(items[newValue].id, anchor: .center)
                    }
                }
            }
        }
    }
}
