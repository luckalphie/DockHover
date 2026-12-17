import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var preferences: AppPreferences
    @ObservedObject var permissions: PermissionStore
    @State private var tab = 0
    var showDemo: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: AppIcon.image(size: 128)).resizable().frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 5) {
                    Text("DockHover").font(.system(size: 25, weight: .bold, design: .rounded))
                    Text("悬停预览，轻松切窗。").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Text("预览版 \(AppVersion.display)").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 9).padding(.vertical, 5).background(.quaternary, in: Capsule())
            }.padding(24)
            Divider()
            TabView(selection: $tab) {
                permissionsTab.tabItem { Label("权限", systemImage: "hand.raised") }.tag(0)
                generalTab.tabItem { Label("通用", systemImage: "slider.horizontal.3") }.tag(1)
                aboutTab.tabItem { Label("关于", systemImage: "info.circle") }.tag(2)
            }.padding(20)
            Divider()
            HStack(spacing: 7) {
                Circle().fill(preferences.isPaused ? .orange : (permissions.accessibility ? .green : .orange)).frame(width: 6, height: 6)
                Text(preferences.isPaused ? "预览已暂停" : (permissions.accessibility ? "正在菜单栏运行" : "等待辅助功能授权"))
                Spacer()
                Text("原生 Swift · Apple Silicon").foregroundStyle(.tertiary)
            }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.vertical, 13)
        }
        .frame(width: 560, height: 580)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var permissionsTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("让窗口出现在指尖").font(.system(size: 19, weight: .semibold))
                Text("完成授权后，将鼠标停在 Dock 中正在运行的应用图标上。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }.padding(.top, 14)
            permissionRow(title: "辅助功能", subtitle: "识别 Dock 图标，切换、最小化和关闭窗口。", icon: "accessibility", granted: permissions.accessibility) {
                permissions.requestAccessibility()
            }
            permissionRow(title: "屏幕录制", subtitle: "生成窗口缩略图。未授权时仍可使用窗口标题切换。", icon: "rectangle.inset.filled.on.rectangle", granted: permissions.screenCapture) {
                permissions.requestScreenCapture()
            }
            Label("画面仅用于本机预览，不上传、不保存到磁盘。", systemImage: "lock.shield")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            Text("授权后会自动检查状态；如果屏幕录制仍未生效，请从菜单栏退出并重新打开 DockHover。")
                .font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack {
                Button("刷新权限状态") { permissions.refresh() }
                Spacer()
                Button("查看示例预览") { showDemo() }
            }
        }.padding(16)
    }

    private func permissionRow(title: String, subtitle: String, icon: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon).font(.system(size: 22)).foregroundStyle(.blue).frame(width: 32)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if granted {
                Label("已授权", systemImage: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(.green)
            } else {
                Button("去授权", action: action).controlSize(.small)
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
    }

    private var generalTab: some View {
        Form {
            Section {
                Toggle("暂停 Dock 悬停预览", isOn: $preferences.isPaused)
                Toggle("登录时启动", isOn: Binding(get: { preferences.launchAtLogin }, set: { preferences.setLaunchAtLogin($0) }))
                if let message = preferences.loginMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
            }
            Section("预览体验") {
                Toggle("缓存前台窗口画面", isOn: $preferences.cacheForegroundPreviews)
                Text("窗口成为前台后在内存中缓存画面，供台前调度侧栏预览使用。关闭后停止后台捕获并清空缓存。")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("悬停延迟") {
                    Slider(value: $preferences.hoverDelay, in: 0.15...1.2, step: 0.05).frame(width: 180)
                    Text(String(format: "%.2f 秒", preferences.hoverDelay)).monospacedDigit().frame(width: 62, alignment: .trailing)
                }
                LabeledContent("缩略图尺寸") {
                    Slider(value: $preferences.cardWidth, in: 180...320, step: 20).frame(width: 180)
                    Text("\(Int(preferences.cardWidth)) 点").monospacedDigit().frame(width: 62, alignment: .trailing)
                }
                Text("预览保持窗口原始比例，每页根据屏幕宽度最多显示 \(PreviewGeometry.maxColumns) 个窗口。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("排除应用") {
                TextField("每行一个 Bundle ID，例如 com.apple.Safari", text: $preferences.excludedApplications, axis: .vertical)
                    .lineLimit(3...4).font(.system(size: 11, design: .monospaced))
                Text("被排除的应用不显示悬停预览；设置自动保存。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }

    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("为每一个窗口，留一个入口。").font(.system(size: 19, weight: .semibold)).padding(.top, 14)
            Text("DockHover 为 macOS 原生 Dock 增加窗口预览。悬停查看，点击切换，也可以直接最小化或关闭窗口。")
            Text("当前版本优先面向 macOS 27 和 Apple 芯片 Mac；最小化窗口、台前调度、跨桌面和特殊应用仍需按实际系统逐项验收。")
            Label("仅在手动检查更新时访问 GitHub Releases", systemImage: "arrow.triangle.2.circlepath")
            Label("锁屏或暂停时清理内存缩略图", systemImage: "memorychip")
            Label("只通过系统接口操作窗口", systemImage: "macwindow")
            Spacer()
            Button("查看示例预览") { showDemo() }
        }.font(.system(size: 12)).foregroundStyle(.secondary).padding(16)
    }
}
