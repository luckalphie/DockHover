import AppKit
import Combine

/// 菜单项携带的桌面目标信息，供点击时调用 SkyLight 切换。
private final class DesktopSpaceTarget: NSObject {
    let displayID: String
    let spaceID: UInt64
    init(displayID: String, spaceID: UInt64) {
        self.displayID = displayID
        self.spaceID = spaceID
    }
}

/// 菜单栏桌面指示器：一个状态栏项显示当前显示器桌面编号，点击后列出各桌面及运行应用图标。
/// macOS 只允许一个状态栏项在各显示器菜单栏镜像/跟随显示，因此每个显示器独立计算编号，
/// 图标显示鼠标所在显示器的桌面编号。
@MainActor
final class DesktopIndicatorController: NSObject, NSMenuDelegate {
    private let preferences: AppPreferences
    private let catalog: WindowCatalog
    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private var preferenceSink: AnyCancellable?
    private var notificationTokens: [NSObjectProtocol] = []
    private var timer: Timer?
    private var isEnabled = false
    /// 每个显示器最近一次普通桌面编号，用于全屏 App 激活时保持不变。
    private var lastNumbers: [String: Int] = [:]
    private var snapshots: [DisplaySpaceSnapshot] = []
    private var displayedDisplayID: String?
    private var displayedNumber: Int?
    private var appearanceObservation: NSKeyValueObservation?

    init(preferences: AppPreferences, catalog: WindowCatalog) {
        self.preferences = preferences
        self.catalog = catalog
    }

    func start() {
        preferenceSink = preferences.$desktopIndicatorEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                Task { @MainActor in self?.setEnabled(enabled) }
            }
    }

    func stop() {
        setEnabled(false)
        preferenceSink?.cancel()
        preferenceSink = nil
    }

    func refreshLocalization() {
        guard isEnabled, let number = displayedNumber else { return }
        updateStatusItem(number: number)
    }

    private func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            installStatusItem()
            installObservers()
            installAppearanceObserver()
            startTimer()
            refresh()
        } else {
            stopTimer()
            removeObservers()
            removeStatusItem()
            snapshots = []
            lastNumbers = [:]
            displayedDisplayID = nil
            displayedNumber = nil
        }
    }

    // MARK: - Status item

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        statusItem = item
        self.menu = menu
    }

    private func removeStatusItem() {
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        if let statusItem {
            statusItem.menu = nil
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
        menu = nil
    }

    private func updateStatusItem(number: Int?) {
        guard let statusItem, let button = statusItem.button else { return }
        guard let number else {
            statusItem.isVisible = false
            return
        }
        statusItem.isVisible = true
        let image = badgeImage(for: number)
        if button.image !== image { button.image = image }
        if !button.title.isEmpty { button.title = "" }
        let description = DockHoverLanguage.format("Desktop %d", Int32(number))
        if button.toolTip != description { button.toolTip = description }
        button.setAccessibilityLabel(description)
    }

    /// 带圆角矩形边框的桌面编号徽章。暗色主题白底黑字，浅色主题黑底白字，保证高对比。
    private func badgeImage(for number: Int) -> NSImage {
        let text = "\(number)" as NSString
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let textSize = text.size(withAttributes: attributes)
        let insetX: CGFloat = 5
        let minHeight: CGFloat = 17
        let width = ceil(textSize.width) + insetX * 2
        let height = max(ceil(textSize.height) + 4, minHeight)
        let size = NSSize(width: width, height: height)

        let dark = isDarkAppearance
        let background: NSColor = dark ? .white : .black
        let foreground: NSColor = dark ? .black : .white
        let border: NSColor = dark
            ? NSColor.black.withAlphaComponent(0.35)
            : NSColor.white.withAlphaComponent(0.45)

        let image = NSImage(size: size, flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 1.5),
                                    xRadius: 4, yRadius: 4)
            background.setFill()
            path.fill()
            border.setStroke()
            path.lineWidth = 1.5
            path.stroke()

            let textRect = NSRect(x: insetX,
                                  y: (rect.height - textSize.height) / 2 - 0.5,
                                  width: textSize.width,
                                  height: textSize.height)
            let drawAttributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: foreground,
            ]
            text.draw(in: textRect, withAttributes: drawAttributes)
            return true
        }
        image.isTemplate = false
        return image
    }

    private var isDarkAppearance: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    // MARK: - Observation

    private func installObservers() {
        guard notificationTokens.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let workspaceNames: [Notification.Name] = [
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ]
        for name in workspaceNames {
            notificationTokens.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        let defaultNames: [Notification.Name] = [
            NSApplication.didChangeScreenParametersNotification,
            .dockHoverLanguageChanged,
        ]
        for name in defaultNames {
            notificationTokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
    }

    private func removeObservers() {
        for token in notificationTokens {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
            NotificationCenter.default.removeObserver(token)
        }
        notificationTokens.removeAll()
    }

    private func installAppearanceObserver() {
        guard appearanceObservation == nil else { return }
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, let number = self.displayedNumber else { return }
                self.updateStatusItem(number: number)
            }
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        // 兜底：Mission Control 中重排/增删桌面、鼠标跨显示器时未必触发通知，低频刷新。
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Refresh

    private func refresh() {
        guard isEnabled else { return }
        let latest = DisplaySpaces.snapshots()
        snapshots = latest
        let liveIDs = Set(latest.map(\.displayID))
        lastNumbers = lastNumbers.filter { liveIDs.contains($0.key) }
        for snapshot in latest {
            if let number = DesktopNumbering.desktopNumber(spaces: snapshot.spaces, currentSpaceID: snapshot.currentSpaceID) {
                lastNumbers[snapshot.displayID] = number
            }
        }
        let displayID = activeDisplayID(in: latest)
        displayedDisplayID = displayID
        if let snapshot = latest.first(where: { $0.displayID == displayID }),
           let number = DesktopNumbering.resolvedNumber(spaces: snapshot.spaces,
                                                         currentSpaceID: snapshot.currentSpaceID,
                                                         lastKnown: lastNumbers[snapshot.displayID]) {
            displayedNumber = number
            updateStatusItem(number: number)
        } else {
            displayedNumber = nil
            updateStatusItem(number: nil)
        }
    }

    private func activeDisplayID(in snapshots: [DisplaySpaceSnapshot]) -> String? {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.main ?? NSScreen.screens.first
        if let id = screen.flatMap(DisplaySpaces.displayID(for:)),
           snapshots.contains(where: { $0.displayID == id }) {
            return id
        }
        if let ordered = DisplaySpaces.orderedDisplayIDs().first(where: { id in
            snapshots.contains(where: { $0.displayID == id })
        }) {
            return ordered
        }
        return snapshots.first?.displayID
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        menu.removeAllItems()
        guard let displayID = displayedDisplayID,
              let snapshot = snapshots.first(where: { $0.displayID == displayID }) else {
            addPlaceholder(to: menu, text: DockHoverLanguage.text("No desktops available"))
            return
        }
        var desktopNumber = 0
        for space in snapshot.spaces where space.isDesktop {
            desktopNumber += 1
            let item = NSMenuItem(title: "", action: #selector(selectDesktop(_:)), keyEquivalent: "")
            item.target = self
            item.isEnabled = true
            item.state = desktopNumber == displayedNumber ? .on : .off
            item.attributedTitle = menuTitle(number: desktopNumber,
                                             icon: compositeIcon(for: DisplaySpaces.appPIDs(onSpace: space.id)))
            item.representedObject = DesktopSpaceTarget(displayID: displayID, spaceID: space.id)
            item.toolTip = DockHoverLanguage.format("Desktop %d", Int32(desktopNumber))
            menu.addItem(item)
        }
        if desktopNumber == 0 {
            addPlaceholder(to: menu, text: DockHoverLanguage.text("No desktops available"))
        }
    }

    /// 菜单标题：左侧桌面编号，右侧该桌面的运行 app 图标（文本附件保证图标跟在文字后）。
    private func menuTitle(number: Int, icon: NSImage?) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
        ]
        result.append(NSAttributedString(string: "\(number)", attributes: textAttributes))
        if let icon {
            result.append(NSAttributedString(string: "  ", attributes: textAttributes))
            let attachment = NSTextAttachment()
            attachment.image = icon
            attachment.bounds = NSRect(x: 0, y: -2, width: icon.size.width, height: icon.size.height)
            result.append(NSAttributedString(attachment: attachment))
        }
        return result
    }

    @objc private func selectDesktop(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? DesktopSpaceTarget else { return }
        // 优先复用切换器跨桌面激活窗口的路径，让系统带原生滑动动画切到目标桌面。
        // 这条路径是间歇性的：激活应用有时只把它设为前台而不改变当前桌面，所以等待菜单收起后
        // 触发、激活后校验当前桌面，未切到目标就瞬时兜底，保证「点哪切哪」始终可靠。
        Task { @MainActor [weak self] in
            guard let self else { return }
            // NSMenu 跟踪期间系统可能忽略激活请求，稍等菜单完全收起。
            try? await Task.sleep(nanoseconds: 100_000_000)
            let windows = self.preferredWindows(forSpace: target.spaceID, onDisplay: target.displayID)
            var activated = false
            for window in windows {
                if await self.catalog.revealSpace(spaceID: target.spaceID, window: window) {
                    activated = true
                    break
                }
            }
            if activated {
                for _ in 0..<10 {
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    if self.currentSpaceID(forDisplay: target.displayID) == target.spaceID { return }
                    if self.currentSpaceID(forDisplay: target.displayID) == nil { break }
                }
            }
            DisplaySpaces.activateSpace(target.spaceID, onDisplay: target.displayID)
        }
    }

    /// 优先选择「只在目标桌面存在」的应用窗口：这类激活才会把当前桌面切过去；
    /// 同时在当前桌面和目标桌面都有窗口的应用放在后面。
    private func preferredWindows(forSpace spaceID: UInt64, onDisplay displayID: String) -> [DisplaySpaces.SpaceWindow] {
        let windows = DisplaySpaces.spaceWindows(onSpace: spaceID)
        guard let snapshot = DisplaySpaces.snapshots().first(where: { $0.displayID == displayID }),
              let current = snapshot.currentSpaceID, current != spaceID else { return windows }
        let activePIDs = Set(DisplaySpaces.appPIDs(onSpace: current))
        let exclusive = windows.filter { !activePIDs.contains($0.pid) }
        let shared = windows.filter { activePIDs.contains($0.pid) }
        return exclusive + shared
    }

    private func currentSpaceID(forDisplay displayID: String) -> UInt64? {
        DisplaySpaces.snapshots().first(where: { $0.displayID == displayID })?.currentSpaceID
    }

    private func addPlaceholder(to menu: NSMenu, text: String) {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    /// 把一个桌面上的运行应用图标合成到菜单项图片中，超过 6 个显示 "+N"。
    private func compositeIcon(for pids: [pid_t]) -> NSImage? {
        let apps = pids.compactMap { NSRunningApplication(processIdentifier: $0) }
            .filter { !$0.isTerminated && $0.activationPolicy != .prohibited && $0.icon != nil }
        guard !apps.isEmpty else { return nil }
        let shown = Array(apps.prefix(6))
        let overflow = apps.count - shown.count
        let iconSize: CGFloat = 16
        let gap: CGFloat = 2
        let fontSize: CGFloat = 10
        let overflowText = overflow > 0 ? "+\(overflow)" as NSString : nil
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let overflowWidth = overflowText.map { ceil($0.size(withAttributes: textAttributes).width) } ?? 0
        let width = CGFloat(shown.count) * iconSize + CGFloat(max(0, shown.count - 1)) * gap
            + (overflowText != nil ? gap + overflowWidth : 0)
        let image = NSImage(size: NSSize(width: ceil(width), height: iconSize), flipped: false) { _ in
            var x: CGFloat = 0
            for app in shown {
                app.icon?.draw(in: NSRect(x: x, y: 0, width: iconSize, height: iconSize))
                x += iconSize + gap
            }
            if let overflowText {
                overflowText.draw(at: NSPoint(x: x, y: (iconSize - fontSize) / 2 - 0.5), withAttributes: textAttributes)
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
