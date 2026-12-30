import AppKit
import UniformTypeIdentifiers

/// 图片预览窗与固定窗口共用的「更多操作」：用「预览」打开、保存到下载、另存为。
/// 只依赖图片条目本身（通过 `ClipboardImageStore` 读取原始 PNG），因此悬停预览与固定窗口
/// 两个模块都可以直接复用，互不依赖。
@MainActor
enum ClipboardImageExport {
    /// 保存时的默认文件名：`DockHover-YYYYMMDD-HHmmss.png`（同一秒内重复保存由 `uniqueDestination` 追加序号）。
    static func defaultFileName(date: Date = Date(), calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let stamp = String(format: "%04d%02d%02d-%02d%02d%02d",
                           parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                           parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        return "DockHover-\(stamp).png"
    }

    /// 在 `directory` 下为 `fileName` 找一个不覆盖已有文件的地址：已存在时依次追加 `-1`、`-2`……
    static func uniqueDestination(in directory: URL, fileName: String,
                                  fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var candidate = directory.appendingPathComponent(fileName)
        var index = 1
        while fileExists(candidate.path) {
            let name = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            candidate = directory.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }

    /// 把条目的原始 PNG 拷贝到指定地址（覆盖已存在的文件）。
    @discardableResult
    static func copyPNG(from source: URL, to destination: URL, fileManager: FileManager = .default) -> Bool {
        guard fileManager.fileExists(atPath: source.path) else { return false }
        do {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: source, to: destination)
            return true
        } catch {
            return false
        }
    }

    /// 把条目的原始 PNG 拷贝到指定地址（覆盖已存在的文件）。
    @discardableResult
    static func copyPNG(for item: ClipboardImageItem, store: ClipboardImageStore, to destination: URL,
                        fileManager: FileManager = .default) -> Bool {
        guard let source = store.fileURL(for: item) else { return false }
        return copyPNG(from: source, to: destination, fileManager: fileManager)
    }

    /// 把给定的 PNG 文件写到「保存到下载」：不覆盖已有文件。
    @discardableResult
    static func saveToDownloads(from source: URL, downloadsDirectory: URL? = nil, fileName: String? = nil,
                                fileManager: FileManager = .default) -> URL? {
        let directory = downloadsDirectory
            ?? fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        let destination = uniqueDestination(in: directory, fileName: fileName ?? defaultFileName()) { path in
            fileManager.fileExists(atPath: path)
        }
        guard copyPNG(from: source, to: destination, fileManager: fileManager) else { return nil }
        return destination
    }

    /// 把给定的 PNG 文件写到「用预览」打开的临时文件（按条目 ID 命名，重复打开复用）。
    @discardableResult
    static func openInPreview(from source: URL, fileName: String, temporaryDirectory: URL? = nil,
                              fileManager: FileManager = .default) -> URL? {
        guard fileManager.fileExists(atPath: source.path) else { return nil }
        let directory = temporaryDirectory
            ?? fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appendingPathComponent("DockHover", isDirectory: true)
                .appendingPathComponent("OpenInPreview", isDirectory: true)
            ?? fileManager.temporaryDirectory.appendingPathComponent("DockHover-OpenInPreview", isDirectory: true)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        let destination = directory.appendingPathComponent(fileName)
        if !fileManager.fileExists(atPath: destination.path),
           !copyPNG(from: source, to: destination, fileManager: fileManager) {
            return nil
        }
        return destination
    }

    /// 用「预览」打开：把条目的原始 PNG 写到缓存目录下的临时文件（保留原始分辨率），再交给预览 App 打开。
    /// 临时文件按条目 ID 命名，重复打开同一张图复用同一个文件，避免临时目录不断堆积。
    @discardableResult
    static func openInPreview(for item: ClipboardImageItem, store: ClipboardImageStore,
                              temporaryDirectory: URL? = nil,
                              fileManager: FileManager = .default) -> URL? {
        guard let source = store.fileURL(for: item) else { return nil }
        return openInPreview(from: source, fileName: item.fileName, temporaryDirectory: temporaryDirectory, fileManager: fileManager)
    }

    /// 保存到下载：写入 `~/Downloads`，不覆盖已有文件。
    @discardableResult
    static func saveToDownloads(for item: ClipboardImageItem, store: ClipboardImageStore,
                                downloadsDirectory: URL? = nil, fileName: String? = nil,
                                fileManager: FileManager = .default) -> URL? {
        guard let source = store.fileURL(for: item) else { return nil }
        return saveToDownloads(from: source, downloadsDirectory: downloadsDirectory, fileName: fileName, fileManager: fileManager)
    }

    /// 另存为：弹出系统保存面板，用户选定位置后写入 PNG。返回最终写入的地址；取消或失败返回 nil。
    /// 面板以独立窗口显示（不依附于预览窗/固定窗），因此非激活面板也可以正常弹出。
    @discardableResult
    static func saveAs(from source: URL, fileName: String? = nil, fileManager: FileManager = .default) -> URL? {
        guard fileManager.fileExists(atPath: source.path) else { return nil }
        let panel = NSSavePanel()
        panel.title = DockHoverLanguage.text("Save As…")
        panel.nameFieldStringValue = fileName ?? defaultFileName()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        // 从非激活的预览/固定窗触发时先激活应用，避免保存面板落到其他 App 窗口后方。
        NSApp.activate()
        guard panel.runModal() == .OK, let destination = panel.url else { return nil }
        guard copyPNG(from: source, to: destination, fileManager: fileManager) else { return nil }
        return destination
    }

    @discardableResult
    static func saveAs(for item: ClipboardImageItem, store: ClipboardImageStore,
                       fileName: String? = nil, fileManager: FileManager = .default) -> URL? {
        guard let source = store.fileURL(for: item) else { return nil }
        return saveAs(from: source, fileName: fileName, fileManager: fileManager)
    }
}

/// 预览窗 / 固定窗口「更多」按钮触发时的统一入口：取宿主视图与按钮位置、弹出原生菜单、
/// 把选中的菜单项交给 `onSelect`。抽出来便于测试「菜单弹出前状态」而不真正阻塞在菜单跟踪中。
@MainActor
enum ClipboardImageMenuAction {
    /// 菜单弹出前需要的全部信息：宿主视图（菜单相对它定位）与按钮下边缘左角（窗口内容坐标）。
    struct Anchor {
        let view: NSView
        let contentPoint: NSPoint
    }

    /// 计算「更多」按钮的锚点：按钮是右上角按钮组中从右往左第 2 个。
    /// 锚点取按钮的**下边缘左角**（而不是中心）：原生菜单会把这个点当作菜单顶边的左侧，
    /// 左边缘对齐 + 顶边贴住按钮下边缘才是 macOS 常见的样子。
    static func anchor(for host: NSView, window: NSWindow) -> Anchor? {
        guard host.window === window else { return nil }
        let contentSize = window.contentRect(forFrameRect: window.frame).size
        let rect = ClipboardPreviewLayout.controlButtonRect(indexFromTrailing: 1, contentSize: contentSize)
        return Anchor(view: host, contentPoint: NSPoint(x: rect.minX, y: rect.minY))
    }

    /// 从宿主视图取窗口并计算锚点；用于按钮回调（此时 `FirstMouseHit.last` 指向被按下的宿主视图）。
    static func anchorForCurrentHost() -> Anchor? {
        guard let host = FirstMouseHit.last, let window = host.window else { return nil }
        return anchor(for: host, window: window)
    }

    /// 弹出菜单：`onSelect` 在菜单项被选中时回调。`view` 的坐标点由 `point` 给出（宿主视图坐标）。
    static func present(presenter: ClipboardImageMenuPresenter, view: NSView, at point: NSPoint,
                        onSelect: @escaping (ClipboardImageMenuItem) -> Void) {
        presenter.popUp(relativeTo: view, at: point, onSelect: onSelect)
    }
}

/// 「更多」菜单的三个操作，按顺序排列；抽成枚举便于单测与 UI 绑定。
enum ClipboardImageMenuItem: Int, CaseIterable {
    case openInPreview
    case saveToDownloads
    case saveAs

    var titleKey: String {
        switch self {
        case .openInPreview: return "Open in Preview"
        case .saveToDownloads: return "Save to Downloads"
        case .saveAs: return "Save As…"
        }
    }

    var title: String { DockHoverLanguage.text(titleKey) }

    var systemImage: String {
        switch self {
        case .openInPreview: return "arrow.up.forward.app"
        case .saveToDownloads: return "arrow.down.circle"
        case .saveAs: return "square.and.arrow.down"
        }
    }
}

/// 负责弹出原生 NSMenu 的协调器：SwiftUI 按钮点击后调用 `popUp`，菜单项回调到控制器。
/// 使用原生 NSMenu 而不是 SwiftUI `Menu`，是因为预览窗/固定窗是不可成为 key 的非激活面板，
/// 原生菜单在 `popUp` 期间自行追踪鼠标与键盘事件，不依赖窗口是否成为 key。
@MainActor
final class ClipboardImageMenuPresenter: NSObject {
    private var onSelect: ((ClipboardImageMenuItem) -> Void)?

    /// 构造菜单：三个菜单项依次对应 `ClipboardImageMenuItem.allCases`，选中后回调 `onSelect`。
    func makeMenu(onSelect: @escaping (ClipboardImageMenuItem) -> Void) -> NSMenu {
        self.onSelect = onSelect
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in ClipboardImageMenuItem.allCases {
            let menuItem = NSMenuItem(title: item.title, action: #selector(handleMenuItem(_:)), keyEquivalent: "")
            menuItem.target = self
            menuItem.tag = item.rawValue
            menuItem.image = NSImage(systemSymbolName: item.systemImage, accessibilityDescription: nil)
            menu.addItem(menuItem)
        }
        return menu
    }

    /// 在 `view` 的坐标点弹出菜单。
    /// `point` 必须是 `view` 自身的视图坐标：SwiftUI 宿主视图是 flipped 的，
    /// 应通过 `FirstMouseHostingView.menuAnchorPoint` 计算（菜单顶边贴按钮下边缘），不要传未转换的内容坐标。
    func popUp(relativeTo view: NSView, at point: NSPoint, onSelect: @escaping (ClipboardImageMenuItem) -> Void) {
        makeMenu(onSelect: onSelect).popUp(positioning: nil, at: point, in: view)
    }

    /// 模拟选择某个菜单项（测试用，与真实点击走同一回调路径）。
    func simulateSelection(of item: ClipboardImageMenuItem, in menu: NSMenu) {
        guard let menuItem = menu.items.first(where: { $0.tag == item.rawValue }) else { return }
        handleMenuItem(menuItem)
    }

    @objc func handleMenuItem(_ sender: NSMenuItem) {
        let callback = onSelect
        onSelect = nil
        guard let item = ClipboardImageMenuItem(rawValue: sender.tag) else { return }
        callback?(item)
    }
}
