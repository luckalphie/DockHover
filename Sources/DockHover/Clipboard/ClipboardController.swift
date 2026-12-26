import AppKit
import Combine

/// 剪贴板历史浮层：可成为 key window 以接收搜索输入。
final class ClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 面板标签页：最近复制的文本 / 收藏的文本 / 剪贴板图片。文本两页共用一个列表视图，图片页独立渲染。
enum ClipboardTab: Int, Sendable {
    case recent
    case favorites
    case images
}

/// 剪贴板历史控制器：监听系统剪贴板、维护本地历史、提供状态栏图标。
/// 面板、收藏浮层、提示窗、条目操作与持久化分别见对应的扩展文件。
@MainActor
final class ClipboardController: NSObject, ObservableObject, NSWindowDelegate {
    let preferences: AppPreferences
    let options: ClipboardOptions

    @Published var items: [ClipboardItem] = []
    @Published var pinned: [ClipboardItem] = []
    /// 剪贴板图片列表（最新在前），不支持收藏。
    @Published var images: [ClipboardImageItem] = []
    @Published var query: String = "" {
        didSet {
            if oldValue != query {
                selectedIndex = 0
                cancelImagePreview()
                resizePanelIfNeeded()
            }
        }
    }
    @Published var selectedIndex: Int = 0
    /// 当前标签页；切换时重置选中、滚动位置与备注编辑状态。
    @Published var selectedTab: ClipboardTab = .recent {
        didSet {
            guard oldValue != selectedTab else { return }
            selectedIndex = 0
            scrollResetToken += 1
            cancelEditingNote()
            cancelImagePreview()
            resizePanelIfNeeded()
        }
    }
    /// 正在行内编辑备注的收藏条目 ID；nil 表示未在编辑。
    @Published var editingNoteID: UUID?
    @Published var noteDraft: String = ""
    /// 当前屏幕允许的最大面板高度；每次打开时按所在屏幕重新计算。
    @Published private(set) var maximumPanelHeight: CGFloat = ClipboardLayout.fallbackMaxPanelHeight
    /// 每次打开面板时自增，用于把列表滚动条重置到最顶部。
    @Published var scrollResetToken: Int = 0
    /// 删除条目后短时间内可撤销。
    @Published var undoAvailable = false

    var statusItem: NSStatusItem?
    var panel: ClipboardPanel?
    var preferenceSink: AnyCancellable?
    var optionSinks = Set<AnyCancellable>()
    var timer: Timer?
    let storageQueue = DispatchQueue(label: "DockHover.clipboard.storage", qos: .utility)
    var storageWritable = true
    var pendingDeletion: [URL] = []
    var imageGeneration = UUID()
    var imageTask: Task<Void, Never>?
    private var sourceTracker = ClipboardSourceTracker()
    var lastChangeCount = NSPasteboard.general.changeCount
    var isEnabled = false
    var lastHiddenAt = Date.distantPast
    var keyMonitor: Any?
    var tooltipPanel: NSPanel?
    var tooltipTask: Task<Void, Never>?
    /// 悬停预览模块状态：预览窗、待显示/待收起任务、当前预览的条目 ID（见 `ImagePreview/`）。
    var previewPanel: NSPanel?
    var previewTask: Task<Void, Never>?
    /// 当前正在预览的图片条目 ID；nil 表示未显示预览。
    var previewedImageID: UUID?
    /// 预览窗图钉按钮的回调，由固定图片模块（`PinnedImage/`）注入，两个模块互不直接依赖。
    var onPinImage: ((ClipboardImageItem) -> Void)?
    /// 预览窗 / 固定窗口「更多」菜单的弹出协调器（菜单打开期间保持同一实例）。
    let imageMenuPresenter = ClipboardImageMenuPresenter()
    /// 固定图片模块状态：已固定到桌面的图片窗口，按窗口 ID 索引（见 `PinnedImage/`）。
    /// 同一张图片可从预览窗多次创建多个独立窗口。
    var pinnedImageWindows: [UUID: PinnedImageWindow] = [:]
    /// 固定窗从前到后/创建先后的顺序记录（末尾为最新置顶的窗口），重叠时决定悬停 ⌘W 关闭哪一扇。
    var pinnedImageOrder: [UUID] = []
    var pinnedCloseKeyMonitor: PinnedImageCloseKeyMonitor?
    /// 图片文件与缩略图存储（目录可注入，便于测试）。
    let imageStore: ClipboardImageStore
    /// 剪贴板持久化目录（默认 Application Support/DockHover，测试可注入临时目录）。
    let supportDirectory: URL?
    /// 写回剪贴板的图片条目（持有其 TIFF 数据提供方，直到下一次复制）。
    var imagePasteboardProvider: AnyObject?

    /// 最近一次删除的条目（文本或图片），用于撤销。
    enum DeletedEntry {
        case text(ClipboardItem, index: Int, isFavorite: Bool)
        case image(ClipboardImageItem, index: Int)
    }
    var lastDeleted: DeletedEntry?
    var undoTask: Task<Void, Never>?

    var pinnedItems: [ClipboardItem] {
        ClipboardHistoryLogic.filtered(pinned, query: query)
    }

    var recentItems: [ClipboardItem] {
        ClipboardHistoryLogic.filtered(items, query: query)
    }

    /// 文本标签页（最近 / 收藏）共用的可见列表。
    var visibleItems: [ClipboardItem] {
        selectedTab == .favorites ? pinnedItems : recentItems
    }

    /// 图片标签页的可见列表（按来源应用或尺寸过滤）。
    var visibleImages: [ClipboardImageItem] {
        ClipboardImageHistoryLogic.filtered(images, query: query)
    }

    /// 当前标签页的可见条目数，供方向键与删除键使用。
    var visibleCount: Int {
        selectedTab == .images ? visibleImages.count : visibleItems.count
    }

    /// 面板高度随当前标签页可见条目数自适应；收藏列表里带备注的条目行更高；上限由当前屏幕高度决定。
    var currentPanelHeight: CGFloat {
        let height: CGFloat
        switch selectedTab {
        case .images:
            height = ClipboardLayout.panelChromeHeight + CGFloat(visibleImages.count) * ClipboardLayout.imageRowHeight
        case .recent, .favorites:
            let rows = visibleItems
            let hasNotes = selectedTab == .favorites
            height = ClipboardLayout.panelChromeHeight + rows.reduce(CGFloat.zero) { total, item in
                total + ClipboardLayout.rowHeight(hasNote: hasNotes && item.note?.isEmpty == false)
            }
        }
        return min(max(height, ClipboardLayout.minPanelHeight), maximumPanelHeight)
    }

    /// 每次打开剪贴板面板都回到最近（历史）标签，并清空搜索与选中位置。
    func prepareForPresentation() {
        cancelEditingNote()
        selectedTab = .recent
        query = ""
        selectedIndex = 0
        scrollResetToken += 1
    }

    func updateMaximumPanelHeight(for screen: NSScreen?) {
        maximumPanelHeight = ClipboardLayout.maximumPanelHeight(screenHeight: screen?.frame.height ?? 0,
                                                                 visibleHeight: screen?.visibleFrame.height ?? 0)
    }

    func isPinned(_ item: ClipboardItem) -> Bool {
        ClipboardHistoryLogic.isPinned(pinned, text: item.text)
    }

    init(preferences: AppPreferences, options: ClipboardOptions? = nil, imageStore: ClipboardImageStore? = nil,
         supportDirectory: URL? = nil) {
        self.preferences = preferences
        let resolvedOptions = options ?? ClipboardOptions()
        self.options = resolvedOptions
        let resolvedDirectory = supportDirectory ?? Self.defaultSupportDirectoryForCurrentProcess()
        let resolvedStore = imageStore ?? ClipboardImageStore(directory: resolvedDirectory?.appendingPathComponent("ClipboardImages"))
        self.imageStore = resolvedStore
        self.supportDirectory = resolvedDirectory
        super.init()
        let stored = Self.loadPersisted(from: resolvedDirectory)
        items = ClipboardHistoryLogic.trimmed(stored.items, limit: resolvedOptions.maxHistoryItems)
        pinned = Array(stored.pinned.prefix(resolvedOptions.maxFavoriteItems))
        // 图片列表按持久化的元数据原样恢复（按上限截断），不因 PNG 文件暂时缺失而丢弃条目：
        // 文件缺失时条目仍保留（行内显示占位图），避免重启时被静默清空且随后被 persist 覆盖写回。
        images = ClipboardImageHistoryLogic.trimmed(stored.images, limit: resolvedOptions.maxImageItems)
        storageWritable = stored.writable
        // 明确写入的空数组代表用户已经删除全部图片。只有缺失记录或损坏时才重建。
        if stored.recoverImages {
            images = ClipboardImageHistoryLogic.trimmed(resolvedStore.recoverOrphanItems(), limit: resolvedOptions.maxImageItems)
        }
        if stored.writable {
            resolvedStore.removeExpiredUndoFiles()
            if images == stored.images || saveInitialHistory() {
                if !stored.recoverImages || !images.isEmpty {
                    resolvedStore.removeOrphans(keeping: images)
                }
            }
        }
        observeOptions()
        // 模块装配：悬停预览模块的图钉按钮回调到固定图片模块，两个模块互不直接依赖。
        onPinImage = { [weak self] item in self?.pinImage(item) }
        // 固定窗口不跨会话恢复：启动时清理上次崩溃/被强杀留下的窗口副本。
        PinnedImageSnapshot.removeStaleCopies(for: resolvedStore)
    }

    func start() {
        preferenceSink = preferences.$clipboardHistoryEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                Task { @MainActor in self?.setEnabled(enabled) }
            }
    }

    func stop() {
        closeAllPinnedImages()
        setEnabled(false)
        clearUndo()
        flushPersistence()
        preferenceSink?.cancel()
        preferenceSink = nil
    }

    func refreshLocalization() {
        guard isEnabled else { return }
        refreshStatusItem()
        panel?.title = DockHoverLanguage.text("Clipboard History")
    }

    // MARK: - Options

    private func observeOptions() {
        options.$maxHistoryItems
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] limit in
                Task { @MainActor in self?.applyHistoryLimit(limit) }
            }
            .store(in: &optionSinks)
        options.$maxFavoriteItems
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] limit in
                Task { @MainActor in self?.applyFavoriteLimit(limit) }
            }
            .store(in: &optionSinks)
        options.$maxImageItems
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] limit in
                Task { @MainActor in self?.applyImageLimit(limit) }
            }
            .store(in: &optionSinks)
    }

    private func applyHistoryLimit(_ limit: Int) {
        guard items.count > limit else { return }
        items = ClipboardHistoryLogic.trimmed(items, limit: limit)
        persist()
        resizePanelIfNeeded()
    }

    private func applyFavoriteLimit(_ limit: Int) {
        guard pinned.count > limit else { return }
        pinned = Array(pinned.prefix(limit))
        persist()
        resizePanelIfNeeded()
    }

    // MARK: - Enable / disable

    private func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            installStatusItem()
            startMonitoring()
            lastChangeCount = NSPasteboard.general.changeCount
            refreshStatusItem()
        } else {
            hidePanel()
            closeAllPinnedImages()
            stopMonitoring()
            removeStatusItem()
        }
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePanel)
        }
        statusItem = item
        refreshStatusItem()
    }

    private func removeStatusItem() {
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
    }

    private func refreshStatusItem() {
        guard let button = statusItem?.button else { return }
        let description = DockHoverLanguage.text("Clipboard History")
        button.image = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: description)
        button.image?.isTemplate = true
        if button.toolTip != description { button.toolTip = description }
        button.setAccessibilityLabel(description)
    }

    // MARK: - Monitoring

    private func startMonitoring() {
        guard timer == nil else { return }
        sourceTracker = ClipboardSourceTracker()
        sourceTracker.activated(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sourceActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollPasteboard() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func sourceActivated(_ event: Notification) {
        let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        sourceTracker.activated(app?.bundleIdentifier)
    }

    private func stopMonitoring() {
        NSWorkspace.shared.notificationCenter.removeObserver(self, name: NSWorkspace.didActivateApplicationNotification, object: nil)
        invalidatePendingImages()
        timer?.invalidate()
        timer = nil
    }

    private func pollPasteboard() {
        guard isEnabled else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let ignored = sourceTracker.finishInterval(current: front?.bundleIdentifier, ignored: options.ignoredBundleIDs)
        let pasteboard = NSPasteboard.general
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount
        let types = (pasteboard.types ?? []).map(\.rawValue)
        guard !ClipboardPrivacy.shouldIgnore(types: types) else { return }
        guard !ignored, front?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        // 文本优先：带文本的内容（例如表格单元格）仍按文本记录；纯图片（截图、网页图片）记录到图片列表。
        if let text = pasteboard.string(forType: .string) {
            // 记录时清除两端的空白字符（含换行）；超过单条最大长度的文本不记录。
            guard pasteboard.changeCount == changeCount, let trimmed = ClipboardHistoryLogic.normalized(text, maxLength: options.maxItemLength) else { return }
            items = ClipboardHistoryLogic.inserting(items, text: trimmed, sourceApp: front?.localizedName,
                                                    sourceBundleID: front?.bundleIdentifier,
                                                    limit: options.maxHistoryItems,
                                                    maxTextLength: options.maxItemLength)
            persist()
            resizePanelIfNeeded()
            return
        }
        let png = pasteboard.data(forType: .png).flatMap { ClipboardImagePasteboard.pixelSize(of: $0) == nil ? nil : $0 }
        let tiff = png == nil ? pasteboard.data(forType: .tiff) : nil
        guard pasteboard.changeCount == changeCount, png != nil || tiff != nil else { return }
        enqueueImage(png: png, tiff: tiff, sourceApp: front?.localizedName, sourceBundleID: front?.bundleIdentifier)
    }
}
