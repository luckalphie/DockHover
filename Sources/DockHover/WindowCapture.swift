import AppKit
import CoreGraphics
import Darwin
import ScreenCaptureKit
import os

private typealias CGSMainConnectionFunction = @convention(c) () -> UInt32
private typealias CGSCopyManagedDisplaySpacesFunction = @convention(c) (UInt32) -> Unmanaged<CFArray>
private typealias CGSCopyWindowsWithOptionsFunction = @convention(c) (UInt32, Int, CFArray, Int, UnsafeMutablePointer<Int>, UnsafeMutablePointer<Int>) -> Unmanaged<CFArray>
private typealias CGSHWCaptureWindowListFunction = @convention(c) (UInt32, UnsafeMutablePointer<CGWindowID>, UInt32, UInt32) -> Unmanaged<CFArray>
private typealias SLSWindowQueryWindowsFunction = @convention(c) (UInt32, CFArray, Int32) -> Unmanaged<CFTypeRef>
private typealias SLSWindowQueryResultCopyWindowsFunction = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>
private typealias SLSWindowIteratorAdvanceFunction = @convention(c) (CFTypeRef) -> Bool
private typealias SLSWindowIteratorGetWindowIDFunction = @convention(c) (CFTypeRef) -> CGWindowID
private typealias SLSWindowIteratorGetAttributesFunction = @convention(c) (CFTypeRef) -> UInt64
private typealias SLSWindowIteratorGetTagsFunction = @convention(c) (CFTypeRef) -> UInt64
private typealias SLSWindowIteratorGetParentIDFunction = @convention(c) (CFTypeRef) -> CGWindowID
private typealias SLSWindowIteratorGetAlphaFunction = @convention(c) (CFTypeRef) -> Float

private let stageManagerSurfaceTags: UInt64 = 0x3 << 56
private let legacyStageManagerSurfaceTag: UInt64 = 1 << 60

private struct SpaceMembership {
    let displayID: String
    let displayNumber: Int
    let spaceID: UInt64
    let desktopNumber: Int
    let isCurrentDesktop: Bool
}

private struct WindowLocationTarget {
    let label: String?
    let displayID: String
    let spaceID: UInt64
}

private func skyLightSymbol<T>(_ name: String, as type: T.Type) -> T? {
    guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
          let symbol = dlsym(handle, name) else { return nil }
    return unsafeBitCast(symbol, to: type)
}

enum ThumbnailState: Equatable {
    case loading, ready, cached, minimized, unavailable, permissionRequired

    var label: String {
        switch self {
        case .loading: return "正在获取预览"
        case .ready: return ""
        case .cached: return "上次预览"
        case .minimized: return "窗口已最小化"
        case .unavailable: return "暂时无法预览"
        case .permissionRequired: return "需要屏幕录制权限"
        }
    }
}

struct Thumbnail {
    let image: CGImage?
    let state: ThumbnailState
    let capturedAt: TimeInterval
}

@MainActor
final class WindowCapture {
    private let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "Capture")
    private let perspective = StageManagerPerspective()

    private static let cgsMainConnection = skyLightSymbol("CGSMainConnectionID", as: CGSMainConnectionFunction.self)
    private static let cgsManagedDisplaySpaces = skyLightSymbol("CGSCopyManagedDisplaySpaces", as: CGSCopyManagedDisplaySpacesFunction.self)
    private static let cgsWindowsWithOptions = skyLightSymbol("CGSCopyWindowsWithOptionsAndTags", as: CGSCopyWindowsWithOptionsFunction.self)
    private static let cgsCaptureWindowList = skyLightSymbol("CGSHWCaptureWindowList", as: CGSHWCaptureWindowListFunction.self)
    private static let slsQueryWindows = skyLightSymbol("SLSWindowQueryWindows", as: SLSWindowQueryWindowsFunction.self)
    private static let slsCopyWindows = skyLightSymbol("SLSWindowQueryResultCopyWindows", as: SLSWindowQueryResultCopyWindowsFunction.self)
    private static let slsAdvance = skyLightSymbol("SLSWindowIteratorAdvance", as: SLSWindowIteratorAdvanceFunction.self)
    private static let slsWindowID = skyLightSymbol("SLSWindowIteratorGetWindowID", as: SLSWindowIteratorGetWindowIDFunction.self)
    private static let slsAttributes = skyLightSymbol("SLSWindowIteratorGetAttributes", as: SLSWindowIteratorGetAttributesFunction.self)
    private static let slsTags = skyLightSymbol("SLSWindowIteratorGetTags", as: SLSWindowIteratorGetTagsFunction.self)
    private static let slsParentID = skyLightSymbol("SLSWindowIteratorGetParentID", as: SLSWindowIteratorGetParentIDFunction.self)
    private static let slsAlpha = skyLightSymbol("SLSWindowIteratorGetAlpha", as: SLSWindowIteratorGetAlphaFunction.self)

    func loadShareableWindows(for pid: pid_t) async throws -> [SCWindow] {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        try Task.checkCancellation()
        let matching = content.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 }
        let presented = presentedWindowIDs(matching.map(\.windowID))
        return matching.filter { presented.contains($0.windowID) }
    }

    /// 枚举所有显示器与桌面中的窗口，并按 Dock 所在显示器计算位置标签。
    func loadSpaceWindowDescriptors(for pid: pid_t, targetDisplayID: String?) -> [WindowDescriptor] {
        let memberships = allSpaceWindowMemberships()
        let targets = locationTargets(from: memberships, targetDisplayID: targetDisplayID)
        let windowIDs = Array(presentedWindowIDs(Array(memberships.keys)))
        guard !windowIDs.isEmpty else { return [] }
        let descriptions: [[CFString: Any]] = {
            let rawIDs = windowIDs.map { UnsafeRawPointer(bitPattern: UInt($0)) }
            let array = rawIDs.withUnsafeBufferPointer {
                CFArrayCreate(nil, UnsafeMutablePointer(mutating: $0.baseAddress), $0.count, nil)
            }
            return CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]] ?? []
        }()

        return descriptions.compactMap { item in
            guard (item[kCGWindowOwnerPID] as? NSNumber)?.int32Value == pid,
                  (item[kCGWindowLayer] as? NSNumber)?.intValue == 0,
                  let number = item[kCGWindowNumber] as? NSNumber,
                  let bounds = item[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            let windowID = CGWindowID(number.uint32Value)
            let target = targets[windowID]
            return WindowDescriptor(id: Int(windowID),
                                    title: item[kCGWindowName] as? String ?? "",
                                    frame: frame,
                                    isOnScreen: item[kCGWindowIsOnscreen] as? Bool ?? false,
                                    isSignificant: frame.width >= 60 && frame.height >= 40,
                                    locationLabel: target?.label,
                                    locationDisplayID: target?.displayID,
                                    locationSpaceID: target?.spaceID)
        }
    }

    /// 过滤只有系统残留记录、窗口状态未 ordered-in 且未最小化的幽灵窗口。
    private func presentedWindowIDs(_ windowIDs: [CGWindowID]) -> Set<CGWindowID> {
        guard !windowIDs.isEmpty else { return [] }
        guard let connection = Self.cgsMainConnection?(),
              let queryWindows = Self.slsQueryWindows,
              let copyWindows = Self.slsCopyWindows,
              let advance = Self.slsAdvance,
              let windowID = Self.slsWindowID,
              let attributes = Self.slsAttributes,
              let tags = Self.slsTags,
              let parentID = Self.slsParentID,
              let alpha = Self.slsAlpha else { return Set(windowIDs) }

        let query = queryWindows(connection, windowIDs as CFArray, 1).takeRetainedValue()
        let iterator = copyWindows(query).takeRetainedValue()
        var presented = Set<CGWindowID>()
        while advance(iterator) {
            let id = windowID(iterator)
            let state = attributes(iterator)
            let windowTags = tags(iterator)
            guard Self.isPresentedWindow(attributes: state, tags: windowTags,
                                         parentID: parentID(iterator), alpha: alpha(iterator)) else { continue }
            presented.insert(id)
        }
        return presented
    }

    /// 台前调度真实窗口不在普通 Space 列表中；保留已显示的窗口和台前调度窗口表面。
    nonisolated static func isPresentedWindow(attributes: UInt64, tags: UInt64, parentID: CGWindowID, alpha: Float) -> Bool {
        guard parentID == 0, alpha > 0.01 else { return false }
        return attributes & 0x2 != 0 ||
            tags & stageManagerSurfaceTags != 0 ||
            tags & legacyStageManagerSurfaceTag != 0
    }

    /// 侧栏代理的画面几何比真实 AX 窗口明显缩小；台前调度只在侧栏中应用透视变换。
    nonisolated static func isStageManagerProxy(capturedFrame: CGRect, accessibilityFrame: CGRect) -> Bool {
        guard capturedFrame.width > 0, capturedFrame.height > 0,
              accessibilityFrame.width > 0, accessibilityFrame.height > 0 else { return false }
        return capturedFrame.width < accessibilityFrame.width * 0.85 &&
            capturedFrame.height < accessibilityFrame.height * 0.85
    }

    private func allSpaceWindowMemberships() -> [CGWindowID: [SpaceMembership]] {
        guard let connection = Self.cgsMainConnection?(),
              let copyManagedDisplaySpaces = Self.cgsManagedDisplaySpaces,
              let copyWindows = Self.cgsWindowsWithOptions else { return [:] }
        let displays = copyManagedDisplaySpaces(connection).takeRetainedValue() as? [[String: Any]] ?? []
        let displayNumbers = displayNumbersByID()
        var memberships = [CGWindowID: [SpaceMembership]]()
        for (displayIndex, display) in displays.enumerated() {
            let displayID = (display["Display Identifier"] as? String ?? "").uppercased()
            let displayNumber = displayNumbers[displayID] ?? displayIndex + 1
            let currentSpaceID = (display["Current Space"] as? [String: Any])?["id64"] as? UInt64
            for (spaceIndex, space) in (display["Spaces"] as? [[String: Any]] ?? []).enumerated() {
                guard let spaceID = space["id64"] as? UInt64 else { continue }
                let desktopNumber = spaceIndex + 1
                let membership = SpaceMembership(displayID: displayID, displayNumber: displayNumber,
                                                 spaceID: spaceID,
                                                 desktopNumber: desktopNumber, isCurrentDesktop: spaceID == currentSpaceID)
                var setTags = 0
                var clearTags = 0
                let windows = copyWindows(connection, 0, [spaceID] as CFArray, 7, &setTags, &clearTags)
                    .takeRetainedValue() as? [CGWindowID] ?? []
                for windowID in windows {
                    let isDuplicate = memberships[windowID]?.contains {
                        $0.displayID == membership.displayID && $0.desktopNumber == membership.desktopNumber
                    } == true
                    if !isDuplicate {
                        memberships[windowID, default: []].append(membership)
                    }
                }
            }
        }
        return memberships
    }

    /// 显示器按屏幕坐标从左到右编号；X 相同时按纵向位置保证顺序稳定。
    private func displayNumbersByID() -> [String: Int] {
        let ordered = NSScreen.screens.compactMap { screen -> (id: String, x: CGFloat, y: CGFloat)? in
            guard let id = screen.dockDisplayID else { return nil }
            return (id, screen.frame.minX, screen.frame.minY)
        }.sorted { lhs, rhs in
            if lhs.x != rhs.x { return lhs.x < rhs.x }
            if lhs.y != rhs.y { return lhs.y < rhs.y }
            return lhs.id < rhs.id
        }
        var numbers = [String: Int]()
        for (index, display) in ordered.enumerated() {
            numbers[display.id] = index + 1
        }
        return numbers
    }

    private func locationTargets(
        from memberships: [CGWindowID: [SpaceMembership]],
        targetDisplayID: String?
    ) -> [CGWindowID: WindowLocationTarget] {
        var targets = [CGWindowID: WindowLocationTarget]()
        for (windowID, locations) in memberships {
            if let target = targetDisplayID, !target.isEmpty {
                let sameDisplay = locations.filter { $0.displayID == target }
                if !sameDisplay.isEmpty {
                    if let current = sameDisplay.first(where: { $0.isCurrentDesktop }) {
                        targets[windowID] = WindowLocationTarget(label: nil,
                                                                 displayID: current.displayID,
                                                                 spaceID: current.spaceID)
                        continue
                    }
                    if let first = sameDisplay.first {
                        targets[windowID] = WindowLocationTarget(label: "桌面\(first.desktopNumber)",
                                                                 displayID: first.displayID,
                                                                 spaceID: first.spaceID)
                    }
                    continue
                }
                if let first = locations.first(where: { $0.isCurrentDesktop }) ?? locations.first {
                    targets[windowID] = WindowLocationTarget(label: "显示器\(first.displayNumber)",
                                                             displayID: first.displayID,
                                                             spaceID: first.spaceID)
                }
            } else if let current = locations.first(where: { $0.isCurrentDesktop }) {
                targets[windowID] = WindowLocationTarget(label: nil,
                                                         displayID: current.displayID,
                                                         spaceID: current.spaceID)
            } else if let first = locations.first {
                targets[windowID] = WindowLocationTarget(label: "桌面\(first.desktopNumber)",
                                                         displayID: first.displayID,
                                                         spaceID: first.spaceID)
            }
        }
        return targets
    }

    func capture(windowID: CGWindowID) async throws -> CGImage {
        guard let connection = Self.cgsMainConnection?(),
              let captureWindowList = Self.cgsCaptureWindowList else { throw WindowActionError.failed }
        var windowID = windowID
        let options: UInt32 = (1 << 19) | (1 << 8) | (1 << 11)
        let images = captureWindowList(connection, &windowID, 1, options).takeRetainedValue() as? [CGImage]
        guard let image = images?.first else { throw WindowActionError.failed }
        return image
    }

    func capture(_ window: SCWindow) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        // 捕获独立窗口，使用捕获源尺寸，不用台前调度侧栏里的屏幕投影尺寸。
        let fitted = PreviewGeometry.aspectFit(filter.contentRect.size, inside: CGSize(width: 720, height: 480))
        guard fitted.width >= 1, fitted.height >= 1 else { throw WindowActionError.failed }
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int(fitted.width.rounded()))
        configuration.height = max(1, Int(fitted.height.rounded()))
        configuration.scalesToFit = true
        configuration.preservesAspectRatio = true
        configuration.ignoreShadowsSingleWindow = true
        configuration.ignoreGlobalClipSingleWindow = true
        configuration.showsCursor = false
        configuration.capturesAudio = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        try Task.checkCancellation()
        return image
    }

    func prepareThumbnail(_ image: CGImage, capturedFrame: CGRect?, accessibilityFrame: CGRect?) async -> StageManagerPerspective.Result {
        let knownProxy: Bool
        var aspectRatio: CGFloat?
        if let frame = accessibilityFrame, frame.width > 0, frame.height > 0 {
            aspectRatio = frame.width / frame.height
            knownProxy = capturedFrame.map { Self.isStageManagerProxy(capturedFrame: $0, accessibilityFrame: frame) } ?? false
        } else {
            knownProxy = false
        }
        // 侧栏代理可能没有 AX 窗口；小尺寸仅用于决定是否尝试识别图像边缘。
        let possibleProxy = capturedFrame.map { $0.width > 0 && $0.height > 0 && $0.width <= 320 && $0.height <= 320 } ?? false
        return await perspective.prepare(image, aspectRatio: aspectRatio, knownProxy: knownProxy, possibleProxy: possibleProxy)
    }

    func logFailure(_ error: Error, pid: pid_t) {
        let error = error as NSError
        logger.error("capture failed pid=\(pid, privacy: .public) domain=\(error.domain, privacy: .public) code=\(error.code, privacy: .public)")
    }
}
