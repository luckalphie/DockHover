import AppKit
import CoreGraphics
import Darwin

private typealias CGSMainConnectionIDFunction = @convention(c) () -> UInt32
private typealias CGSCopyManagedDisplaySpacesFunction = @convention(c) (UInt32) -> Unmanaged<CFArray>
private typealias CGSCopyWindowsWithOptionsFunction = @convention(c) (UInt32, Int, CFArray, Int, UnsafeMutablePointer<Int>, UnsafeMutablePointer<Int>) -> Unmanaged<CFArray>
private typealias SLSManagedDisplaySetCurrentSpaceFunction = @convention(c) (UInt32, CFString, UInt64) -> Void
private typealias SLSCopyManagedDisplayForSpaceFunction = @convention(c) (UInt32, UInt64) -> Unmanaged<CFString>

/// 显示器上的单个 Space：`type == 0` 为普通桌面，全屏 App 等其他类型不参与桌面编号。
struct DisplaySpace: Equatable, Sendable {
    let id: UInt64
    let type: Int

    var isDesktop: Bool { type == 0 }
}

struct DisplaySpaceSnapshot: Equatable, Sendable {
    let displayID: String
    let spaces: [DisplaySpace]
    let currentSpaceID: UInt64?
}

/// 桌面编号规则：只统计普通桌面，跳过全屏 App 等非桌面 Space。
enum DesktopNumbering {
    /// 当前 Space 是普通桌面时返回其编号（从 1 开始）；全屏 App 等返回 nil。
    static func desktopNumber(spaces: [DisplaySpace], currentSpaceID: UInt64?) -> Int? {
        guard let currentSpaceID,
              let index = spaces.firstIndex(where: { $0.id == currentSpaceID }),
              spaces[index].isDesktop else { return nil }
        return spaces[0...index].filter(\.isDesktop).count
    }

    /// 当前 Space 不是普通桌面时，取之前最近的普通桌面编号；之前没有则取 1（只要存在普通桌面）。
    static func nearestDesktopNumber(spaces: [DisplaySpace], currentSpaceID: UInt64?) -> Int? {
        guard spaces.contains(where: \.isDesktop) else { return nil }
        guard let currentSpaceID, let index = spaces.firstIndex(where: { $0.id == currentSpaceID }) else { return 1 }
        let before = spaces[0...index].filter(\.isDesktop).count
        return before > 0 ? before : 1
    }

    /// 全屏 App 激活时保持上一个普通桌面编号；没有历史值时退回到最近的普通桌面编号。
    static func resolvedNumber(spaces: [DisplaySpace], currentSpaceID: UInt64?, lastKnown: Int?) -> Int? {
        if let number = desktopNumber(spaces: spaces, currentSpaceID: currentSpaceID) { return number }
        if let lastKnown { return lastKnown }
        return nearestDesktopNumber(spaces: spaces, currentSpaceID: currentSpaceID)
    }
}

/// 桌面指示器菜单条目：普通桌面带编号，全屏 App 空间不编号，按系统 Space 顺序混排。
enum DesktopIndicatorMenuEntry: Equatable, Sendable {
    case desktop(number: Int, spaceID: UInt64)
    case fullScreen(spaceID: UInt64)
}

enum DesktopIndicatorMenu {
    static func entries(for snapshot: DisplaySpaceSnapshot) -> [DesktopIndicatorMenuEntry] {
        var desktopNumber = 0
        return snapshot.spaces.map { space in
            if space.isDesktop {
                desktopNumber += 1
                return .desktop(number: desktopNumber, spaceID: space.id)
            }
            return .fullScreen(spaceID: space.id)
        }
    }
}

/// 读取 SkyLight 的显示器 Space 列表与桌面上的窗口所属应用。
enum DisplaySpaces {
    private static let cgsMainConnection = skyLightSymbol("CGSMainConnectionID", as: CGSMainConnectionIDFunction.self)
    private static let cgsManagedDisplaySpaces = skyLightSymbol("CGSCopyManagedDisplaySpaces", as: CGSCopyManagedDisplaySpacesFunction.self)
    private static let cgsWindowsWithOptions = skyLightSymbol("CGSCopyWindowsWithOptionsAndTags", as: CGSCopyWindowsWithOptionsFunction.self)
    private static let slsSetCurrentSpace = skyLightSymbol("SLSManagedDisplaySetCurrentSpace", as: SLSManagedDisplaySetCurrentSpaceFunction.self)
    private static let slsCopyDisplayForSpace = skyLightSymbol("SLSCopyManagedDisplayForSpace", as: SLSCopyManagedDisplayForSpaceFunction.self)

    private static func skyLightSymbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    static func snapshots() -> [DisplaySpaceSnapshot] {
        guard let connection = cgsMainConnection?(),
              let copySpaces = cgsManagedDisplaySpaces else { return [] }
        let displays = copySpaces(connection).takeRetainedValue() as? [[String: Any]] ?? []
        return parse(displays)
    }

    static func parse(_ displays: [[String: Any]]) -> [DisplaySpaceSnapshot] {
        displays.compactMap { display in
            guard let identifier = display["Display Identifier"] as? String, !identifier.isEmpty else { return nil }
            let current = uint64((display["Current Space"] as? [String: Any])?["id64"])
            let spaces = (display["Spaces"] as? [[String: Any]] ?? []).compactMap { space -> DisplaySpace? in
                guard let id = uint64(space["id64"]) else { return nil }
                let type = (space["type"] as? NSNumber)?.intValue ?? (space["type"] as? String).flatMap(Int.init) ?? 0
                return DisplaySpace(id: id, type: type)
            }
            return DisplaySpaceSnapshot(displayID: identifier.uppercased(), spaces: spaces, currentSpaceID: current)
        }
    }

    /// 指定 Space 上的一个普通窗口（进程 + 窗口号），用于跨桌面激活以触发系统切换动画。
    struct SpaceWindow: Sendable {
        let pid: pid_t
        let windowID: CGWindowID
    }

    /// 指定 Space 上拥有普通窗口的进程，按窗口顺序去重。
    @MainActor
    static func appPIDs(onSpace spaceID: UInt64) -> [pid_t] {
        spaceWindows(onSpace: spaceID).map(\.pid)
    }

    /// 指定 Space 上的普通窗口列表，按窗口顺序去重到每个进程一个窗口。
    static func windowIDs(onSpace spaceID: UInt64) -> [CGWindowID] {
        guard let connection = cgsMainConnection?(),
              let copyWindows = cgsWindowsWithOptions else { return [] }
        var setTags = 0
        var clearTags = 0
        return copyWindows(connection, 0, [spaceID] as CFArray, 7, &setTags, &clearTags)
            .takeRetainedValue() as? [CGWindowID] ?? []
    }

    @MainActor
    static func spaceWindows(onSpace spaceID: UInt64) -> [SpaceWindow] {
        let windowIDs = windowIDs(onSpace: spaceID)
        guard !windowIDs.isEmpty else { return [] }
        let rawIDs = windowIDs.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        let array = rawIDs.withUnsafeBufferPointer {
            CFArrayCreate(nil, UnsafeMutablePointer(mutating: $0.baseAddress), $0.count, nil)
        }
        let descriptions = CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]] ?? []
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var seen = Set<pid_t>()
        var windows = [SpaceWindow]()
        for item in descriptions {
            guard (item[kCGWindowLayer] as? NSNumber)?.intValue == 0,
                  let ownerPID = (item[kCGWindowOwnerPID] as? NSNumber)?.int32Value,
                  ownerPID != ownPID,
                  let windowID = item[kCGWindowNumber] as? CGWindowID,
                  let bounds = item[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width >= 60, frame.height >= 40 else { continue }
            if seen.insert(ownerPID).inserted {
                windows.append(SpaceWindow(pid: ownerPID, windowID: windowID))
            }
        }
        return windows
    }

    /// 切换到指定的普通桌面 Space。优先用 spaceID 反查 display UUID，取不到时退回传入的显示器 ID。
    @MainActor
    @discardableResult
    static func activateSpace(_ spaceID: UInt64, onDisplay fallbackDisplayID: String) -> Bool {
        guard let connection = cgsMainConnection?(),
              let setCurrent = slsSetCurrentSpace else { return false }
        let displayID: CFString
        if let copyDisplay = slsCopyDisplayForSpace,
           let uuid = copyDisplay(connection, spaceID).takeRetainedValue() as String? {
            displayID = uuid as CFString
        } else {
            displayID = fallbackDisplayID as CFString
        }
        setCurrent(connection, displayID, spaceID)
        return true
    }

    static func displayID(for screen: NSScreen) -> String? { screen.dockDisplayID }

    /// 显示器按屏幕坐标从左到右编号；X 相同时按纵向位置保证顺序稳定。
    static func orderedDisplayIDs() -> [String] {
        NSScreen.screens.compactMap { screen -> (id: String, x: CGFloat, y: CGFloat)? in
            guard let id = displayID(for: screen) else { return nil }
            return (id, screen.frame.minX, screen.frame.minY)
        }.sorted { lhs, rhs in
            if lhs.x != rhs.x { return lhs.x < rhs.x }
            if lhs.y != rhs.y { return lhs.y < rhs.y }
            return lhs.id < rhs.id
        }.map(\.id)
    }

    private static func uint64(_ value: Any?) -> UInt64? {
        if let value = value as? UInt64 { return value }
        if let number = value as? NSNumber { return number.uint64Value }
        if let string = value as? String { return UInt64(string) }
        return nil
    }
}
