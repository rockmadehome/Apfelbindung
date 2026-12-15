import SwiftUI
import AppKit

// MARK: - Brand palette and shared formatting

enum AppTheme {
    /// Deep brand green (#2A6E52) matching the approved prototypes.
    static let green = Color(red: 42.0 / 255.0, green: 110.0 / 255.0, blue: 82.0 / 255.0)
    static let greenLight = Color(red: 63.0 / 255.0, green: 126.0 / 255.0, blue: 92.0 / 255.0)
    static let greenSoft = green.opacity(0.12)
    static let amber = Color(red: 0.72, green: 0.47, blue: 0.08)
    static let amberSoft = amber.opacity(0.14)
    static let danger = Color(red: 0.72, green: 0.16, blue: 0.14)
    static let cardBackground = Color(nsColor: .controlBackgroundColor)
    static let softBackground = Color.primary.opacity(0.035)
}

func formatByteCount(_ bytes: Int64) -> String {
    guard bytes > 0 else { return "0 B" }
    return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

func bundleShortVersion() -> String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
}

@MainActor
func localizedRelativeDate(_ date: Date, relativeTo now: Date = Date()) -> String {
    let formatter = RelativeDateTimeFormatter()
    formatter.locale = LocalizationManager.shared.locale
    formatter.unitsStyle = .full
    return formatter.localizedString(for: date, relativeTo: now)
}

@MainActor
func localizedDate(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = LocalizationManager.shared.locale
    formatter.dateStyle = .medium
    formatter.timeStyle = .none
    return formatter.string(from: date)
}

@MainActor
func connectionStateLabel(for device: Device) -> String {
    if device.connectionState == .paired { return String(localized: "Connected") }
    if Config.shared.isPaired(deviceId: device.id) {
        switch device.connectionState {
        case .discovered: return String(localized: "Connecting…")
        default: return String(localized: "Paired · disconnected")
        }
    }
    if device.connectionState == .discovered { return String(localized: "Available · not paired") }
    return String(localized: "Disconnected")
}

@MainActor
func connectionStateColor(for device: Device) -> Color {
    if device.connectionState == .paired { return .green }
    if device.connectionState == .discovered { return .orange }
    return .secondary
}

@MainActor
func isDeviceOnline(_ device: Device) -> Bool {
    device.connectionState == .paired
}

func batterySymbolName(level: Int, charging: Bool) -> String {
    if charging { return "battery.100.bolt" }
    if level <= 25 { return "battery.25" }
    if level <= 50 { return "battery.50" }
    if level <= 75 { return "battery.75" }
    return "battery.100"
}

// MARK: - Shared views

struct StatusBadge: View {
    let text: String
    var color: Color = AppTheme.green

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
            .fixedSize()
    }
}

struct StatusPill: View {
    let icon: String?
    let text: String
    var color: Color = AppTheme.green

    init(icon: String? = nil, text: String, color: Color = AppTheme.green) {
        self.icon = icon
        self.text = text
        self.color = color
    }

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(color.opacity(0.12)))
        .overlay(Capsule().stroke(color.opacity(0.22), lineWidth: 0.5))
        .fixedSize()
    }
}

struct CardView<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder let content: () -> Content

    init(padding: CGFloat = 14, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.content = content
    }

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(AppTheme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
            )
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .tracking(0.5)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

struct EmptyStatePane: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 20)
            Image(systemName: icon)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.quaternary)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 300)
            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
    }
}

struct BannerView: View {
    let icon: String
    let title: String?
    let message: String
    var tint: Color = AppTheme.amber
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .controlSize(.small)
                    .buttonStyle(.bordered)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(tint.opacity(0.1))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(tint.opacity(0.25), lineWidth: 0.5)
        )
    }
}

struct InfoKeyValueRow: View {
    let label: String
    @ViewBuilder let value: () -> AnyView

    init(label: String, @ViewBuilder value: @escaping () -> AnyView) {
        self.label = label
        self.value = value
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 130, alignment: .leading)
            value()
            Spacer(minLength: 0)
        }
    }
}

struct DividerLine: View {
    var body: some View {
        Divider().padding(.vertical, 2)
    }
}

struct IconActionButton: View {
    let systemName: String
    let label: String
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 26)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(disabled)
        .accessibilityLabel(label)
        .help(label)
    }
}

struct TransportButton: View {
    let systemName: String
    let label: String
    var prominent: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Group {
            if prominent {
                button.buttonStyle(.borderedProminent).tint(AppTheme.green)
            } else {
                button.buttonStyle(.bordered)
            }
        }
        .controlSize(.small)
        .disabled(disabled)
    }

    private var button: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 26)
        }
        .accessibilityLabel(label)
        .help(label)
    }
}

// MARK: - Remote compatibility UI

/// Compact localized notice shown when the remote KDE Connect client lacks the
/// capability needed by a feature. `message` must be the localized unsupported
/// message (`device.unsupportedFeatureMessage`).
struct UnsupportedFeatureNotice: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "nosign")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Grayed card used in overview/panel surfaces when the remote client does not
/// implement the capability required by the feature.
struct UnsupportedFeatureCard: View {
    let title: String
    let message: String
    var systemImage: String? = nil

    var body: some View {
        CardView {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 8) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                }
                UnsupportedFeatureNotice(message: message)
            }
        }
        .opacity(0.78)
    }
}
