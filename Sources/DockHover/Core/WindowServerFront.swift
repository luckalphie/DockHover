import AppKit
import ApplicationServices
import Darwin

/// 窗口服务层的前置原语：把某个进程的窗口提为前台窗口，并投递「让该窗口成为 key」的合成事件记录。
/// 只负责这一层，不处理等待、重试、桌面切换，也不关心调用方是预览、切换器还是桌面指示器。
enum WindowServerFront {
    private typealias SetFrontProcessWindowFunction = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> CGError
    private typealias PostEventRecordFunction = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> CGError

    /// 用户操作级的窗口前置模式。
    private static let userGeneratedWindowMode: UInt32 = 0x200

    private static let setFrontProcessWindowFunction: SetFrontProcessWindowFunction? = {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let symbol = dlsym(skyLight, "_SLPSSetFrontProcessWithOptions") else { return nil }
        return unsafeBitCast(symbol, to: SetFrontProcessWindowFunction.self)
    }()

    private static let postEventRecordFunction: PostEventRecordFunction? = {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let symbol = dlsym(skyLight, "SLPSPostEventRecordTo") else { return nil }
        return unsafeBitCast(symbol, to: PostEventRecordFunction.self)
    }()

    /// 前置调用的结果，供调用方记录诊断日志。
    struct Outcome {
        /// 进程 PSN 查询状态（0 为成功）。
        let processStatus: OSStatus
        /// `_SLPSSetFrontProcessWithOptions` 的返回值（nil 表示未调用）。
        let frontStatus: CGError?

        var succeeded: Bool { processStatus == noErr && frontStatus == .success }
    }

    /// 请求把 `pid` 的 `windowID` 提为前台窗口；成功时补发合成 key 事件记录。
    static func promote(pid: pid_t, windowID: CGWindowID) -> Outcome {
        var process = ProcessSerialNumber()
        let status = fetchProcessSerialNumber(for: pid, &process)
        guard status == noErr, let setFront = setFrontProcessWindowFunction else {
            return Outcome(processStatus: status, frontStatus: nil)
        }
        let frontStatus = setFront(&process, windowID, userGeneratedWindowMode)
        if frontStatus == .success {
            sendKeyWindowEvents(to: &process, windowID: windowID)
        }
        return Outcome(processStatus: status, frontStatus: frontStatus)
    }

    /// 窗口服务进程接受的「让某窗口成为 key」合成事件记录（固定 0xF8 字节）：
    /// 在窗口外 `(-1, -1)` 处按下再抬起，既触发 AppKit 的 key-window 流程，又不会命中窗口内容。
    private struct KeyWindowEventRecord {
        private var bytes = [UInt8](repeating: 0, count: 0xF8)

        init(windowID: CGWindowID, clickPoint: CGPoint = CGPoint(x: -1, y: -1)) {
            bytes[0x04] = UInt8(bytes.count)
            bytes[0x3A] = 0x10
            var identifier = UInt32(windowID)
            memcpy(&bytes[0x3C], &identifier, MemoryLayout<UInt32>.size)
            var point = clickPoint
            memcpy(&bytes[0x20], &point, MemoryLayout<CGPoint>.size)
        }

        mutating func post(buttonDown: Bool, to process: inout ProcessSerialNumber, using postEventRecord: PostEventRecordFunction) {
            bytes[0x08] = buttonDown ? 0x01 : 0x02
            bytes.withUnsafeMutableBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                _ = postEventRecord(&process, base)
            }
        }
    }

    private static func sendKeyWindowEvents(to process: inout ProcessSerialNumber, windowID: CGWindowID) {
        guard let postEventRecord = postEventRecordFunction else { return }
        var record = KeyWindowEventRecord(windowID: windowID)
        record.post(buttonDown: true, to: &process, using: postEventRecord)
        record.post(buttonDown: false, to: &process, using: postEventRecord)
    }
}

@_silgen_name("GetProcessForPID")
@discardableResult
private func fetchProcessSerialNumber(for pid: pid_t, _ processSerialNumber: UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
