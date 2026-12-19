import AppKit
import ApplicationServices

/// macOS 合并窗口的标签由 AXTabGroup 描述，后台标签可能保留各自旧的窗口号。
enum WindowTabGrouping {
    struct Observation {
        let element: AXUIElement
        let titles: [String]
        let selectedTitle: String?
    }

    struct Member {
        let number: CGWindowID?
        let title: String
        let group: Int?
        let tabTitles: [String]
        let selectedTitle: String?
        let spaceID: UInt64?
        let isOnScreen: Bool
        let isFocused: Bool
        let isMinimized: Bool
    }

    static func observe(_ window: AXUIElement) -> Observation? {
        // 仅检查窗口的直接子节点，避免把 IDE 编辑器内部的标签页当作系统窗口标签。
        let windowChildren = children(of: window, attribute: kAXChildrenAttribute as CFString, limit: 64)
        guard let group = windowChildren.first(where: {
            AccessibilityService.string($0, kAXRoleAttribute as CFString) == (kAXTabGroupRole as String)
        }) else { return nil }
        let tabs = children(of: group, attribute: kAXChildrenAttribute as CFString, limit: 128)
        var titles = [String]()
        var selected: String?
        for tab in tabs {
            guard AccessibilityService.string(tab, kAXSubroleAttribute as CFString) == "AXTabButton" else { continue }
            let title = AccessibilityService.string(tab, kAXTitleAttribute as CFString).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            titles.append(title)
            let isSelected = (AccessibilityService.value(tab, kAXSelectedAttribute as CFString) as? NSNumber)?.boolValue == true
            let value = (AccessibilityService.value(tab, kAXValueAttribute as CFString) as? NSNumber)?.boolValue == true
            if isSelected || value { selected = title }
        }
        guard titles.count >= 2 else { return nil }
        return Observation(element: group, titles: titles, selectedTitle: selected)
    }

    private static func children(of element: AXUIElement, attribute: CFString, limit: Int) -> [AXUIElement] {
        var count: CFIndex = 0
        guard AXUIElementGetAttributeValueCount(element, attribute, &count) == .success, count > 0, count <= limit else { return [] }
        var value: CFArray?
        guard AXUIElementCopyAttributeValues(element, attribute, 0, count, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    /// 返回每组代表的下标。缺少标签组证据的独立窗口始终保留。
    static func representatives(_ members: [Member]) -> Set<Int> {
        var kept = Set(members.indices)
        // 同一个 WindowServer 窗口可能由多个 AX 元素报告。
        for indices in Dictionary(grouping: members.indices.filter { members[$0].number != nil },
                                  by: { members[$0].number! }).values where indices.count > 1 {
            let representative = indices.first { members[$0].isFocused }
                ?? indices.first { members[$0].isOnScreen } ?? indices[0]
            for index in indices where index != representative { kept.remove(index) }
        }
        let groups = Dictionary(grouping: kept.filter { members[$0].group != nil }.sorted(), by: { members[$0].group! })
        var representatives = [Int: Int]()
        for (group, indices) in groups {
            let representative = indices.first { members[$0].isFocused } ?? indices.first { index in
                let member = members[index]
                return member.selectedTitle.map { matchesTabTitle(member.title, tab: $0) } ?? false
            } ?? indices.first { members[$0].isOnScreen } ?? indices[0]
            representatives[group] = representative
            for index in indices where index != representative { kept.remove(index) }
        }

        // 后台标签可能保留独立 AX 元素。只有标签标题唯一且已离开桌面时才归入该组。
        var claims = [Int: Set<Int>]()
        for (group, representative) in representatives {
            let member = members[representative]
            var titles = member.tabTitles
            let selected = member.selectedTitle ?? member.title
            if let index = titles.firstIndex(where: { matchesTabTitle(selected, tab: $0) }) { titles.remove(at: index) }
            for title in Set(titles) where titles.filter({ $0 == title }).count == 1 {
                let candidates = kept.filter {
                    let candidate = members[$0]
                    let sameSpace = candidate.spaceID == nil || (member.spaceID != nil && candidate.spaceID == member.spaceID)
                    return candidate.group == nil && sameSpace && !candidate.isOnScreen &&
                        !candidate.isFocused && !candidate.isMinimized && matchesTabTitle(candidate.title, tab: title)
                }
                if candidates.count == 1, let candidate = candidates.first {
                    claims[candidate, default: []].insert(group)
                }
            }
        }
        for (candidate, groups) in claims where groups.count == 1 { kept.remove(candidate) }
        return kept
    }

    private static func matchesTabTitle(_ title: String, tab: String) -> Bool {
        guard !tab.isEmpty else { return false }
        return title == tab || [" — ", " – ", " - ", " | "].contains { title.hasPrefix(tab + $0) }
    }
}
