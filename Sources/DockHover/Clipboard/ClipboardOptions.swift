import AppKit
import Combine
import Foundation

/// 剪贴板功能配置：单条最大长度、历史条数、收藏条数、图片张数、忽略的应用。
/// 统一负责默认值校验与 UserDefaults 持久化。
@MainActor
final class ClipboardOptions: ObservableObject {
    static let maxLengthOptions = [10_000, 100_000, 1_000_000]
    static let historyLimitOptions = [50, 100, 200, 500]
    static let favoriteLimitOptions = [20, 50, 100, 200]
    static let defaultFavoriteItems = 50
    static let imageLimitOptions = [5, 10, 20, 50]
    static let defaultImageItems = ClipboardImageHistoryLogic.defaultMaxItems

    private enum Keys {
        static let ignoredApps = "clipboardIgnoredBundleIDs"
        static let maxLength = "clipboardMaxItemLength"
        static let historyLimit = "clipboardMaxHistoryItems"
        static let favoriteLimit = "clipboardMaxFavoriteItems"
        static let imageLimit = "clipboardMaxImageItems"
    }

    private let defaults: UserDefaults

    /// 单条文本最大长度（字符数）。
    @Published var maxItemLength: Int {
        didSet { defaults.set(maxItemLength, forKey: Keys.maxLength) }
    }

    /// 历史条数上限。
    @Published var maxHistoryItems: Int {
        didSet { defaults.set(maxHistoryItems, forKey: Keys.historyLimit) }
    }

    /// 收藏条数上限（超出时淘汰最旧的收藏）。
    @Published var maxFavoriteItems: Int {
        didSet { defaults.set(maxFavoriteItems, forKey: Keys.favoriteLimit) }
    }

    /// 图片条数上限（超出时淘汰最旧的图片并删除对应文件）。
    @Published var maxImageItems: Int {
        didSet { defaults.set(maxImageItems, forKey: Keys.imageLimit) }
    }

    /// 被忽略的应用（bundle identifier）：来自这些应用的复制不会被记录。
    @Published var ignoredBundleIDs: [String] {
        didSet { defaults.set(ignoredBundleIDs, forKey: Keys.ignoredApps) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedMax = defaults.object(forKey: Keys.maxLength) as? Int ?? ClipboardHistoryLogic.maxTextLength
        maxItemLength = Self.maxLengthOptions.contains(storedMax) ? storedMax : ClipboardHistoryLogic.maxTextLength
        let storedHistory = defaults.object(forKey: Keys.historyLimit) as? Int ?? ClipboardHistoryLogic.maxItems
        maxHistoryItems = Self.historyLimitOptions.contains(storedHistory) ? storedHistory : ClipboardHistoryLogic.maxItems
        let storedFavorites = defaults.object(forKey: Keys.favoriteLimit) as? Int ?? Self.defaultFavoriteItems
        maxFavoriteItems = Self.favoriteLimitOptions.contains(storedFavorites) ? storedFavorites : Self.defaultFavoriteItems
        let storedImages = defaults.object(forKey: Keys.imageLimit) as? Int ?? Self.defaultImageItems
        maxImageItems = Self.imageLimitOptions.contains(storedImages) ? storedImages : Self.defaultImageItems
        ignoredBundleIDs = defaults.stringArray(forKey: Keys.ignoredApps) ?? []
    }

    func addIgnoredApp(_ url: URL) {
        guard let bundleID = Bundle(url: url)?.bundleIdentifier else { return }
        addIgnoredApp(bundleID)
    }

    func addIgnoredApp(_ bundleID: String) {
        guard !ignoredBundleIDs.contains(bundleID) else { return }
        ignoredBundleIDs.append(bundleID)
    }

    func removeIgnoredApp(_ bundleID: String) {
        ignoredBundleIDs.removeAll { $0 == bundleID }
    }

    func displayName(forBundleID bundleID: String) -> String {
        AppPicker.displayName(forBundleID: bundleID)
    }
}
