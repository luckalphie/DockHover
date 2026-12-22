import AppKit

/// 切换器窗口范围：默认只含当前显示器当前桌面，可由两个开关放开其他显示器/桌面。
struct DesktopWindowFilter {
    let allowed: Set<CGWindowID>
    let known: Set<CGWindowID>
    /// 当前显示器当前桌面上的窗口，用于激活时判断是否需要跨 Space 路径。
    let current: Set<CGWindowID>

    /// 已知不在允许范围内的窗口被排除；空间信息未知的窗口保留。
    func includes(_ windowNumber: CGWindowID?) -> Bool {
        guard let windowNumber, known.contains(windowNumber) else { return true }
        return allowed.contains(windowNumber)
    }

    func isOnCurrentDesktop(_ windowNumber: CGWindowID?) -> Bool {
        guard let windowNumber, known.contains(windowNumber) else { return true }
        return current.contains(windowNumber)
    }
}

struct SpaceMembership {
    let displayID: String
    let displayNumber: Int
    let spaceID: UInt64
    let desktopNumber: Int?
    let isCurrentDesktop: Bool
}

struct WindowLocationTarget {
    let label: String?
    let displayID: String
    let spaceID: UInt64
}

struct DesktopSnapshot {
    let memberships: [CGWindowID: [SpaceMembership]]

    static func read() -> DesktopSnapshot {
        make(displays: DisplaySpaces.snapshots(), orderedIDs: DisplaySpaces.orderedDisplayIDs(),
             windowIDs: DisplaySpaces.windowIDs(onSpace:))
    }

    static func make(displays: [DisplaySpaceSnapshot], orderedIDs: [String],
                     windowIDs: (UInt64) -> [CGWindowID]) -> DesktopSnapshot {
        var memberships = [CGWindowID: [SpaceMembership]]()
        let ranked = orderedIDs.compactMap { id in displays.first { $0.displayID == id } }
            + displays.filter { !orderedIDs.contains($0.displayID) }
        for (index, display) in ranked.enumerated() {
            let displayNumber = index + 1
            var seen = Set<UInt64>()
            for space in display.spaces where seen.insert(space.id).inserted {
                let number = DesktopNumbering.desktopNumber(spaces: display.spaces, currentSpaceID: space.id)
                let member = SpaceMembership(displayID: display.displayID, displayNumber: displayNumber,
                                             spaceID: space.id, desktopNumber: number,
                                             isCurrentDesktop: display.currentSpaceID == space.id)
                for id in Set(windowIDs(space.id)) {
                    memberships[id, default: []].append(member)
                }
            }
        }
        return DesktopSnapshot(memberships: memberships)
    }

    /// 当前桌面签名：只在签名变化时补窗口，避免每次 Cmd+tab 都做同步工作。
    func currentSignature() -> Set<String> {
        Set(memberships.values.flatMap { locations in
            locations.filter(\.isCurrentDesktop).map { "\($0.displayID):\($0.spaceID)" }
        })
    }

    func target(for id: CGWindowID, displayID: String?, includeOtherDesktops: Bool = true) -> WindowLocationTarget? {
        guard let members = memberships[id] else { return nil }
        let locations = includeOtherDesktops ? members : members.filter(\.isCurrentDesktop)
        let local = locations.filter { $0.displayID == displayID }
        let candidates = local.isEmpty ? locations : local
        guard let best = candidates.first(where: \.isCurrentDesktop) ?? candidates.first else { return nil }
        let label: String?
        if let displayID, !displayID.isEmpty, best.displayID != displayID {
            label = DockHoverLanguage.format("Display %d", best.displayNumber)
        } else if best.isCurrentDesktop {
            label = nil
        } else if let number = best.desktopNumber {
            label = DockHoverLanguage.format("Desktop %d", number)
        } else {
            label = DockHoverLanguage.text("Full Screen")
        }
        return WindowLocationTarget(label: label, displayID: best.displayID, spaceID: best.spaceID)
    }

    /// 只刷新每个显示器的当前 Space 标记，不重新枚举窗口。
    /// 用于 Cmd+tab 会话开始时纠正缓存的桌面范围：切桌面后立刻按键也能拿到正确列表。
    func refreshedCurrentSpaces() -> DesktopSnapshot {
        refreshedCurrentSpaces(displays: DisplaySpaces.snapshots(), orderedIDs: DisplaySpaces.orderedDisplayIDs())
    }

    func refreshedCurrentSpaces(displays: [DisplaySpaceSnapshot],
                                orderedIDs: [String]) -> DesktopSnapshot {
        guard !displays.isEmpty else { return self }
        let byDisplay = Dictionary(displays.map { ($0.displayID, $0) }, uniquingKeysWith: { first, _ in first })
        let ranked = orderedIDs.compactMap { byDisplay[$0] } + displays.filter { !orderedIDs.contains($0.displayID) }
        let numbers = Dictionary(uniqueKeysWithValues: ranked.enumerated().map { ($0.element.displayID, $0.offset + 1) })
        var refreshed = [CGWindowID: [SpaceMembership]]()
        for (windowID, locations) in memberships {
            refreshed[windowID] = locations.map { member in
                guard let display = byDisplay[member.displayID] else { return member }
                return SpaceMembership(displayID: member.displayID,
                                       displayNumber: numbers[member.displayID] ?? member.displayNumber,
                                       spaceID: member.spaceID,
                                       desktopNumber: DesktopNumbering.desktopNumber(spaces: display.spaces,
                                                                                     currentSpaceID: member.spaceID),
                                       isCurrentDesktop: display.currentSpaceID == member.spaceID)
            }
        }
        return DesktopSnapshot(memberships: refreshed)
    }

    /// 切换器窗口范围：当前显示器当前桌面，可由 showsOtherDisplays / showsOtherDesktops 放开；
    /// 空间信息不可用时返回 nil（调用方不做范围过滤）。
    func desktopFilter(for displayID: String?, showsOtherDisplays: Bool, showsOtherDesktops: Bool) -> DesktopWindowFilter? {
        guard !memberships.isEmpty else { return nil }
        let hasTarget = !(displayID ?? "").isEmpty
        var allowed = Set<CGWindowID>()
        var current = Set<CGWindowID>()
        for (windowID, locations) in memberships {
            if locations.contains(where: {
                WindowFilter.matchesSwitcherScope(displayID: $0.displayID, isCurrentDesktop: $0.isCurrentDesktop,
                                                  targetDisplayID: displayID,
                                                  showsOtherDisplays: showsOtherDisplays,
                                                  showsOtherDesktops: showsOtherDesktops)
            }) {
                allowed.insert(windowID)
            }
            if locations.contains(where: { $0.isCurrentDesktop && (!hasTarget || $0.displayID == displayID) }) {
                current.insert(windowID)
            }
        }
        return DesktopWindowFilter(allowed: allowed, known: Set(memberships.keys), current: current)
    }
}
