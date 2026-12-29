import AppKit

/// 更新说明内嵌中英双语时用 `【English】` / `【简体中文】` 分段；这里按当前语言取出对应段落。
enum ReleaseNotesLocalizer {
    static let markers: [(language: String, token: String)] = [
        ("en", "【English】"),
        ("zh", "【简体中文】"),
    ]

    /// 按语言抽取对应段落，保留原文本的排版属性；没有任何语言标记时返回 nil，让调用方沿用整段原文。
    static func localized(_ notes: NSAttributedString, chinese: Bool) -> NSAttributedString? {
        let text = notes.string as NSString
        var locations: [(language: String, range: NSRange)] = []
        for marker in markers {
            let range = text.range(of: marker.token)
            if range.location != NSNotFound {
                locations.append((marker.language, range))
            }
        }
        guard !locations.isEmpty else { return nil }
        locations.sort { $0.range.location < $1.range.location }

        var sections: [String: NSRange] = [:]
        for (index, item) in locations.enumerated() {
            let start = item.range.location + item.range.length
            let end = index + 1 < locations.count ? locations[index + 1].range.location : text.length
            sections[item.language] = NSRange(location: start, length: end - start)
        }

        let preferred = chinese ? "zh" : "en"
        guard let section = sections[preferred] ?? sections[chinese ? "en" : "zh"] else { return nil }
        let trimmed = trimWhitespace(text, in: section)
        guard trimmed.length > 0 else { return nil }
        return notes.attributedSubstring(from: trimmed)
    }

    private static func trimWhitespace(_ text: NSString, in range: NSRange) -> NSRange {
        var start = range.location
        var end = range.location + range.length
        let whitespace = CharacterSet.whitespacesAndNewlines
        while start < end, let scalar = Unicode.Scalar(text.character(at: start)), whitespace.contains(scalar) {
            start += 1
        }
        while end > start {
            guard let scalar = Unicode.Scalar(text.character(at: end - 1)), whitespace.contains(scalar) else { break }
            end -= 1
        }
        return NSRange(location: start, length: end - start)
    }
}
