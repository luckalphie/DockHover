import ApplicationServices
import CoreGraphics
import Foundation

/// 跨 Space 窗口的 AX 元素：`kAXWindowsAttribute` 只列出当前 Space 的窗口，
/// 但 AX 元素的远程 token 不依赖当前 Space。
/// 按 element id 递增扫描并比对窗口号与元素角色，找到目标窗口的 AXWindow 元素。
enum AXRemoteElement {
    /// 扫描参数，集中管理常量并允许调用方调整。
    struct Configuration: Sendable {
        /// AX 元素 id 从 0 递增；窗口类元素通常在数千以内。
        var maximumElementID: UInt64 = 16_000
        /// 单次扫描的时间上限，避免应用无响应时卡住预览/切换器。
        var timeBudget: TimeInterval = 0.35

        static let `default` = Configuration()
    }

    /// 远程 token 的固定布局：pid（4，小端）+ 0（4）+ 魔数（4，小端）+ AXUIElementID（8，小端）。
    enum TokenLayout {
        static let size = 20
        static let pidOffset = 0
        static let magicOffset = 8
        static let elementIDOffset = 12
        static let magic: UInt32 = 0x636f636f
    }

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

    /// 构造远程 token（纯函数，便于单测字节布局）。
    static func token(pid: pid_t, elementID: UInt64) -> Data {
        var bytes = [UInt8](repeating: 0, count: TokenLayout.size)
        var processID = Int32(pid)
        memcpy(&bytes[TokenLayout.pidOffset], &processID, MemoryLayout<Int32>.size)
        var magic = TokenLayout.magic
        memcpy(&bytes[TokenLayout.magicOffset], &magic, MemoryLayout<UInt32>.size)
        var id = elementID
        memcpy(&bytes[TokenLayout.elementIDOffset], &id, MemoryLayout<UInt64>.size)
        return Data(bytes)
    }

    /// 为同一进程的多个窗口一次性扫描：找到所有仍缺元素的目标窗口。
    /// 扫描放在独立任务上执行，避免阻塞调用方的 actor 或主线程。
    static func windowElements(pid: pid_t, windowIDs: Set<CGWindowID>,
                               configuration: Configuration = .default) async -> [CGWindowID: AXUIElement] {
        guard !windowIDs.isEmpty else { return [:] }
        return await Task.detached(priority: .userInitiated) {
            scan(pid: pid, windowIDs: windowIDs, configuration: configuration)
        }.value
    }

    private static func scan(pid: pid_t, windowIDs: Set<CGWindowID>,
                             configuration: Configuration) -> [CGWindowID: AXUIElement] {
        guard let createWithRemoteToken, let getWindowID else { return [:] }
        let deadline = Date().addingTimeInterval(configuration.timeBudget)
        var remaining = windowIDs
        var found = [CGWindowID: AXUIElement]()
        let tokenBytes = [UInt8](token(pid: pid, elementID: 0))
        let buffer = NSMutableData(bytes: tokenBytes, length: TokenLayout.size)
        let bytes = buffer.mutableBytes
        var elementID: UInt64 = 0
        while elementID < configuration.maximumElementID, !remaining.isEmpty, Date() < deadline {
            var id = elementID
            memcpy(bytes.advanced(by: TokenLayout.elementIDOffset), &id, MemoryLayout<UInt64>.size)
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
