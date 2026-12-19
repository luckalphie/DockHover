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
