import AppKit
import CoreGraphics
import Darwin
import ScreenCaptureKit
import os

private typealias CGSMainConnectionFunction = @convention(c) () -> UInt32
private typealias CGSHWCaptureWindowListFunction = @convention(c) (UInt32, UnsafeMutablePointer<CGWindowID>, UInt32, UInt32) -> Unmanaged<CFArray>?
private typealias SLSWindowQueryWindowsFunction = @convention(c) (UInt32, CFArray, Int32) -> Unmanaged<CFTypeRef>?
private typealias SLSWindowQueryResultCopyWindowsFunction = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
private typealias SLSWindowIteratorAdvanceFunction = @convention(c) (CFTypeRef) -> Bool
private typealias SLSWindowIteratorGetWindowIDFunction = @convention(c) (CFTypeRef) -> CGWindowID
private typealias SLSWindowIteratorGetAttributesFunction = @convention(c) (CFTypeRef) -> UInt64
private typealias SLSWindowIteratorGetTagsFunction = @convention(c) (CFTypeRef) -> UInt64
private typealias SLSWindowIteratorGetParentIDFunction = @convention(c) (CFTypeRef) -> CGWindowID
private typealias SLSWindowIteratorGetAlphaFunction = @convention(c) (CFTypeRef) -> Float
private let stageManagerSurfaceTags: UInt64 = 0x3 << 56
private let legacyStageManagerSurfaceTag: UInt64 = 1 << 60

enum ThumbnailState: Equatable {
    case loading, ready, corrected, cached, minimized, unavailable, protected, permissionRequired

    var label: String {
        switch self {
        case .loading: return DockHoverLanguage.text("Loading preview")
        case .ready, .corrected: return ""
        case .cached: return DockHoverLanguage.text("Last preview")
        case .minimized: return DockHoverLanguage.text("Window minimized")
        case .unavailable: return DockHoverLanguage.text("Preview unavailable")
        case .protected: return DockHoverLanguage.text("Window protected from capture")
        case .permissionRequired: return DockHoverLanguage.text("Screen Recording permission required")
        }
    }
}

struct Thumbnail {
    let image: CGImage?
    let state: ThumbnailState
    enum Failure { case blank, temporary }
    var failure: Failure?
    // 采集开始时间作为单调版本，避免异步返回覆盖之后的交互。
    var captureStartedAt: TimeInterval?
}

/// 统一封装 `CGWindowListCreateDescriptionFromArray`，避免多处手写 `CFArrayCreate` 指针转换。
enum WindowServerDescriptions {
    static func indexed(_ numbers: [CGWindowID], query: ([CGWindowID]) -> [[CFString: Any]]? = query) -> [CGWindowID: [CFString: Any]]? {
        let ids = Set(numbers).subtracting([0])
        guard !ids.isEmpty else { return [:] }
        guard let rows = query(Array(ids)) else { return nil }
        var result: [CGWindowID: [CFString: Any]] = [:]
        for row in rows {
            guard let id = (row[kCGWindowNumber] as? NSNumber)?.uint32Value, ids.contains(id) else { return nil }
            result[id] = row
        }
        return result
    }

    static func query(_ windowIDs: [CGWindowID]) -> [[CFString: Any]]? {
        guard !windowIDs.isEmpty else { return [] }
        let ids = windowIDs.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        let array = ids.withUnsafeBufferPointer {
            CFArrayCreate(nil, UnsafeMutablePointer(mutating: $0.baseAddress), $0.count, nil)
        }
        return CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]]
    }
}

/// 抓图前核对窗口归属和共享状态：关闭/换进程的窗口不可用，`kCGWindowSharingNone` 的受保护窗口单独返回。
enum WindowSharingCheck {
    case shareable([CFString: Any])
    case protectedWindow
    case unavailable

    static func check(windowNumber: CGWindowID, pid: pid_t) -> WindowSharingCheck {
        check(description: WindowServerDescriptions.query([windowNumber])?.first, windowNumber: windowNumber, pid: pid)
    }

    static func check(description: [CFString: Any]?, windowNumber: CGWindowID, pid: pid_t) -> WindowSharingCheck {
        guard let description,
              (description[kCGWindowNumber] as? NSNumber)?.uint32Value == windowNumber,
              (description[kCGWindowOwnerPID] as? NSNumber)?.int32Value == pid,
              (description[kCGWindowLayer] as? NSNumber)?.intValue == 0,
              let sharing = (description[kCGWindowSharingState] as? NSNumber)?.uint32Value else { return .unavailable }
        switch sharing {
        case CGWindowSharingType.none.rawValue:
            return .protectedWindow
        case CGWindowSharingType.readOnly.rawValue, CGWindowSharingType.readWrite.rawValue:
            return .shareable(description)
        default:
            return .unavailable
        }
    }
}

final class WindowCapture: Sendable {
    let coordinator = ThumbnailCaptureCoordinator()
    private let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "Capture")
    private let perspective = StageManagerPerspective()
    private static let thumbnailBounds = CGSize(width: 720, height: 480)

    private static let cgsMainConnection = SystemSymbols.skyLight.resolve("CGSMainConnectionID", as: CGSMainConnectionFunction.self)
    private static let cgsCaptureWindowList = SystemSymbols.skyLight.resolve("CGSHWCaptureWindowList", as: CGSHWCaptureWindowListFunction.self)
    private static let slsQueryWindows = SystemSymbols.skyLight.resolve("SLSWindowQueryWindows", as: SLSWindowQueryWindowsFunction.self)
    private static let slsCopyWindows = SystemSymbols.skyLight.resolve("SLSWindowQueryResultCopyWindows", as: SLSWindowQueryResultCopyWindowsFunction.self)
    private static let slsAdvance = SystemSymbols.skyLight.resolve("SLSWindowIteratorAdvance", as: SLSWindowIteratorAdvanceFunction.self)
    private static let slsWindowID = SystemSymbols.skyLight.resolve("SLSWindowIteratorGetWindowID", as: SLSWindowIteratorGetWindowIDFunction.self)
    private static let slsAttributes = SystemSymbols.skyLight.resolve("SLSWindowIteratorGetAttributes", as: SLSWindowIteratorGetAttributesFunction.self)
    private static let slsTags = SystemSymbols.skyLight.resolve("SLSWindowIteratorGetTags", as: SLSWindowIteratorGetTagsFunction.self)
    private static let slsParentID = SystemSymbols.skyLight.resolve("SLSWindowIteratorGetParentID", as: SLSWindowIteratorGetParentIDFunction.self)
    private static let slsAlpha = SystemSymbols.skyLight.resolve("SLSWindowIteratorGetAlpha", as: SLSWindowIteratorGetAlphaFunction.self)

    @MainActor
    func loadShareableWindows(for pid: pid_t) async throws -> [SCWindow] {
        try await loadShareableWindows(for: Set([pid]))
    }

    @MainActor
    func loadShareableWindows(for pids: Set<pid_t>) async throws -> [SCWindow] {
        guard !pids.isEmpty else { return [] }
        try Task.checkCancellation()
        let windows = try await coordinator.loadShareableWindows {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            return content.windows
        }
        try Task.checkCancellation()
        let matching = windows.filter {
            guard let pid = $0.owningApplication?.processID else { return false }
            return pids.contains(pid) && $0.windowLayer == 0
        }
        let presented = presentedWindowIDs(matching.map(\.windowID))
        return matching.filter { presented.contains($0.windowID) }
    }

    /// 枚举所有显示器与桌面中的窗口，并按 Dock 所在显示器计算位置标签。
    func loadSpaceWindowDescriptors(for pid: pid_t, targetDisplayID: String?) -> [WindowDescriptor] {
        allSpaceWindowDescriptors(targetDisplayID: targetDisplayID, pid: pid)
    }

    /// 所有应用的已呈现窗口；`pid` 为 nil 时不按进程过滤，供切换器补齐 AX 看不到的其他桌面窗口。
    /// 复用与预览完全一致的 SkyLight 成员关系和 presented 判定，筛选规则不变。
    func allSpaceWindowDescriptors(targetDisplayID: String?, pid: pid_t? = nil, snapshot: DesktopSnapshot = .read()) -> [WindowDescriptor] {
        let windowIDs = presentedWindowIDs(Array(snapshot.memberships.keys)).sorted()
        guard !windowIDs.isEmpty else { return [] }
        let descriptions = WindowServerDescriptions.query(windowIDs) ?? []

        return descriptions.compactMap { item in
            let ownerPID = (item[kCGWindowOwnerPID] as? NSNumber)?.int32Value
            if let pid, ownerPID != pid { return nil }
            guard ownerPID != nil,
                  (item[kCGWindowLayer] as? NSNumber)?.intValue == 0,
                  let number = item[kCGWindowNumber] as? NSNumber,
                  let bounds = item[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            let windowID = CGWindowID(number.uint32Value)
            let target = snapshot.target(for: windowID, displayID: targetDisplayID)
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

        guard let query = queryWindows(connection, windowIDs as CFArray, 1)?.takeRetainedValue(),
              let iterator = copyWindows(query)?.takeRetainedValue() else { return Set(windowIDs) }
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

    @MainActor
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
        try Task.checkCancellation()
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        try Task.checkCancellation()
        return image
    }

    @MainActor
    func capturePreview(_ window: AccessibleWindow, source: SCWindow?, cached: Thumbnail?,
                        catalog: WindowCatalog, application: NSRunningApplication) async -> Thumbnail {
        let unavailable = Thumbnail(image: nil, state: .unavailable)
        let permissionRequired = Thumbnail(image: nil, state: .permissionRequired)
        guard let windowNumber = window.windowNumber else { return unavailable }
        guard !Task.isCancelled, CGPreflightScreenCaptureAccess() else { return permissionRequired }
        if let source {
            do {
                let raw = try await capture(source)
                if let result = await prepareCapture(raw, frame: source.frame, cached: cached,
                                                     window: window, application: application) {
                    return result
                }
                logPreviewResult(for: application, window: window, stage: "screenCaptureKit", result: "blankRetrySkyLight")
            } catch {
                guard !Task.isCancelled else { return unavailable }
                let failure = error as NSError
                let streamError = failure.domain == SCStreamErrorDomain
                if (streamError && failure.code == SCStreamError.Code.userDeclined.rawValue) || !CGPreflightScreenCaptureAccess() {
                    logPreviewResult(for: application, window: window, stage: "screenCaptureKit", result: "permissionRequired", error: error)
                    return permissionRequired
                }
                let retry = streamError && failure.code == SCStreamError.Code.internalError.rawValue
                logPreviewResult(for: application, window: window, stage: "screenCaptureKit",
                                 result: retry ? "retrySkyLight" : (cached == nil ? "unavailable" : "cached"), error: error)
                guard retry else { return unavailable }
            }
        }
        return await captureFallback(window, number: windowNumber, retry: source != nil,
                                     cached: cached, catalog: catalog, application: application)
    }

    // SCWindow 留在主执行器，像素检查和图像校正只接收独立图像和几何快照。
    @concurrent
    private func prepareCapture(_ raw: CGImage, frame: CGRect, cached: Thumbnail?,
                                window: AccessibleWindow, application: NSRunningApplication) async -> Thumbnail? {
        guard !Self.isLikelyBlank(raw) else { return nil }
        return await makePreviewThumbnail(raw, capturedFrame: frame, cached: cached,
                                          window: window, application: application)
    }

    // SkyLight 同步截屏和缩放留在主线程之外。
    @concurrent
    private func captureFallback(_ window: AccessibleWindow, number windowNumber: CGWindowID, retry: Bool,
                                 cached: Thumbnail?, catalog: WindowCatalog, application: NSRunningApplication) async -> Thumbnail {
        let unavailable = Thumbnail(image: nil, state: .unavailable)
        let permissionRequired = Thumbnail(image: nil, state: .permissionRequired)
        if window.element != nil, !(await catalog.confirmsCaptureWindow(window, number: windowNumber)) {
            return unavailable
        }
        guard !Task.isCancelled, !application.isTerminated else { return unavailable }
        guard CGPreflightScreenCaptureAccess() else {
            logPreviewResult(for: application, window: window, stage: "skyLight", result: "permissionRequired")
            return permissionRequired
        }
        let check = WindowSharingCheck.check(windowNumber: windowNumber, pid: application.processIdentifier)
        guard case .shareable(let description) = check else {
            if case .protectedWindow = check {
                logPreviewResult(for: application, window: window, stage: "skyLight", result: "protected")
                return Thumbnail(image: nil, state: .protected)
            }
            logPreviewResult(for: application, window: window, stage: "skyLight", result: "windowUnavailable")
            return unavailable
        }
        do {
            let raw = try capture(windowID: windowNumber)
            if Self.isLikelyBlank(raw) {
                logPreviewResult(for: application, window: window, stage: "skyLight", result: "blank")
                return Thumbnail(image: nil, state: .unavailable, failure: .blank)
            }
            let frame = (description[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
            let thumbnail = await makePreviewThumbnail(raw, capturedFrame: frame, cached: cached, window: window, application: application)
            if !Task.isCancelled, retry {
                let result = thumbnail.image == nil ? "unavailable" : "recovered"
                logPreviewResult(for: application, window: window, stage: "skyLight", result: result)
            }
            return thumbnail
        } catch {
            logPreviewResult(for: application, window: window, stage: "skyLight",
                             result: cached == nil ? "unavailable" : "cached", error: error)
            return unavailable
        }
    }

    private func makePreviewThumbnail(_ raw: CGImage, capturedFrame: CGRect?, cached: Thumbnail?,
                                      window: AccessibleWindow, application: NSRunningApplication) async -> Thumbnail {
        let prepared = await prepareThumbnail(raw, capturedFrame: capturedFrame, accessibilityFrame: window.frame)
        let thumbnail = Self.preferredThumbnail(prepared, cached: cached)
        if thumbnail.state == .cached || thumbnail.state == .unavailable {
            logPreviewResult(for: application, window: window, stage: "perspective",
                             result: thumbnail.state == .cached ? "cached" : "unavailable")
        }
        return thumbnail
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
