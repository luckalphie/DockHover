import AppKit
import Combine
import SwiftUI

enum MetricsPanelTab: String, CaseIterable, Sendable {
    case memory
    case network
}

final class MetricsPanel: NSPanel {
    var escapePressed: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { escapePressed?() }
}

enum MetricsPanelLayout {
    static let width: CGFloat = 360
    /// 系统监控排行面板高度；比原来增加约 1/4，可显示更多排行行。
    static let height: CGFloat = 525
    /// 占比条最多占整行宽度的比例，给右侧数值留白。
    static let memoryBarMaximumFraction: CGFloat = 0.7
    static let trafficBarMaximumFraction: CGFloat = 0.7

    /// 内存行的占比背景宽度：以列表最大值为 100%，按比例缩放（最高占 70% 行宽）。
    static func memoryBarWidth(availableWidth: CGFloat, bytes: UInt64, maxBytes: UInt64) -> CGFloat {
        barWidth(availableWidth: availableWidth, bytes: bytes, maxBytes: maxBytes,
                 maximumFraction: memoryBarMaximumFraction)
    }

    /// 网速行的近 1 小时累计流量背景宽度：以列表最大值为 100%，按比例缩放（最高占 70% 行宽）。
    static func trafficBarWidth(availableWidth: CGFloat, bytes: UInt64, maxBytes: UInt64) -> CGFloat {
        barWidth(availableWidth: availableWidth, bytes: bytes, maxBytes: maxBytes,
                 maximumFraction: trafficBarMaximumFraction)
    }

    private static func barWidth(availableWidth: CGFloat, bytes: UInt64, maxBytes: UInt64,
                                 maximumFraction: CGFloat) -> CGFloat {
        guard maxBytes > 0 else { return 0 }
        let fraction = min(1, Double(bytes) / Double(maxBytes))
        return availableWidth * maximumFraction * CGFloat(fraction)
    }
}

/// 系统监控下拉面板：内存 / 网速两个标签页的排行列表。
@MainActor
final class MetricsPanelController: NSObject, ObservableObject, NSWindowDelegate {
    @Published var selectedTab: MetricsPanelTab = .memory {
        didSet {
            guard oldValue != selectedTab, panel?.isVisible == true else { return }
            switch selectedTab {
            case .memory:
                lastMemoryRefresh = ProcessInfo.processInfo.systemUptime
                refreshMemory()
            case .network:
                beginNetworkSampling()
            }
        }
    }
    @Published private(set) var memoryRows: [AppMemoryUsage] = []
    @Published private(set) var networkRows: [AppNetworkUsage] = []
    @Published private(set) var memoryPercent: Double?
    @Published private(set) var hasNetworkSample = false
    /// 各 App 最近 1 小时的累计网络流量，键与网速行 id 一致。
    @Published private(set) var networkTrafficTotals: [String: UInt64] = [:]

    private let resourceSampler = AppResourceSampler()
    private let traffic: NetworkTrafficTracker
    private var panel: MetricsPanel?
    private var timer: Timer?
    private var lastMemoryRefresh: TimeInterval = 0
    /// 最近一次隐藏时刻：点击面板时先触发 resign-key 隐藏，避免紧接着又被 toggle 重新打开。
    private var lastHiddenAt = Date.distantPast

    /// 状态栏按钮的窗口；用于把面板定位在菜单栏项下方。
    var anchorProvider: (() -> NSWindow?)?
    var openSettings: (() -> Void)?
    var disableMetrics: (() -> Void)?

    init(traffic: NetworkTrafficTracker) {
        self.traffic = traffic
        super.init()
    }

    func toggle() {
        if panel?.isVisible == true {
            hide()
        } else if Date().timeIntervalSince(lastHiddenAt) > 0.25 {
            show()
        }
    }

    func show() {
        selectedTab = .memory
        refreshMemory()
        lastMemoryRefresh = ProcessInfo.processInfo.systemUptime
        let panel = ensurePanel()
        startTimer()
        positionPanel(panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        lastHiddenAt = Date()
        timer?.invalidate()
        timer = nil
        lastMemoryRefresh = 0
        panel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    // MARK: - Row actions

    /// 在访达中定位并选中该 App 包。
    func revealInFinder(bundlePath: String) {
        guard FileManager.default.fileExists(atPath: bundlePath) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: bundlePath)])
    }

    /// 退出该 App 对应的所有运行中实例；正常终止，若存在未保存文档由系统弹窗确认。
    func quitApp(bundlePath: String) {
        let target = URL(fileURLWithPath: bundlePath).standardizedFileURL.path
        let running = NSWorkspace.shared.runningApplications.filter { app in
            guard let path = app.bundleURL?.standardizedFileURL.path else { return false }
            return path == target
        }
        for app in running {
            if app.processIdentifier == getpid() {
                NSApp.terminate(nil)
            } else {
                app.terminate()
            }
        }
    }

    private func ensurePanel() -> MetricsPanel {
        if let panel { return panel }
        let panel = MetricsPanel(contentRect: CGRect(x: 0, y: 0, width: MetricsPanelLayout.width,
                                                      height: MetricsPanelLayout.height),
                                 styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.title = DockHoverLanguage.text("System Monitor")
        panel.identifier = NSUserInterfaceItemIdentifier("DockHoverSystemMetricsPanel")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        // 关闭 NSPanel 默认的「工具窗口」出现动画，弹出时直接显示、不缩放跳动。
        panel.animationBehavior = .none
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.delegate = self
        panel.escapePressed = { [weak self] in self?.hide() }
        let host = NSHostingView(rootView: MetricsPanelView(controller: self))
        host.frame = NSRect(x: 0, y: 0, width: MetricsPanelLayout.width, height: MetricsPanelLayout.height)
        panel.contentView = host
        self.panel = panel
        return panel
    }

    private func positionPanel(_ panel: NSPanel) {
        let size = panel.frame.size
        var origin = CGPoint(x: (NSScreen.main?.frame.midX ?? 0) - size.width / 2,
                             y: (NSScreen.main?.frame.midY ?? 0) - size.height / 2)
        let anchor = anchorProvider?()
        if let anchor {
            origin = CGPoint(x: anchor.frame.midX - size.width / 2,
                             y: anchor.frame.minY - size.height - 6)
        }
        if let screen = anchor?.screen ?? NSScreen.main {
            let margin: CGFloat = 8
            origin.x = max(screen.visibleFrame.minX + margin, min(origin.x, screen.visibleFrame.maxX - size.width - margin))
            origin.y = max(screen.visibleFrame.minY + margin, min(origin.y, screen.visibleFrame.maxY - size.height - margin))
        }
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        guard panel?.isVisible == true else { return }
        if selectedTab == .memory {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastMemoryRefresh >= 2 {
                lastMemoryRefresh = now
                refreshMemory()
            }
        } else {
            pollNetwork()
        }
    }

    private func refreshMemory() {
        memoryRows = resourceSampler.sampleMemory()
        memoryPercent = SystemMetricsSampler.memoryInfo().flatMap { MetricsMath.percent(used: $0.used, total: $0.total) }
    }

    private func applyNetworkRates(_ rates: [pid_t: (upload: Double, download: Double)]) {
        let current = resourceSampler.networkUsage(from: rates)
        networkRows = AppNetworkRanking.merged(previous: networkRows, current: current)
        hasNetworkSample = true
        networkTrafficTotals = traffic.totals()
    }

    /// 切到网速页时立即刷新一次：有后台基线时马上出速率，否则先建立基线，下一次 1 秒轮询出速率。
    private func beginNetworkSampling() {
        networkTrafficTotals = traffic.totals()
        if let rates = traffic.poll() {
            applyNetworkRates(rates)
        }
    }

    private func pollNetwork() {
        if let rates = traffic.poll() {
            applyNetworkRates(rates)
        } else {
            networkTrafficTotals = traffic.totals()
        }
    }

}
