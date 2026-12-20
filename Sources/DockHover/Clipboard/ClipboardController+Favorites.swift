import AppKit
import SwiftUI

/// 收藏二级列表：悬停主列表的「收藏」入口时显示在主面板右侧（无空间时左侧）。
@MainActor
extension ClipboardController {
    func setPinnedTriggerHover(_ hovering: Bool) {
        pinnedTriggerHover = hovering
        if hovering {
            showPinnedFlyout()
        } else {
            schedulePinnedFlyoutHide()
        }
    }

    func setFlyoutHover(_ hovering: Bool) {
        flyoutHover = hovering
        if hovering {
            flyoutHideTask?.cancel()
            flyoutHideTask = nil
        } else {
            schedulePinnedFlyoutHide()
        }
    }

    private func schedulePinnedFlyoutHide() {
        flyoutHideTask?.cancel()
        flyoutHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            if !self.pinnedTriggerHover && !self.flyoutHover { self.hidePinnedFlyout() }
        }
    }

    private func showPinnedFlyout() {
        guard panel?.isVisible == true else { return }
        flyoutHideTask?.cancel()
        flyoutHideTask = nil
        let flyout = ensureFlyoutPanel()
        positionFlyout(flyout)
        flyoutResetToken += 1
        flyout.orderFrontRegardless()
    }

    func hidePinnedFlyout() {
        flyoutHideTask?.cancel()
        flyoutHideTask = nil
        pinnedTriggerHover = false
        flyoutHover = false
        flyoutPanel?.orderOut(nil)
    }

    private func ensureFlyoutPanel() -> NSPanel {
        if let flyoutPanel { return flyoutPanel }
        let flyout = Self.makeOverlayPanel(level: .statusBar)
        flyout.contentView = FirstMouseHostingView(rootView: FavoritesFlyoutView(controller: self))
        flyoutPanel = flyout
        return flyout
    }

    private func positionFlyout(_ flyout: NSPanel) {
        let size = NSSize(width: ClipboardLayout.flyoutWidth,
                          height: ClipboardLayout.flyoutHeight(count: pinnedItems.count))
        let main = panel?.frame ?? .zero
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(main) }) ?? NSScreen.main ?? NSScreen.screens.first
        var x = main.maxX + 6
        if let screen, x + size.width > screen.visibleFrame.maxX - 8 {
            x = main.minX - size.width - 6
        }
        if let screen {
            x = max(screen.visibleFrame.minX + 8, min(x, screen.visibleFrame.maxX - size.width - 8))
        }
        var y = main.maxY - size.height
        if let screen {
            y = max(screen.visibleFrame.minY + 8, min(y, screen.visibleFrame.maxY - size.height - 8))
        }
        flyout.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), display: true)
    }
}
