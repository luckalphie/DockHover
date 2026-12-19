import AppKit
import CoreGraphics
import Darwin
import ScreenCaptureKit
import os

private typealias CGSMainConnectionFunction = @convention(c) () -> UInt32
private typealias CGSCopyManagedDisplaySpacesFunction = @convention(c) (UInt32) -> Unmanaged<CFArray>
private typealias CGSCopyWindowsWithOptionsFunction = @convention(c) (UInt32, Int, CFArray, Int, UnsafeMutablePointer<Int>, UnsafeMutablePointer<Int>) -> Unmanaged<CFArray>
private typealias CGSHWCaptureWindowListFunction = @convention(c) (UInt32, UnsafeMutablePointer<CGWindowID>, UInt32, UInt32) -> Unmanaged<CFArray>?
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
        case .loading: return DockHoverLanguage.text("Loading preview")
        case .ready: return ""
        case .cached: return DockHoverLanguage.text("Last preview")
        case .minimized: return DockHoverLanguage.text("Window minimized")
        case .unavailable: return DockHoverLanguage.text("Preview unavailable")
        case .permissionRequired: return DockHoverLanguage.text("Screen Recording permission required")
        }
    }
}

struct Thumbnail {
    let image: CGImage?
    let state: ThumbnailState
}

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

@MainActor
final class WindowCapture {
    private let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "Capture")
    private let perspective = StageManagerPerspective()
    private static let thumbnailBounds = CGSize(width: 720, height: 480)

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
        allSpaceWindowDescriptors(targetDisplayID: targetDisplayID, pid: pid)
    }

    /// 所有应用的已呈现窗口；`pid` 为 nil 时不按进程过滤，供切换器补齐 AX 看不到的其他桌面窗口。
    /// 复用与预览完全一致的 SkyLight 成员关系和 presented 判定，筛选规则不变。
    func allSpaceWindowDescriptors(targetDisplayID: String?, pid: pid_t? = nil) -> [WindowDescriptor] {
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
            let ownerPID = (item[kCGWindowOwnerPID] as? NSNumber)?.int32Value
            if let pid, ownerPID != pid { return nil }
            guard ownerPID != nil,
                  (item[kCGWindowLayer] as? NSNumber)?.intValue == 0,
                  let number = item[kCGWindowNumber] as? NSNumber,
                  let bounds = item[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            let windowID = CGWindowID(number.uint32Value)
            let target = targets[windowID]
            return WindowDescriptor(id: Int(windowID),
                                    title: item[kCGWindowName] as? String ?? "",
                                    frame: frame,
                                    windowNumber: windowID,
                                    ownerPID: ownerPID,
                                    isOnScreen: item[kCGWindowIsOnscreen] as? Bool ?? false,
                                    isSignificant: frame.width >= 60 && frame.height >= 40,
                                    locationLabel: target?.label,
                                    locationDisplayID: target?.displayID,
                                    locationSpaceID: target?.spaceID)
        }
    }

    /// 切换器窗口范围：当前显示器当前桌面，可由 showsOtherDisplays / showsOtherDesktops 放开；
    /// 空间信息不可用时返回 nil（调用方不做范围过滤）。
    func desktopFilter(for displayID: String?, showsOtherDisplays: Bool, showsOtherDesktops: Bool) -> DesktopWindowFilter? {
        let memberships = allSpaceWindowMemberships()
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
                        targets[windowID] = WindowLocationTarget(label: DockHoverLanguage.format("Desktop %d", first.desktopNumber),
                                                                 displayID: first.displayID,
                                                                 spaceID: first.spaceID)
                    }
                    continue
                }
                if let first = locations.first(where: { $0.isCurrentDesktop }) ?? locations.first {
                    targets[windowID] = WindowLocationTarget(label: DockHoverLanguage.format("Display %d", first.displayNumber),
                                                             displayID: first.displayID,
                                                             spaceID: first.spaceID)
                }
            } else if let current = locations.first(where: { $0.isCurrentDesktop }) {
                targets[windowID] = WindowLocationTarget(label: nil,
                                                         displayID: current.displayID,
                                                         spaceID: current.spaceID)
            } else if let first = locations.first {
                targets[windowID] = WindowLocationTarget(label: DockHoverLanguage.format("Desktop %d", first.desktopNumber),
                                                         displayID: first.displayID,
                                                         spaceID: first.spaceID)
            }
        }
        return targets
    }

    private func capture(windowID: CGWindowID) throws -> CGImage {
        guard let connection = Self.cgsMainConnection?(),
              let captureWindowList = Self.cgsCaptureWindowList else { throw WindowActionError.failed }
        var windowID = windowID
        let options: UInt32 = (1 << 19) | (1 << 8) | (1 << 11)
        let images = captureWindowList(connection, &windowID, 1, options)?.takeRetainedValue() as? [CGImage]
        guard let image = images?.first else { throw WindowActionError.failed }
        let size = CGSize(width: image.width, height: image.height)
        let fitted = PreviewGeometry.aspectFit(size, inside: Self.thumbnailBounds)
        guard fitted.width < size.width || fitted.height < size.height else { return image }
        // SkyLight 返回原尺寸画面，缩小后再保留到本次悬停结束。
        let width = max(1, Int(fitted.width.rounded()))
        let height = max(1, Int(fitted.height.rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw WindowActionError.failed }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let thumbnail = context.makeImage() else { throw WindowActionError.failed }
        return thumbnail
    }

    func capture(_ window: SCWindow) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        // 捕获独立窗口，使用捕获源尺寸，不用台前调度侧栏里的屏幕投影尺寸。
        let fitted = PreviewGeometry.aspectFit(filter.contentRect.size, inside: Self.thumbnailBounds)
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

    func capturePreview(_ window: AccessibleWindow, source: SCWindow?, cached: Thumbnail?,
                        catalog: WindowCatalog, application: NSRunningApplication) async -> Thumbnail {
        let unavailable = Thumbnail(image: nil, state: .unavailable)
        let permissionRequired = Thumbnail(image: nil, state: .permissionRequired)
        guard let windowNumber = window.windowNumber else { return unavailable }
        if let source {
            do {
                let raw = try await capture(source)
                if Self.isLikelyBlank(raw) {
                    logPreviewResult(for: application, window: window, stage: "screenCaptureKit",
                                     result: "blankRetrySkyLight")
                    let confirmed: Bool
                    if window.element == nil {
                        confirmed = true
                    } else {
                        confirmed = await catalog.confirmsCaptureWindow(window, number: windowNumber)
                    }
                    if confirmed, CGPreflightScreenCaptureAccess(),
                       let description = shareableWindowDescription(windowNumber, pid: application.processIdentifier),
                       let recovered = try? capture(windowID: windowNumber),
                       !Self.isLikelyBlank(recovered) {
                        let frame = (description[kCGWindowBounds] as? NSDictionary).flatMap {
                            CGRect(dictionaryRepresentation: $0)
                        }
                        return await makePreviewThumbnail(recovered, capturedFrame: frame, cached: cached,
                                                          window: window, application: application)
                    }
                    if let cached {
                        return cached
                    }
                    return unavailable
                }
                // 对已知代理先尝试正常截图；只有截图变形时才按缓存、还原图的顺序取用。
                return await makePreviewThumbnail(raw, capturedFrame: source.frame, cached: cached, window: window, application: application)
            } catch {
                guard !Task.isCancelled else { return unavailable }
                let failure = error as NSError
                let isScreenCaptureKitError = failure.domain == SCStreamErrorDomain
                if (isScreenCaptureKitError && failure.code == SCStreamError.Code.userDeclined.rawValue) ||
                    !CGPreflightScreenCaptureAccess() {
                    logPreviewResult(for: application, window: window, stage: "screenCaptureKit", result: "permissionRequired", error: error)
                    return permissionRequired
                }
                if let cached {
                    logPreviewResult(for: application, window: window, stage: "screenCaptureKit", result: "cached", error: error)
                    return cached
                }
                // 仅对系统捕获错误补抓一次，窗口号必须由 AX 确认。
                let canRetry = isScreenCaptureKitError && failure.code == SCStreamError.Code.internalError.rawValue
                logPreviewResult(for: application, window: window, stage: "screenCaptureKit",
                                 result: canRetry ? "retrySkyLight" : "unavailable", error: error)
                guard canRetry else { return unavailable }
                let confirmed: Bool
                if window.element == nil {
                    confirmed = true
                } else {
                    confirmed = await catalog.confirmsCaptureWindow(window, number: windowNumber)
                }
                guard confirmed else {
                    if !Task.isCancelled {
                        logPreviewResult(for: application, window: window, stage: "skyLight", result: "windowUnverified")
                    }
                    return unavailable
                }
            }
        }

        guard !Task.isCancelled, !application.isTerminated else { return unavailable }
        guard CGPreflightScreenCaptureAccess() else {
            logPreviewResult(for: application, window: window, stage: "skyLight", result: "permissionRequired")
            return permissionRequired
        }
        guard let description = shareableWindowDescription(windowNumber, pid: application.processIdentifier) else {
            logPreviewResult(for: application, window: window, stage: "skyLight", result: "windowUnavailable")
            return unavailable
        }
        do {
            let raw = try capture(windowID: windowNumber)
            if Self.isLikelyBlank(raw) {
                logPreviewResult(for: application, window: window, stage: "skyLight", result: "blank")
                return cached ?? unavailable
            }
            let frame = (description[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
            let thumbnail = await makePreviewThumbnail(raw, capturedFrame: frame, cached: cached, window: window, application: application)
            if !Task.isCancelled, source != nil {
                let result = thumbnail.image == nil ? "unavailable" : "recovered"
                logPreviewResult(for: application, window: window, stage: "skyLight", result: result)
            }
            return thumbnail
        } catch {
            logPreviewResult(for: application, window: window, stage: "skyLight",
                             result: cached == nil ? "unavailable" : "cached", error: error)
            return cached ?? unavailable
        }
    }

    private func makePreviewThumbnail(_ raw: CGImage, capturedFrame: CGRect?, cached: Thumbnail?,
                                      window: AccessibleWindow, application: NSRunningApplication) async -> Thumbnail {
        let prepared = await prepareThumbnail(raw, capturedFrame: capturedFrame, accessibilityFrame: window.frame)
        switch prepared {
        case .straight(let image):
            return Thumbnail(image: image, state: .ready)
        case .corrected(let image):
            if let cached {
                logPreviewResult(for: application, window: window, stage: "perspective", result: "cached")
                return cached
            }
            return Thumbnail(image: image, state: .ready)
        case .unavailable:
            logPreviewResult(for: application, window: window, stage: "perspective",
                             result: cached == nil ? "unavailable" : "cached")
            return cached ?? Thumbnail(image: nil, state: .unavailable)
        }
    }

    /// 截图前重新核对窗口归属和共享状态，避免关闭窗口或受保护窗口进入兜底路径。
    private func shareableWindowDescription(_ windowNumber: CGWindowID, pid: pid_t) -> [CFString: Any]? {
        var rawNumber = UnsafeRawPointer(bitPattern: UInt(windowNumber))
        let numbers = CFArrayCreate(nil, &rawNumber, 1, nil)
        let descriptions = CGWindowListCreateDescriptionFromArray(numbers) as? [[CFString: Any]]
        guard let description = descriptions?.first,
              (description[kCGWindowNumber] as? NSNumber)?.uint32Value == windowNumber,
              (description[kCGWindowOwnerPID] as? NSNumber)?.int32Value == pid,
              (description[kCGWindowLayer] as? NSNumber)?.intValue == 0,
              let sharing = (description[kCGWindowSharingState] as? NSNumber)?.uint32Value,
              sharing == CGWindowSharingType.readOnly.rawValue || sharing == CGWindowSharingType.readWrite.rawValue else { return nil }
        return description
    }

    /// 台前调度隐藏窗口的代理表面可能返回全透明或单色图片，不能把它当成有效截图。
    nonisolated static func isLikelyBlank(_ image: CGImage) -> Bool {
        let width = min(image.width, 64)
        let height = min(image.height, 64)
        guard width > 0, height > 0 else { return true }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return false }
        var minimumLuma = 255
        var maximumLuma = 0
        var opaquePixels = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Int(pixels[index + 3])
            guard alpha > 8 else { continue }
            opaquePixels += 1
            let luma = (Int(pixels[index]) * 299 + Int(pixels[index + 1]) * 587 + Int(pixels[index + 2]) * 114) / 1000
            minimumLuma = min(minimumLuma, luma)
            maximumLuma = max(maximumLuma, luma)
        }
        guard opaquePixels > width * height / 100 else { return true }
        return maximumLuma - minimumLuma < 6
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

    func logPreviewResult(for application: NSRunningApplication, window: AccessibleWindow? = nil,
                          stage: String, result: String, error: Error? = nil) {
        let failure = error.map { $0 as NSError }
        let bundleID = application.bundleIdentifier ?? "unknown"
        let windowNumber = window?.windowNumber.map { String($0) } ?? "unknown"
        let location = window?.locationLabel ?? (window?.locationSpaceID != nil ? "currentDesktop" : "unknown")
        let domain = failure?.domain ?? "none"
        let code = failure.map { String($0.code) } ?? "none"
        logger.notice("preview app=\(bundleID, privacy: .public) pid=\(application.processIdentifier, privacy: .public) window=\(windowNumber, privacy: .public) location=\(location, privacy: .public) stage=\(stage, privacy: .public) result=\(result, privacy: .public) domain=\(domain, privacy: .public) code=\(code, privacy: .public)")
    }
}
