import AppKit
import CoreGraphics
import Darwin
import ScreenCaptureKit
import os

private typealias CGSMainConnectionFunction = @convention(c) () -> UInt32
private typealias CGSCopyManagedDisplaySpacesFunction = @convention(c) (UInt32) -> Unmanaged<CFArray>
private typealias CGSCopyWindowsWithOptionsFunction = @convention(c) (UInt32, Int, CFArray, Int, UnsafeMutablePointer<Int>, UnsafeMutablePointer<Int>) -> Unmanaged<CFArray>
private typealias CGSHWCaptureWindowListFunction = @convention(c) (UInt32, UnsafeMutablePointer<CGWindowID>, UInt32, UInt32) -> Unmanaged<CFArray>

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

    private static let cgsMainConnection = skyLightSymbol("CGSMainConnectionID", as: CGSMainConnectionFunction.self)
    private static let cgsManagedDisplaySpaces = skyLightSymbol("CGSCopyManagedDisplaySpaces", as: CGSCopyManagedDisplaySpacesFunction.self)
    private static let cgsWindowsWithOptions = skyLightSymbol("CGSCopyWindowsWithOptionsAndTags", as: CGSCopyWindowsWithOptionsFunction.self)
    private static let cgsCaptureWindowList = skyLightSymbol("CGSHWCaptureWindowList", as: CGSHWCaptureWindowListFunction.self)

    func loadWindowDescriptors(for pid: pid_t) -> [WindowDescriptor] {
        let list = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { item in
            guard (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (item[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let number = item[kCGWindowNumber as String] as? NSNumber,
                  let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return WindowDescriptor(id: number.intValue,
                                    title: item[kCGWindowName as String] as? String ?? "",
                                    frame: frame,
                                    isOnScreen: item[kCGWindowIsOnscreen as String] as? Bool ?? false,
                                    isSignificant: frame.width >= 60 && frame.height >= 40)
        }
    }

    func loadShareableWindows(for pid: pid_t) async throws -> [SCWindow] {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        try Task.checkCancellation()
        return content.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 }
    }

    /// 枚举所有空间中的窗口；公开 CGWindowList 不保证覆盖其他 Space，这里使用系统空间查询补齐。
    func loadSpaceWindowDescriptors(for pid: pid_t) -> [WindowDescriptor] {
        let windowIDs = allSpaceWindowIDs()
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
            return WindowDescriptor(id: number.intValue,
                                    title: item[kCGWindowName] as? String ?? "",
                                    frame: frame,
                                    isOnScreen: item[kCGWindowIsOnscreen] as? Bool ?? false,
                                    isSignificant: frame.width >= 60 && frame.height >= 40)
        }
    }

    private func allSpaceWindowIDs() -> [CGWindowID] {
        guard let connection = Self.cgsMainConnection?(),
              let copyManagedDisplaySpaces = Self.cgsManagedDisplaySpaces,
              let copyWindows = Self.cgsWindowsWithOptions else { return [] }
        let displays = copyManagedDisplaySpaces(connection).takeRetainedValue() as? [[String: Any]] ?? []
        var windowIDs = Set<CGWindowID>()
        for display in displays {
            for space in display["Spaces"] as? [[String: Any]] ?? [] {
                guard let spaceID = space["id64"] as? UInt64 else { continue }
                var setTags = 0
                var clearTags = 0
                let windows = copyWindows(connection, 0, [spaceID] as CFArray, 7, &setTags, &clearTags)
                    .takeRetainedValue() as? [CGWindowID] ?? []
                windowIDs.formUnion(windows)
            }
        }
        return Array(windowIDs)
    }

    func capture(windowID: CGWindowID) async throws -> CGImage {
        guard let connection = Self.cgsMainConnection?(),
              let captureWindowList = Self.cgsCaptureWindowList else { throw WindowActionError.failed }
        var windowID = windowID
        let options: UInt32 = (1 << 19) | (1 << 8)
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
        configuration.showsCursor = false
        configuration.capturesAudio = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        try Task.checkCancellation()
        return image
    }

    func logFailure(_ error: Error, pid: pid_t) {
        let error = error as NSError
        logger.error("capture failed pid=\(pid, privacy: .public) domain=\(error.domain, privacy: .public) code=\(error.code, privacy: .public)")
    }
}
