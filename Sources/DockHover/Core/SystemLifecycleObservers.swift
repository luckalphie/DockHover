import AppKit
import Foundation

/// 集中注册预览与切换器共用的系统生命周期通知。
/// 只负责注册，具体响应由 target 的 selector 提供。
/// 锁屏通知用于及时停掉观察与浮层；不读取锁屏上的窗口内容。
enum SystemLifecycleObservers {
    @MainActor
    static func register(target: AnyObject, willSleep: Selector, didWake: Selector,
                         screenChanged: Selector? = nil, menuOpened: Selector? = nil,
                         menuClosed: Selector? = nil) {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification,
                     NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(target, selector: willSleep, name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(target, selector: didWake, name: name, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(target, selector: willSleep,
                                name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        distributed.addObserver(target, selector: didWake,
                                name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        if let screenChanged {
            NotificationCenter.default.addObserver(target, selector: screenChanged,
                                                   name: NSApplication.didChangeScreenParametersNotification, object: nil)
        }
        if let menuOpened {
            NotificationCenter.default.addObserver(target, selector: menuOpened,
                                                   name: NSMenu.didBeginTrackingNotification, object: nil)
        }
        if let menuClosed {
            NotificationCenter.default.addObserver(target, selector: menuClosed,
                                                   name: NSMenu.didEndTrackingNotification, object: nil)
        }
    }
}

struct SessionSuspension {
    private var pending = Set<Notification.Name>()
    var isSuspended: Bool { !pending.isEmpty }

    mutating func suspend(_ event: Notification.Name) {
        pending.insert(event)
    }

    mutating func resume(_ event: Notification.Name) {
        let paired: Notification.Name?
        switch event {
        case NSWorkspace.didWakeNotification: paired = NSWorkspace.willSleepNotification
        case NSWorkspace.screensDidWakeNotification: paired = NSWorkspace.screensDidSleepNotification
        case NSWorkspace.sessionDidBecomeActiveNotification: paired = NSWorkspace.sessionDidResignActiveNotification
        case Notification.Name("com.apple.screenIsUnlocked"): paired = Notification.Name("com.apple.screenIsLocked")
        default: paired = nil
        }
        if let paired, pending.remove(paired) != nil { return }
        // 睡眠/锁屏与唤醒通知并不总是一一配对（例如只发了锁屏、未发 screensDidSleep）；
        // 收到无法配对的唤醒时清空剩余挂起项，避免预览与切换器永久停用。
        pending.removeAll()
    }
}
