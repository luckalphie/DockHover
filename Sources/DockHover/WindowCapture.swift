import AppKit
import ScreenCaptureKit
import os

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
