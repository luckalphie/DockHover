import Foundation

/// 能提供窗口标题展示规则的能力协议。
protocol WindowTitleProviding: Sendable {
    func titleRules() -> [WindowTitleFormatter.Rule]
}

/// 窗口标题的展示格式化入口。
///
/// 有些应用会在窗口标题里塞进产品名、资料名等字段，卡片上希望按应用自己的规则重新呈现。
/// 这里只提供通用机制：按 bundle id 选择已注册的规则并应用；没有规则的应用标题原样返回。
/// 具体应用的规则由 AppProviders 提供，本文件不感知任何具体应用或 bundle id。
struct WindowTitleFormatter: Sendable {
    /// 一组 bundle id 共用的标题展示规则。
    struct Rule: Sendable {
        let bundleIDs: Set<String>
        let format: @Sendable (_ rawTitle: String) -> String

        init(bundleIDs: Set<String>, format: @escaping @Sendable (_ rawTitle: String) -> String) {
            self.bundleIDs = bundleIDs
            self.format = format
        }
    }

    private let rulesByBundleID: [String: @Sendable (_ rawTitle: String) -> String]

    init(rules: [Rule]) {
        var table = [String: @Sendable (_ rawTitle: String) -> String]()
        for rule in rules {
            for bundleID in rule.bundleIDs where table[bundleID] == nil {
                table[bundleID] = rule.format
            }
        }
        rulesByBundleID = table
    }

    /// 该 bundle id 是否有对应的展示规则。
    func handles(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return rulesByBundleID[bundleID] != nil
    }

    /// 返回用于界面显示的标题；没有匹配规则时原样返回。
    func displayTitle(_ rawTitle: String, bundleID: String?) -> String {
        guard let bundleID, let format = rulesByBundleID[bundleID] else { return rawTitle }
        return format(rawTitle)
    }
}
