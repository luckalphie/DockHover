import Darwin
import Foundation
import IOKit

/// 通过 AppleSMC 读取 CPU 温度（Apple Silicon 的 Tp / Te / Ts 温度传感器）。
/// SMC 键名随芯片不同而变化，所以启动时通过 #KEY 枚举实际存在的键，而不是写死型号表。
final class AppleSMCTemperatureReader {
    private static let structureSize = 80
    private static let smcCommand: UInt32 = 2
    private static let readBytesCommand: UInt8 = 5
    private static let readKeyInfoCommand: UInt8 = 9
    private static let readIndexCommand: UInt8 = 8
    private static let keyIndexField = 44
    private static let resultField = 40
    private static let data8Field = 42
    private static let maxKeyCount = 10_000
    private static let keyInfoDataSizeField = 28
    private static let keyInfoDataTypeField = 32
    private static let bytesField = 48

    private var connection: io_connect_t = 0
    private var temperatureKeys: [String] = []

    init() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        let result = IOServiceOpen(service, mach_task_self_, 0, &connection)
        IOObjectRelease(service)
        guard result == KERN_SUCCESS, connection != 0 else {
            connection = 0
            return
        }
        temperatureKeys = enumerateTemperatureKeys()
    }

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    var hasTemperatureSensors: Bool { !temperatureKeys.isEmpty }

    /// 取所有 CPU 温度传感器读数的平均值（摄氏度）；读取失败返回 nil。
    func readCPUTemperature() -> Double? {
        guard connection != 0, !temperatureKeys.isEmpty else { return nil }
        let values = temperatureKeys.compactMap { readFloat($0) }.filter { $0 > 0 && $0 < 130 }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    /// CPU 温度传感器的 SMC 键名前缀；GPU 的 Tg*、环境温度等不参与 CPU 平均温度。
    static func isCPUTemperatureKey(_ key: String) -> Bool {
        key.count == 4 && (key.hasPrefix("Tp") || key.hasPrefix("Te") || key.hasPrefix("Ts"))
    }

    // MARK: - SMC 协议

    private func enumerateTemperatureKeys() -> [String] {
        guard let count = readKeyCount(), count > 0, count <= Self.maxKeyCount else { return [] }
        var keys: [String] = []
        for index in 0..<count {
            var input = [UInt8](repeating: 0, count: Self.structureSize)
            input[Self.data8Field] = Self.readIndexCommand
            putU32(&input, Self.keyIndexField, UInt32(index))
            guard let output = call(&input) else { continue }
            let value = getU32(output, 0)
            guard value != 0 else { continue }
            let key = Self.string(fromFourCC: value)
            guard Self.isCPUTemperatureKey(key) else { continue }
            keys.append(key)
        }
        return keys
    }

    private func readKeyCount() -> Int? {
        var input = [UInt8](repeating: 0, count: Self.structureSize)
        putU32(&input, 0, Self.fourCC("#KEY"))
        input[Self.data8Field] = Self.readKeyInfoCommand
        guard let info = call(&input) else { return nil }
        let size = getU32(info, Self.keyInfoDataSizeField)
        guard size == 4 else { return nil }
        putU32(&input, Self.keyInfoDataSizeField, size)
        input[Self.data8Field] = Self.readBytesCommand
        guard let output = call(&input) else { return nil }
        guard Self.bytesField + 4 <= output.count else { return nil }
        let raw = UInt32(output[Self.bytesField]) << 24
            | UInt32(output[Self.bytesField + 1]) << 16
            | UInt32(output[Self.bytesField + 2]) << 8
            | UInt32(output[Self.bytesField + 3])
        return Int(raw)
    }

    private func readFloat(_ key: String) -> Double? {
        var input = [UInt8](repeating: 0, count: Self.structureSize)
        putU32(&input, 0, Self.fourCC(key))
        input[Self.data8Field] = Self.readKeyInfoCommand
        guard let info = call(&input) else { return nil }
        let size = getU32(info, Self.keyInfoDataSizeField)
        let dataType = getU32(info, Self.keyInfoDataTypeField)
        guard size == 4, Self.string(fromFourCC: dataType) == "flt " else { return nil }
        putU32(&input, Self.keyInfoDataSizeField, size)
        input[Self.data8Field] = Self.readBytesCommand
        guard let output = call(&input) else { return nil }
        guard Self.bytesField + 4 <= output.count else { return nil }
        var value: Float = 0
        withUnsafeMutableBytes(of: &value) { buffer in
            for offset in 0..<4 { buffer[offset] = output[Self.bytesField + offset] }
        }
        return Double(value)
    }

    private func call(_ input: inout [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: Self.structureSize)
        var outputSize = Self.structureSize
        let result = IOConnectCallStructMethod(connection, Self.smcCommand, &input, input.count, &output, &outputSize)
        guard result == KERN_SUCCESS, outputSize >= Self.structureSize, output[Self.resultField] == 0 else {
            return nil
        }
        return output
    }

    private static func fourCC(_ key: String) -> UInt32 {
        var value: UInt32 = 0
        for byte in key.utf8.prefix(4) { value = (value << 8) | UInt32(byte) }
        return value
    }

    private static func string(fromFourCC value: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF),
        ]
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }

    private func putU32(_ buffer: inout [UInt8], _ offset: Int, _ value: UInt32) {
        buffer[offset] = UInt8(value & 0xFF)
        buffer[offset + 1] = UInt8((value >> 8) & 0xFF)
        buffer[offset + 2] = UInt8((value >> 16) & 0xFF)
        buffer[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    private func getU32(_ buffer: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 4 <= buffer.count else { return 0 }
        return UInt32(buffer[offset])
            | UInt32(buffer[offset + 1]) << 8
            | UInt32(buffer[offset + 2]) << 16
            | UInt32(buffer[offset + 3]) << 24
    }
}
