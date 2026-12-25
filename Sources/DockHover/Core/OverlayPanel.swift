import AppKit
import SwiftUI

/// 预览与切换器共用的浮层面板：不抢焦点、不成为主窗口，可跟随所有桌面显示。
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 不激活 DockHover 也能接收首次点击的宿主视图。
/// 同时记录最近一次被鼠标按下的宿主视图：非激活面板上的 SwiftUI 按钮触发 action 时，
/// `NSApp.keyWindow` 往往是别的窗口，而原生菜单必须相对按钮所在窗口的视图弹出，
/// 因此通过 `FirstMouseHit.last` 找回按钮所在的宿主视图（`hitTest` 的坐标系即窗口内容坐标）。
class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit != nil { FirstMouseHit.last = self }
        return hit
    }

    /// 把窗口内容坐标（原点在左下角）中的点转换为宿主视图坐标（SwiftUI 按钮布局使用该坐标系）。
    /// `NSHostingView` 默认是 flipped（原点在左上），`convert(_:from:)` 已经处理了翻转，
    /// 这里只做兜底：视图非 flipped 时手动翻转 Y 轴。
    static func hostingPoint(fromContentPoint point: NSPoint, in view: NSView) -> NSPoint {
        let converted = view.convert(point, from: nil)
        guard !view.isFlipped else { return converted }
        return NSPoint(x: converted.x, y: view.bounds.height - converted.y)
    }

    /// 计算原生菜单的弹出锚点：菜单顶边贴住按钮下边缘、左侧与按钮左边缘对齐。
    ///
    /// `NSMenu.popUp(positioning:at:in:)` 的定位点是「视图坐标」，视图翻转时语义会反过来：
    /// 实测 flipped 视图里 `menuTop(内容坐标) = 视图高 - 点.y + 5`（与菜单高度无关的固定偏移），
    /// 即点越靠近视图底部（y 越大），菜单在屏幕上越靠上。因此要菜单落在按钮下方，
    /// 必须传 flipped 坐标并把 y 往下推一个按钮高度，让菜单顶边正好落到按钮下边缘。
    /// 返回的坐标就是可以直接传给 `popUp` 的视图坐标。
    static func menuAnchorPoint(flippedPoint point: NSPoint, in view: NSView) -> NSPoint {
        guard view.isFlipped else { return point }
        return NSPoint(x: point.x, y: point.y + 5)
    }
}

/// 记录最近一次被鼠标按下的首次点击宿主视图（泛型类型不能有静态存储属性，故放在独立枚举里）。
@MainActor
enum FirstMouseHit {
    static weak var last: NSView?
}
