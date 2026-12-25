import SwiftUI

/// 图片标签页列表：复用通用列表的滚动跟随，行内显示序号、缩略图、尺寸与来源。
struct ClipboardImageListView: View {
    @ObservedObject var controller: ClipboardController

    private var items: [ClipboardImageItem] { controller.visibleImages }

    var body: some View {
        ClipboardListView(items: items,
                          selectedIndex: controller.selectedIndex,
                          scrollResetToken: controller.scrollResetToken) { index, item in
            ClipboardImageRow(item: item,
                              index: index + 1,
                              selected: index == controller.selectedIndex,
                              thumbnail: controller.thumbnail(for: item),
                              onCopy: { controller.copyImage(item) },
                              onDelete: { controller.removeImage(item) },
                              onHoverChange: { inside in
                                  if inside {
                                      controller.scheduleImagePreview(item)
                                  } else {
                                      controller.imageRowHoverEnded(item)
                                  }
                              })
        }
    }
}
