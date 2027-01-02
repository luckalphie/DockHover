import AppKit
import Combine

/// 菜单栏系统监控：每秒采样 CPU / 内存 / 温度 / 风扇 / 网络，在独立状态栏项用双行布局展示。
/// 点击状态栏项弹出「内存 / 网速」排行面板。
@MainActor
final class SystemMetricsController: NSObject {
    private let preferences: AppPreferences
    private let sampler = SystemMetricsSampler()
    private var smc = SMCSampler()
    private var smcTask: Task<Void, Never>?
    private let traffic = NetworkTrafficTracker()
    private var statusItem: NSStatusItem?
    private var metricsPanel: MetricsPanelController?
    private var timer: Timer?
    private var snapshot = MetricsSnapshot()
    private var isEnabled = false
    private var enabledSink: AnyCancellable?
    private var optionSinks = Set<AnyCancellable>()
    private var sleepObservers: [NSObjectProtocol] = []
    private var isSleeping = false
    /// 采样得知本机是否带风扇；无风扇机型即使开了开关也不显示 FAN 块。
    private var deviceHasFan = true
    var openSettings: (() -> Void)?

    init(preferences: AppPreferences) {
        self.preferences = preferences
    }

    func start() {
        enabledSink = preferences.$metricsEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                Task { @MainActor in self?.setEnabled(enabled) }
            }
        let optionSink = Publishers.CombineLatest4(
            preferences.$metricsShowCPU,
            preferences.$metricsShowMemory,
            preferences.$metricsShowSensor,
            preferences.$metricsShowFan
        )
        .combineLatest(preferences.$metricsShowNetwork)
        .combineLatest(preferences.$metricsMemoryDisplay)
        .dropFirst()
        .sink { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        optionSinks.insert(optionSink)

        let panel = MetricsPanelController(traffic: traffic)
        panel.anchorProvider = { [weak self] in self?.statusItem?.button?.window }
        panel.openSettings = { [weak self] in self?.openSettings?() }
        panel.disableMetrics = { [weak self] in self?.preferences.metricsEnabled = false }
        metricsPanel = panel

        let workspace = NSWorkspace.shared.notificationCenter
        sleepObservers = [
            workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.suspendSampling() }
            },
            workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.resumeSampling() }
            },
        ]
    }

    func stop() {
        metricsPanel?.hide()
        enabledSink?.cancel()
        enabledSink = nil
        optionSinks.removeAll()
        for observer in sleepObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        sleepObservers.removeAll()
        setEnabled(false)
    }

    func refreshLocalization() {
        statusItem?.button?.toolTip = DockHoverLanguage.text("System Monitor")
    }

    // MARK: - Enable / disable

    private func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            installStatusItem()
            sampler.reset()
            traffic.reset()
            guard !isSleeping else { return }
            traffic.pollIfDue(minimumInterval: 0)
            refresh()
            startTimer()
        } else {
            stopSMCSampling()
            metricsPanel?.hide()
            stopTimer()
            removeStatusItem()
            sampler.reset()
            traffic.reset()
            snapshot = MetricsSnapshot()
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    /// 睡眠 / 锁屏期间暂停每秒采样，避免无意义的唤醒；唤醒后重建基线再恢复。
    private func suspendSampling() {
        isSleeping = true
        stopSMCSampling()
        traffic.resetBaseline()
        stopTimer()
    }

    private func resumeSampling() {
        guard isSleeping else { return }
        isSleeping = false
        sampler.reset()
        traffic.resetBaseline()
        if isEnabled {
            refresh()
            startTimer()
        }
    }

    private func tick() {
        guard isEnabled, !isSleeping else { return }
        metricsPanel?.handleTimerTick()
        // 面板关闭时每 30 秒采一次后台流量；面板网速页打开时每秒采样会自然替代它。
        traffic.pollIfDue()
        guard displayOptions.hasAnyMetric else { return }
        refresh()
    }

    private func stopSMCSampling() {
        smcTask?.cancel()
        smcTask = nil
        smc = SMCSampler()
        snapshot.sensorCelsius = nil
        snapshot.fanRPM = nil
    }

    private func refresh() {
        guard isEnabled, !isSleeping else { return }
        let options = displayOptions
        let previous = SMCReading(celsius: snapshot.sensorCelsius, fanRPM: snapshot.fanRPM)
        snapshot = sampler.sample(options: options)
        if options.showSensor || options.showFan {
            snapshot.sensorCelsius = options.showSensor ? previous.celsius : nil
            snapshot.fanRPM = options.showFan ? previous.fanRPM : nil
            if smcTask == nil {
                smcTask = Task { [weak self, smc] in
                    let value = await smc.sample()
                    guard let self, !Task.isCancelled else { return }
                    smcTask = nil
                    guard isEnabled, !isSleeping else { return }
                    let current = displayOptions
                    var changed = false
                    if deviceHasFan != value.hasFan {
                        deviceHasFan = value.hasFan
                        changed = true
                    }
                    if current.showSensor, snapshot.sensorCelsius != value.celsius {
                        snapshot.sensorCelsius = value.celsius
                        changed = true
                    }
                    if current.showFan, snapshot.fanRPM != value.fanRPM {
                        snapshot.fanRPM = value.fanRPM
                        changed = true
                    }
                    if changed { refreshImage() }
                }
            }
        } else if smcTask != nil || previous != SMCReading() {
            stopSMCSampling()
        }
        refreshImage()
    }

    // MARK: - Status item

    private func installStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(toggleMetricsPanel)
        }
        statusItem = item
    }

    private func removeStatusItem() {
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
    }

    private var displayOptions: MetricsDisplayOptions {
        MetricsDisplayOptions(showCPU: preferences.metricsShowCPU,
                              showMemory: preferences.metricsShowMemory,
                              showSensor: preferences.metricsShowSensor,
                              showFan: preferences.metricsShowFan,
                              showNetwork: preferences.metricsShowNetwork,
                              memoryDisplay: preferences.metricsMemoryDisplay)
    }

    private func refreshImage() {
        guard let statusItem else { return }
        guard isEnabled else { return }
        let blocks = MetricsStatusContent.blocks(snapshot: snapshot, options: displayOptions, deviceHasFan: deviceHasFan)
        guard let image = MetricsStatusDrawing.image(for: blocks), let button = statusItem.button else {
            statusItem.isVisible = false
            return
        }
        statusItem.isVisible = true
        button.image = image
        button.imagePosition = .imageOnly
        button.toolTip = DockHoverLanguage.text("System Monitor")
        button.setAccessibilityLabel(DockHoverLanguage.text("System Monitor"))
    }

    // MARK: - Panel

    @objc private func toggleMetricsPanel() {
        metricsPanel?.toggle()
    }
}
