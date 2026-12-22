import Foundation

/// Chromium 系浏览器的资料标题规则。
///
/// 这类浏览器把窗口标题写成 `网页标题 - 产品名` 或 `网页标题 - 产品名 - 资料名`；
/// 卡片上希望显示为 `资料名 - 网页标题`（没有资料名时只显示网页标题）。
/// 只用于界面显示，窗口匹配与去重仍使用原始标题。
struct ChromiumProfileTitleRule: Sendable {
    /// 出现在窗口标题里的产品名，例如 `Google Chrome Canary`。
    let productName: String

    /// 拆开的标题组成。
    struct Parts: Equatable, Sendable {
        let pageTitle: String
        let profileName: String?
    }

    /// 解析网页标题与资料名；标题不是该产品的格式时返回 nil。
    ///
    /// 优先匹配最后一个 ` - 产品名 - `：资料名在末尾，可能含 ` - `；
    /// 网页标题里也可能出现同样字样。没有资料名时退回去掉尾部 ` - 产品名`。
    func parse(_ rawTitle: String) -> Parts? {
        let marker = " - \(productName) - "
        if let range = rawTitle.range(of: marker, options: .backwards) {
            let page = String(rawTitle[..<range.lowerBound])
            let profile = String(rawTitle[range.upperBound...])
            if !page.isEmpty, !profile.isEmpty {
                return Parts(pageTitle: page, profileName: profile)
            }
        }
        let suffix = " - \(productName)"
        if rawTitle.hasSuffix(suffix) {
            return Parts(pageTitle: String(rawTitle.dropLast(suffix.count)), profileName: nil)
        }
        return nil
    }

    /// 用于界面显示的标题；不符合该浏览器格式时原样返回。
    func display(_ rawTitle: String) -> String {
        guard let parts = parse(rawTitle) else { return rawTitle }
        guard let profileName = parts.profileName else { return parts.pageTitle }
        return "\(profileName) - \(parts.pageTitle)"
    }
}
