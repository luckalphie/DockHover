import Darwin
import os

/// 进程内只打开一次。函数指针在整个应用生命周期使用，句柄不提前关闭。
final class SystemSymbols: @unchecked Sendable {
    static let skyLight = SystemSymbols("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight")
    static let accessibility = SystemSymbols("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")
    private let handle: UnsafeMutableRawPointer?
    private let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "SystemSymbols")

    private init(_ path: String) {
        handle = dlopen(path, RTLD_LAZY)
    }

    func resolve<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle, let symbol = dlsym(handle, name) else {
            logger.notice("Unavailable system symbol: \(name, privacy: .public)")
            return nil
        }
        return unsafeBitCast(symbol, to: type)
    }
}
