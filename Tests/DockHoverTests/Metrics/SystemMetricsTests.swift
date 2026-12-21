import Testing
import Foundation
import AppKit
@testable import DockHover

@Suite("系统监控")
struct SystemMetricsTests {
    @Test("CPU 占用率按两次采样的时间片差计算")
    func cpuPercent() {
        let previous = CPULoadTicks(user: 100, system: 100, nice: 0, idle: 800)
        let current = CPULoadTicks(user: 120, system: 110, nice: 0, idle: 870)
        let percent = MetricsMath.cpuPercent(previous: previous, current: current)
        #expect(percent != nil && abs(percent! - 30) < 0.001)
        #expect(MetricsMath.cpuPercent(previous: nil, current: current) == nil)
        #expect(MetricsMath.cpuPercent(previous: current, current: current) == nil)
        #expect(MetricsMath.cpuPercent(previous: current, current: previous) == nil)
    }

    @Test("内存百分比与采样速率")
    func memoryAndRate() {
        #expect(MetricsMath.percent(used: 6, total: 8) == 75)
        #expect(MetricsMath.percent(used: 1, total: 0) == nil)
        #expect(MetricsMath.bytesPerSecond(previous: 1000, current: 3048, elapsed: 1) == 2048)
        #expect(MetricsMath.bytesPerSecond(previous: 1000, current: 3048, elapsed: 2) == 1024)
        #expect(MetricsMath.bytesPerSecond(previous: 1000, current: 900, elapsed: 1) == nil)
        #expect(MetricsMath.bytesPerSecond(previous: 1000, current: 2048, elapsed: 0) == nil)
    }

    @Test("指标数值格式")
    func formatting() {
        #expect(MetricsFormat.percent(24.4) == "24%")
        #expect(MetricsFormat.celsius(44.2) == "44°C")
        #expect(MetricsFormat.bytesPerSecond(0) == "0 B/s")
        #expect(MetricsFormat.bytesPerSecond(15.4 * 1024) == "15.4 K/s")
        #expect(MetricsFormat.bytesPerSecond(1024 * 1024) == "1.0 M/s")
        #expect(MetricsFormat.memoryValue(used: 6 * 1024 * 1024 * 1024, total: 8 * 1024 * 1024 * 1024,
                                          display: .percent) == "75%")
        #expect(MetricsFormat.memoryValue(used: 6 * 1024 * 1024 * 1024, total: 8 * 1024 * 1024 * 1024,
                                          display: .usedTotal) == "6.0/8 GB")
    }

    @Test("菜单栏指标块遵循显示开关与双行结构")
    func statusBlocks() {
        var snapshot = MetricsSnapshot()
        snapshot.cpuPercent = 24
        snapshot.memoryUsedBytes = 6 * 1024 * 1024 * 1024
        snapshot.memoryTotalBytes = 8 * 1024 * 1024 * 1024
        snapshot.sensorCelsius = 44
        snapshot.uploadBytesPerSecond = 15.4 * 1024
        snapshot.downloadBytesPerSecond = 11.3 * 1024

        let blocks = MetricsStatusContent.blocks(snapshot: snapshot, options: MetricsDisplayOptions())
        #expect(blocks.map(\.bottom) == ["CPU", "MEM", "SEN", "↓ " + MetricsFormat.bytesPerSecondPadded(11.3 * 1024)])
        #expect(blocks.map(\.top) == ["24%", "75%", "44°C", "↑ " + MetricsFormat.bytesPerSecondPadded(15.4 * 1024)])

        var options = MetricsDisplayOptions()
        options.showCPU = false
        options.showSensor = false
        options.memoryDisplay = .usedTotal
        let filtered = MetricsStatusContent.blocks(snapshot: snapshot, options: options)
        #expect(filtered.count == 2)
        #expect(filtered[0].top == "6.0/8 GB")
        #expect(filtered[0].bottom == "MEM")
        #expect(filtered[1].bottom == "↓ " + MetricsFormat.bytesPerSecondPadded(11.3 * 1024))

        options.showMemory = false
        options.showNetwork = false
        #expect(MetricsStatusContent.blocks(snapshot: snapshot, options: options).isEmpty)
    }

    @Test("指标缺失时显示占位符")
    func missingValues() {
        let snapshot = MetricsSnapshot()
        let blocks = MetricsStatusContent.blocks(snapshot: snapshot, options: MetricsDisplayOptions())
        #expect(blocks.map(\.top) == ["—", "—", "—", "↑ —"])
        #expect(blocks[3].bottom == "↓ —")
    }

    @Test("温度只认同 CPU 温度传感器键，不含 GPU 与其他传感器")
    func temperatureKeyFilter() {
        #expect(AppleSMCTemperatureReader.isCPUTemperatureKey("Tp00"))
        #expect(AppleSMCTemperatureReader.isCPUTemperatureKey("Te04"))
        #expect(AppleSMCTemperatureReader.isCPUTemperatureKey("Ts00"))
        #expect(!AppleSMCTemperatureReader.isCPUTemperatureKey("Tg04"))
        #expect(!AppleSMCTemperatureReader.isCPUTemperatureKey("TAOL"))
        #expect(!AppleSMCTemperatureReader.isCPUTemperatureKey("TC0P"))
        #expect(!AppleSMCTemperatureReader.isCPUTemperatureKey("Tp0"))
        #expect(!AppleSMCTemperatureReader.isCPUTemperatureKey(""))
    }

    @MainActor
    @Test("系统监控默认关闭、指标默认开启、内存默认百分比")
    func preferenceDefaultsAndPersistence() {
        let suite = "DockHoverMetricsPrefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let preferences = AppPreferences(defaults: defaults)
        #expect(preferences.metricsEnabled == false)
        #expect(preferences.metricsShowCPU == true)
        #expect(preferences.metricsShowMemory == true)
        #expect(preferences.metricsShowSensor == true)
        #expect(preferences.metricsShowNetwork == true)
        #expect(preferences.metricsMemoryDisplay == .percent)

        preferences.metricsEnabled = true
        preferences.metricsShowCPU = false
        preferences.metricsMemoryDisplay = .usedTotal
        let reloaded = AppPreferences(defaults: defaults)
        #expect(reloaded.metricsEnabled == true)
        #expect(reloaded.metricsShowCPU == false)
        #expect(reloaded.metricsMemoryDisplay == .usedTotal)

        defaults.removePersistentDomain(forName: suite)
    }

    @MainActor
    @Test("菜单栏指标图像在无块时为空，有块时为模板图")
    func statusImage() {
        let snapshot = MetricsSnapshot(cpuPercent: 24, memoryPercent: 75, memoryUsedBytes: 6 * 1024 * 1024 * 1024,
                                       memoryTotalBytes: 8 * 1024 * 1024 * 1024, sensorCelsius: 44,
                                       uploadBytesPerSecond: 15.4 * 1024, downloadBytesPerSecond: 11.3 * 1024)
        let blocks = MetricsStatusContent.blocks(snapshot: snapshot, options: MetricsDisplayOptions())
        let image = MetricsStatusDrawing.image(for: blocks)
        #expect(image != nil)
        #expect(image?.isTemplate == true)
        #expect((image?.size.height ?? 0) > 0)
        #expect(MetricsStatusDrawing.image(for: []) == nil)
    }

    @MainActor
    @Test("网速块上下同字号且宽度不随数字位数变化")
    func networkBlockFixedWidth() {
        func blocks(up: Double, down: Double) -> [MetricsStatusBlock] {
            let snapshot = MetricsSnapshot(uploadBytesPerSecond: up, downloadBytesPerSecond: down)
            var options = MetricsDisplayOptions()
            options.showCPU = false
            options.showMemory = false
            options.showSensor = false
            return MetricsStatusContent.blocks(snapshot: snapshot, options: options)
        }
        #expect(blocks(up: 9.0 * 1024, down: 86.9 * 1024)[0].isNetwork)
        let narrow = MetricsStatusDrawing.image(for: blocks(up: 9.0 * 1024, down: 86.9 * 1024))
        let wide = MetricsStatusDrawing.image(for: blocks(up: 999.9 * 1024, down: 1023.9 * 1024))
        #expect(narrow?.size.width == wide?.size.width)
        #expect(narrow?.size.height == wide?.size.height)
    }

    @Test("网速块数字按固定 6 字符宽度补齐，块宽不随位数变化")
    func networkPaddedFormatting() {
        #expect(MetricsFormat.bytesPerSecondPadded(9.0 * 1024).count == 10)
        #expect(MetricsFormat.bytesPerSecondPadded(1023.9 * 1024).count == 10)
        #expect(MetricsFormat.bytesPerSecondPadded(9.0 * 1024).hasPrefix(" "))
    }

    @Test("内存行占比背景宽度按占比缩放，最高占 70% 行宽")
    func memoryBarWidth() {
        #expect(abs(MetricsPanelLayout.memoryBarWidth(availableWidth: 300, bytes: 100, maxBytes: 100) - 210) < 0.001)
        #expect(abs(MetricsPanelLayout.memoryBarWidth(availableWidth: 300, bytes: 50, maxBytes: 100) - 105) < 0.001)
        #expect(MetricsPanelLayout.memoryBarWidth(availableWidth: 300, bytes: 50, maxBytes: 0) == 0)
        #expect(MetricsPanelLayout.memoryBarWidth(availableWidth: 300, bytes: 200, maxBytes: 100) <= 210)
    }
}
