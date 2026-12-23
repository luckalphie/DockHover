import AppKit
import SwiftUI

/// 系统监控下拉面板：顶部「内存 / 网速」标签页，下面是按 App 汇总的排行列表。
struct MetricsPanelView: View {
    @ObservedObject var controller: MetricsPanelController
    @State private var hoveredRowID: String?

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider().opacity(0.6)
            if controller.selectedTab == .memory {
                memoryHeader
                memoryContent
            } else {
                networkHeader
                networkContent
            }
            Divider().opacity(0.6)
            footer
        }
        .frame(width: MetricsPanelLayout.width, height: MetricsPanelLayout.height)
        .background(.regularMaterial, in: panelShape)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.88), in: panelShape)
        .overlay(panelShape.strokeBorder(.primary.opacity(0.14)))
        .onChange(of: controller.selectedTab) { hoveredRowID = nil }
        .animation(.easeOut(duration: 0.08), value: hoveredRowID)
    }

    private var panelShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    // MARK: - Tabs

    private var tabBar: some View {
        HStack(spacing: 0) {
            tabButton(.memory, title: DockHoverLanguage.text("Memory"))
            tabButton(.network, title: DockHoverLanguage.text("Network"))
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private func tabButton(_ tab: MetricsPanelTab, title: String) -> some View {
        let active = controller.selectedTab == tab
        return Button {
            controller.selectedTab = tab
        } label: {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .regular))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(active ? Color.accentColor.opacity(0.16) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? Color.accentColor : Color.secondary)
        .accessibilityLabel(title)
    }

    // MARK: - Memory tab

    private var memoryHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "memorychip")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Text(DockHoverLanguage.text("Memory usage"))
                .font(.system(size: 13, weight: .semibold))
            Text(controller.memoryPercent.map(MetricsFormat.percent) ?? "—")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.orange)
            Spacer(minLength: 4)
            Text(DockHoverLanguage.format("%d apps", Int32(controller.memoryRows.count)))
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var memoryContent: some View {
        Group {
            if controller.memoryRows.isEmpty {
                emptyState(text: "No app memory data")
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(controller.memoryRows) { row in
                            memoryRow(row)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
        }
    }

    private func memoryRow(_ row: AppMemoryUsage) -> some View {
        let maxBytes = controller.memoryRows.map(\.bytes).max() ?? 0
        return HStack(spacing: 8) {
            appIcon(row.icon)
            Text(row.name)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Text(MetricsFormat.byteCount(row.bytes))
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(alignment: .leading) {
            GeometryReader { geometry in
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.13))
                    .frame(width: MetricsPanelLayout.memoryBarWidth(availableWidth: geometry.size.width,
                                                                   bytes: row.bytes, maxBytes: maxBytes))
            }
        }
        .background(Color.primary.opacity(hoveredRowID == row.id ? 0.06 : 0),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering in
            if hovering {
                hoveredRowID = row.id
            } else if hoveredRowID == row.id {
                hoveredRowID = nil
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            appContextMenu(bundlePath: row.id)
        }
    }

    // MARK: - Network tab

    private var networkHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text(DockHoverLanguage.text("Network speed"))
                .font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                Text(DockHoverLanguage.text("Per app · last second"))
                Text(DockHoverLanguage.text("Bar: last 1 hour"))
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var networkContent: some View {
        Group {
            if !controller.hasNetworkSample {
                readingNetwork
            } else if controller.networkRows.isEmpty {
                emptyState(text: "No app network data")
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(controller.networkRows) { row in
                            networkRow(row)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
        }
    }

    private var readingNetwork: some View {
        VStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(DockHoverLanguage.text("Reading network speed…"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func networkRow(_ row: AppNetworkUsage) -> some View {
        let trafficBytes = controller.networkTrafficTotals[row.id] ?? 0
        let maxTrafficBytes = controller.networkRows.reduce(UInt64(0)) { max($0, controller.networkTrafficTotals[$1.id] ?? 0) }
        return HStack(spacing: 8) {
            appIcon(row.icon)
            Text(row.name)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 0) {
                Text("↑ " + MetricsFormat.bytesPerSecond(row.uploadBytesPerSecond))
                Text("↓ " + MetricsFormat.bytesPerSecond(row.downloadBytesPerSecond))
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(alignment: .leading) {
            GeometryReader { geometry in
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.13))
                    .frame(width: MetricsPanelLayout.trafficBarWidth(availableWidth: geometry.size.width,
                                                                     bytes: trafficBytes, maxBytes: maxTrafficBytes))
            }
        }
        .background(Color.primary.opacity(hoveredRowID == row.id ? 0.11 : 0.05),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering in
            if hovering {
                hoveredRowID = row.id
            } else if hoveredRowID == row.id {
                hoveredRowID = nil
            }
        }
        .contentShape(Rectangle())
        .help(DockHoverLanguage.format("Last hour: %@", MetricsFormat.byteCount(trafficBytes)))
        .contextMenu {
            appContextMenu(bundlePath: row.id)
        }
    }

    @ViewBuilder
    private func appContextMenu(bundlePath: String) -> some View {
        Button {
            controller.revealInFinder(bundlePath: bundlePath)
        } label: {
            Label(DockHoverLanguage.text("Reveal in Finder"), systemImage: "folder")
        }
        Button {
            controller.quitApp(bundlePath: bundlePath)
        } label: {
            Label(DockHoverLanguage.text("Quit"), systemImage: "power")
        }
    }

    // MARK: - Shared

    private func appIcon(_ icon: NSImage?) -> some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().scaledToFit().frame(width: 20, height: 20)
            } else {
                Image(systemName: "app").resizable().scaledToFit().frame(width: 20, height: 20)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func emptyState(text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 24))
                .foregroundStyle(.tertiary)
            Text(DockHoverLanguage.text(text))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 4) {
            footerButton(symbol: "gearshape",
                         help: DockHoverLanguage.text("System Monitor settings…")) {
                controller.openSettings?()
            }
            Spacer()
            footerButton(symbol: "power",
                         help: DockHoverLanguage.text("Disable System Monitor")) {
                controller.disableMetrics?()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func footerButton(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(help)
    }
}
