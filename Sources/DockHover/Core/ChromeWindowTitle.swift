import Foundation

/// Chrome 系浏览器窗口标题格式化。
///
/// Chrome 多资料时 macOS 窗口标题格式为 `页面标题 - Google Chrome - 资料名`。
/// 这里把它显示为 `资料名 - 网页标题`；单资料时去掉尾部 ` - Google Chrome`，
/// 只显示网页标题。非 Chrome 应用保持原样。
///
/// 只用于界面显示，窗口匹配与去重仍使用原始标题。
enum ChromeWindowTitle {
    /// Chrome 系 bundle id。
    static let bundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.google.Chrome.beta",
        "com.google.Chrome.dev",
    ]

    /// 资料名分隔符，按 ` - Google Chrome - ` 这种固定形式匹配，
    /// 而不是按通用 ` - ` 拆分取末段（网页标题或资料名都可能含 ` - `）。
    private static let markers = [
        " - Google Chrome - ",
        " - Google Chrome Canary - ",
        " - Google Chrome Beta - ",
        " - Google Chrome Dev - ",
    ]

    /// 单资料时去掉的尾巴。
    private static let suffixes = [
        " - Google Chrome",
        " - Google Chrome Canary",
        " - Google Chrome Beta",
        " - Google Chrome Dev",
    ]

    static func isChrome(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return bundleIDs.contains(bundleID)
    }

    /// 返回用于界面显示的标题。
    static func display(_ title: String, bundleID: String?) -> String {
        guard isChrome(bundleID) else { return title }

        // 取最后一个分隔符：资料名在末尾，因此它能完整保留资料名里的 ` - `。
        // 同时也正确处理网页标题里含 ` - Google Chrome - ` 的情况。
        var bestRange: Range<String.Index>?
        for marker in markers {
            if let range = title.range(of: marker, options: .backwards) {
                if bestRange == nil || range.lowerBound > bestRange!.lowerBound {
                    bestRange = range
                }
            }
        }
        if let range = bestRange {
            let page = String(title[..<range.lowerBound])
            let profile = String(title[range.upperBound...])
            if !page.isEmpty, !profile.isEmpty {
                return "\(profile) - \(page)"
            }
        }

        // 没有资料名：去掉尾部产品名，只留网页标题。
        for suffix in suffixes where title.hasSuffix(suffix) {
            return String(title.dropLast(suffix.count))
        }
        return title
    }
}
