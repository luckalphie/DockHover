import AppKit

struct SwitcherCandidates {
    var desktops = DesktopSnapshot(memberships: [:])
    var items: [WindowKey: SwitcherWindow] = [:]
    var history = WindowHistory<WindowKey>()

    @MainActor
    static func load(preferences: AppPreferences, capture: WindowCapture, catalog: WindowCatalog) async -> (DesktopSnapshot, [SwitcherWindow])? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excluded = WindowFilter.excludedBundleIDs(from: preferences.switcherExcludedApplications)
        let desktops = DesktopSnapshot.read()
        let descriptors = capture.allSpaceWindowDescriptors(targetDisplayID: nil, snapshot: desktops)
        let snapshot = await SwitcherWindowEnumerator.enumerate(excludedPIDs: [], excludedBundleIDs: excluded,
                                                                descriptors: descriptors)
        guard !Task.isCancelled else { return nil }
        let known = snapshot.rejected.union(snapshot.items.compactMap(\.window.windowNumber))
        let extra = SwitcherWindowEnumerator.supplement(from: descriptors, excluding: known,
                                                        excludedPIDs: [ownPID], excludedBundleIDs: excluded,
                                                        accessoryPIDs: snapshot.accessoryPIDs)
        var resolvedExtra = extra
        for (pid, indices) in Dictionary(grouping: resolvedExtra.indices, by: { resolvedExtra[$0].pid }) {
            guard !Task.isCancelled else { return nil }
            let restored = await catalog.restoreElements(for: indices.map { resolvedExtra[$0].window }, pid: pid)
            for (index, window) in zip(indices, restored) { resolvedExtra[index].window = window }
        }
        let combined = snapshot.items + resolvedExtra
        let locations = Dictionary(grouping: descriptors, by: \.ownerPID)
        var removed = Set<UUID>()
        for (pid, group) in Dictionary(grouping: combined, by: \.pid) where group.count > 1 {
            guard !Task.isCancelled else { return nil }
            let kept = await catalog.groupedWindows(group.map(\.window), for: group[0].application, locations: locations[pid] ?? [])
            let ids = Set(kept.map(\.id))
            for item in group where !ids.contains(item.window.id) { removed.insert(item.window.id) }
        }
        guard !Task.isCancelled else { return nil }
        return (desktops, combined.filter { !removed.contains($0.window.id) && !$0.application.isTerminated })
    }

    /// 会话开始时同步跟上桌面变化：先刷新 Space 标记，再只在桌面真的变了时补一次窗口描述。
    /// 不跑 AX 枚举、不抓缩略图，开销始终低于一次完整缓存刷新。
    @MainActor
    mutating func refreshForSession(preferences: AppPreferences, capture: WindowCapture) {
        let fresh = DesktopSnapshot.read()
        let changed = fresh.currentSignature() != desktops.currentSignature()
        desktops = changed ? fresh : desktops.refreshedCurrentSpaces()
        guard changed else { return }
        let excluded = WindowFilter.excludedBundleIDs(from: preferences.switcherExcludedApplications)
        let descriptors = capture.allSpaceWindowDescriptors(targetDisplayID: nil, snapshot: fresh)
        let known = Set(items.values.compactMap(\.window.windowNumber))
        let accessoryPIDs = Set(items.values.filter { $0.application.activationPolicy == .accessory }.map(\.pid))
        let added = SwitcherWindowEnumerator.supplement(from: descriptors, excluding: known,
                                                        excludedPIDs: [ProcessInfo.processInfo.processIdentifier],
                                                        excludedBundleIDs: excluded,
                                                        accessoryPIDs: accessoryPIDs)
        for item in added where !item.application.isTerminated { items[item.key] = item }
        history.reconcile(Array(items.keys))
    }

    mutating func update(_ windows: [SwitcherWindow], desktops: DesktopSnapshot) {
        self.desktops = desktops
        items = Dictionary(windows.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        history.reconcile(windows.map(\.key))
    }

    func ordered(displayID: String?, otherDisplays: Bool, otherDesktops: Bool, pending: WindowKey?) -> [SwitcherWindow] {
        let filter = desktops.desktopFilter(for: displayID, showsOtherDisplays: otherDisplays, showsOtherDesktops: otherDesktops)
        let visible = Set(items.values.filter { filter?.includes($0.window.windowNumber) != false }.map(\.key))
        return history.snapshot(visible: visible, pending: pending).compactMap { key in
            guard var item = items[key], !item.application.isTerminated else { return nil }
            if let number = item.window.windowNumber, let target = desktops.target(for: number, displayID: displayID, includeOtherDesktops: otherDesktops) {
                item.window.locationSpaceID = target.spaceID
                item.window.locationDisplayID = target.displayID
                item.window.locationLabel = target.label
                item.window.isOnCurrentDesktop = filter?.isOnCurrentDesktop(number) ?? true
            }
            return item
        }
    }
}
