import SwiftUI

protocol SettingsPane: View {}

extension SettingsPane {
    var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
    }

    func sectionLabel(_ text: String) -> some View {
        Text(DockHoverLanguage.text(text))
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
    }

    func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) { content() }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground)
    }

    func featureCard(icon: String, title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary)
                .frame(width: 40, height: 40)
                .background((isOn.wrappedValue ? Color.accentColor : Color.secondary).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch).accessibilityLabel(title)
        }
        .padding(16)
        .background(cardBackground)
    }

    func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, display: String) -> some View {
        HStack(spacing: 10) {
            Text(DockHoverLanguage.text(title)).font(.system(size: 13))
            Spacer(minLength: 8)
            Slider(value: value, in: range, step: step).frame(width: 170)
            Text(display).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
        }
    }

    func shortcutRow(keys: [String], text: String) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    Text(key)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .padding(.horizontal, 6)
                        .frame(minWidth: 22, minHeight: 22)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                }
            }
            Text(DockHoverLanguage.text(text)).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    func permissionRow(title: String, subtitle: String, icon: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon).font(.system(size: 22)).foregroundStyle(.blue).frame(width: 32)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if granted {
                Label(DockHoverLanguage.text("Granted"), systemImage: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(.green)
            } else {
                Button(DockHoverLanguage.text("Grant Access"), action: action).controlSize(.small)
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }
}
