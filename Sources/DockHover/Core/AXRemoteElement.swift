import ApplicationServices
import CoreGraphics
import Foundation

/// 跨 Space 窗口的 AX 元素：`kAXWindowsAttribute` 只列出当前 Space 的窗口，
/// 但 AX 元素的远程 token 不依赖当前 Space。token 为 20 字节：
/// pid（4，小端）+ 0（4）+ 魔法 0x636f636f（4，小端，即字节 6f 63 6f 63）+ AXUIElementID（8，小端）。
/// 按 element id 递增扫描并比对窗口号与元素角色，找到目标窗口的 AXWindow 元素。
enum AXRemoteElement {
    private typealias CreateWithRemoteToken = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    private typealias GetWindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let createWithRemoteToken: CreateWithRemoteToken? = {
        guard let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW),
              let symbol = dlsym(handle, "_AXUIElementCreateWithRemoteToken") else { return nil }
        return unsafeBitCast(symbol, to: CreateWithRemoteToken.self)
    }()

    private static let getWindowID: GetWindowID? = {
        guard let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW),
              let symbol = dlsym(handle, "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(symbol, to: GetWindowID.self)
    }()

    /// AX 元素 id 从 0 递增；窗口类元素通常在数千以内。
    private static let maximumElementID: UInt64 = 16000
    /// 单次扫描的时间上限，避免应用无响应时卡住预览/切换器。
    private static let timeBudget: TimeInterval = 0.35

    /// 为同一进程的多个窗口一次性扫描：找到所有仍缺元素的目标窗口。
    static func windowElements(pid: pid_t, windowIDs: Set<CGWindowID>) -> [CGWindowID: AXUIElement] {
        guard !windowIDs.isEmpty, let createWithRemoteToken, let getWindowID else { return [:] }
        let deadline = Date().addingTimeInterval(timeBudget)
        var remaining = windowIDs
        var found = [CGWindowID: AXUIElement]()
        var tokenBytes = [UInt8](repeating: 0, count: 20)
        var processID = Int32(pid)
        memcpy(&tokenBytes[0], &processID, MemoryLayout<Int32>.size)
        tokenBytes[8] = 0x6f
        tokenBytes[9] = 0x63
        tokenBytes[10] = 0x6f
        tokenBytes[11] = 0x63
        let buffer = NSMutableData(bytes: tokenBytes, length: 20)
        let bytes = buffer.mutableBytes
        var elementID: UInt64 = 0
        while elementID < maximumElementID, !remaining.isEmpty, Date() < deadline {
            var id = elementID
            memcpy(bytes.advanced(by: 12), &id, MemoryLayout<UInt64>.size)
            elementID += 1
            guard let element = createWithRemoteToken(buffer as CFData)?.takeRetainedValue() else { continue }
            var number: CGWindowID = 0
            guard getWindowID(element, &number) == .success, remaining.contains(number) else { continue }
            let role = AccessibilityService.value(element, kAXRoleAttribute as CFString) as? String
            guard role == kAXWindowRole else { continue }
            found[number] = element
            remaining.remove(number)
        }
        return found
    }
}
