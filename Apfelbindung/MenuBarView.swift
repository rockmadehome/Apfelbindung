import SwiftUI
import UserNotifications

struct MenuBarView: View {
    @ObservedObject var manager = DeviceManager.shared
    @ObservedObject var config = Config.shared
    @ObservedObject var localization = LocalizationManager.shared
    @State private var notificationsEnabled = true

    private var paired: [Device] {
        manager.devices.values
            .filter { $0.connectionState == .paired || Config.shared.isPaired(deviceId: $0.id) }
            .sorted { lhs, rhs in
                let leftSelected = manager.selectedDevice?.id == lhs.id
                let rightSelected = manager.selectedDevice?.id == rhs.id
                if leftSelected != rightSelected { return leftSelected }
                let leftOnline = lhs.connectionState == .paired
                let rightOnline = rhs.connectionState == .paired
                if leftOnline != rightOnline { return leftOnline }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    private var discovered: [Device] {
        manager.devices.values
            .filter { $0.connectionState == .discovered && !Config.shared.isPaired(deviceId: $0.id) }
            .sorted { $0.name < $1.name }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let selected = manager.selectedDevice {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.green)
                    Text(String(format: String(localized: "Active: %@"), selected.name))
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    Text(connectionStateLabel(for: selected))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(AppTheme.greenSoft.opacity(0.7))
                .accessibilityElement(children: .combine)
            }

            if !paired.isEmpty {
                ForEach(paired, id: \.id) { device in
                    DeviceCard(
                        device: device,
                        isSelected: manager.selectedDevice?.id == device.id
                    )
                }
            }

            if !discovered.isEmpty {
                if !paired.isEmpty {
                    Divider().padding(.vertical, 6).padding(.horizontal, 12)
                }
                SectionLabel(String(localized: "Available"))
                ForEach(discovered, id: \.id) { device in
                    DiscoveredDeviceRow(device: device)
                }
            }

            if paired.isEmpty && discovered.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "antenna.radiowaves.left.and.right.slash")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.quaternary)
                    Text("No Devices Found")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Open KDE Connect on your phone\nwhile on the same Wi-Fi")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            }

            if !notificationsEnabled {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundColor(.orange)
                    Text("Notifications off —")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Button("Enable") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings")!)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.accentColor)
                    .accessibilityLabel("Enable notifications")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
            }

            Divider().padding(.vertical, 6).padding(.horizontal, 12)

            MenuItem(String(localized: "Open Apfelbindung"), icon: "rectangle.3.group") {
                AppDelegate.instance?.openMainWindow(tab: .overview)
            }
            MenuItem(String(localized: "Notifications"), icon: "bell") {
                AppDelegate.instance?.openMainWindow(tab: .notifications)
            }
            MenuItem(String(localized: "Messages"), icon: "message") {
                AppDelegate.instance?.openMainWindow(tab: .messages)
            }
            MenuItem(String(localized: "Remote Commands"), icon: "terminal") {
                AppDelegate.instance?.openMainWindow(tab: .commands)
            }
            MenuItem(String(localized: "Remote Input & Presenter"), icon: "keyboard") {
                AppDelegate.instance?.openMainWindow(tab: .remoteInput)
            }
            MenuItem(String(localized: "Settings…"), icon: "gearshape") {
                AppDelegate.instance?.openMainWindow(tab: .settings)
            }
            MenuItem(String(localized: "Quit Apfelbindung"), icon: "power") {
                NSApp.terminate(nil)
            }
        }
        .padding(.vertical, 8)
        .frame(width: 300)
        .tint(AppTheme.green)
        .environment(\.locale, localization.locale)
        .onAppear {
            checkNotifications()
            PermissionCenter.shared.refreshNotifications()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            checkNotifications()
        }
    }

    private func checkNotifications() {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            let enabled = notificationAuthorizationGranted(s.authorizationStatus)
            DispatchQueue.main.async { notificationsEnabled = enabled }
        }
    }
}

// MARK: - Device Card (paired/connected device)

private struct DeviceCard: View {
    @ObservedObject var device: Device
    let isSelected: Bool
    @ObservedObject private var manager = DeviceManager.shared

    private var isOnline: Bool { device.connectionState == .paired }
    private var pingSupported: Bool { device.isPluginSupported("ping") }
    private var findSupported: Bool { device.isPluginSupported("findmyphone") }
    private var sendSupported: Bool { device.isPluginSupported("share") }
    private var hasUnsupportedQuickAction: Bool {
        !pingSupported || !findSupported || !sendSupported
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: iconForDeviceType(device.type))
                        .font(.system(size: 18))
                        .foregroundStyle(.primary)
                    Circle()
                        .fill(connectionStateColor(for: device))
                        .frame(width: 7, height: 7)
                        .offset(x: 2, y: 2)
                }
                .frame(width: 24)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(device.name)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        if isSelected {
                            Text("Active")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(AppTheme.green)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(AppTheme.greenSoft))
                        }
                    }
                    Text(connectionStateLabel(for: device))
                        .font(.system(size: 10))
                        .foregroundColor(connectionStateColor(for: device))
                }

                Spacer()

                if device.batteryLevel >= 0 {
                    BatteryBadge(level: device.batteryLevel, charging: device.batteryCharging)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .contentShape(Rectangle())
            .onTapGesture {
                manager.selectDevice(device.id)
                AppDelegate.instance?.openMainWindow(tab: .overview)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel({
                var parts = [device.name, connectionStateLabel(for: device)]
                if isSelected { parts.append(String(localized: "active device")) }
                return parts.joined(separator: ", ")
            }())
            .accessibilityAddTraits(.isButton)

            HStack(spacing: 6) {
                ActionChip(
                    String(localized: "Ping"),
                    icon: "bell",
                    disabled: !isOnline || !pingSupported,
                    helpText: pingSupported ? nil : device.unsupportedFeatureMessage
                ) {
                    guard device.isPluginSupported("ping") else { return }
                    manager.selectDevice(device.id)
                    (device.plugins["ping"] as? PingPlugin)?.sendPing()
                }
                .frame(maxWidth: .infinity)
                ActionChip(
                    String(localized: "Find"),
                    icon: "location",
                    disabled: !isOnline || !findSupported,
                    helpText: findSupported ? nil : device.unsupportedFeatureMessage
                ) {
                    guard device.isPluginSupported("findmyphone") else { return }
                    manager.selectDevice(device.id)
                    (device.plugins["findmyphone"] as? FindMyPhonePlugin)?.ringPhone()
                }
                .frame(maxWidth: .infinity)
                ActionChip(
                    String(localized: "Send"),
                    icon: "paperplane",
                    disabled: !isOnline || !sendSupported,
                    helpText: sendSupported ? nil : device.unsupportedFeatureMessage
                ) {
                    guard device.isPluginSupported("share") else { return }
                    manager.selectDevice(device.id)
                    AppDelegate.instance?.sendFileFor(device: device)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, hasUnsupportedQuickAction ? 4 : 6)

            if hasUnsupportedQuickAction {
                UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
            }

            Divider().padding(.horizontal, 14)
        }
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? AppTheme.greenSoft.opacity(0.55) : .clear)
                .padding(.horizontal, 4)
        )
    }
}

// MARK: - Action Chip

private struct ActionChip: View {
    let title: String
    let icon: String
    var disabled: Bool = false
    var helpText: String? = nil
    let action: () -> Void
    @State private var hovered = false

    init(_ title: String, icon: String, disabled: Bool = false, helpText: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.disabled = disabled
        self.helpText = helpText
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                Text(title)
                    .font(.system(size: 11))
            }
            .foregroundStyle(disabled ? .tertiary : (hovered ? .primary : .secondary))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(disabled ? Color.primary.opacity(0.03) : (hovered ? AppTheme.green.opacity(0.15) : Color.primary.opacity(0.06)))
            )
            .contentShape(Rectangle())
            .onHover { hovered = $0 && !disabled }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(helpText ?? title)
        .accessibilityLabel(title)
        .accessibilityHint(helpText ?? "")
    }
}

// MARK: - Discovered Device Row

private struct DiscoveredDeviceRow: View {
    @ObservedObject var device: Device
    @ObservedObject var manager = DeviceManager.shared
    @State private var hovered = false

    private var isPairing: Bool {
        manager.pendingPairRequests.contains(device.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: iconForDeviceType(device.type))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(device.name)
                    .font(.system(size: 13))
                if manager.selectedDevice?.id == device.id {
                    Text("Active")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(AppTheme.green)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(AppTheme.greenSoft))
                }
                Spacer()
                if isPairing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                } else {
                    Text("Pair")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.accentColor)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 4).fill(hovered ? Color.primary.opacity(0.08) : .clear))
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture {
                manager.selectDevice(device.id)
                if !isPairing {
                    DeviceManager.shared.requestPairing(deviceId: device.id)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(String(format: String(localized: "Pair with %@"), device.name))
            .accessibilityAddTraits(.isButton)

            if isPairing {
                VStack(alignment: .leading, spacing: 3) {
                    if let key = manager.verificationKey(for: device.id),
                       !key.isEmpty, key != "Unknown", key.count >= 4 {
                        HStack(spacing: 4) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 9))
                            Text(String(format: String(localized: "Verify: %@"), key))
                                .font(.system(size: 11, weight: .medium).monospaced())
                        }
                        .foregroundColor(.orange)
                    }
                    HStack(spacing: 4) {
                        Text("Accept on phone")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                        Text("·")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                        Button("Cancel") {
                            DeviceManager.shared.cancelPairing(deviceId: device.id)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10))
                        .foregroundColor(.red.opacity(0.7))
                        .accessibilityLabel(String(format: String(localized: "Cancel pairing with %@"), device.name))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
                .padding(.leading, 22)
            }
        }
    }
}

// MARK: - Battery Badge

private struct BatteryBadge: View {
    let level: Int
    let charging: Bool

    private var icon: String {
        batterySymbolName(level: level, charging: charging)
    }

    private var color: Color {
        if charging { return .green }
        if level <= 20 { return .red }
        return .secondary
    }

    var body: some View {
        if level >= 0 {
            HStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                Text(String(format: "%lld%%", min(max(level, 0), 100)))
                    .font(.system(size: 11).monospacedDigit())
            }
            .foregroundColor(color)
            .accessibilityLabel(charging
                ? String(format: String(localized: "Battery at %lld%%, charging"), level)
                : String(format: String(localized: "Battery at %lld%%"), level))
        }
    }
}

// MARK: - Menu Item (app-level actions)

private struct MenuItem: View {
    let title: String
    let icon: String
    let action: () -> Void
    @State private var hovered = false

    init(_ title: String, icon: String, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 13))
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background(hovered ? AppTheme.green.opacity(0.12) : .clear)
            .cornerRadius(4)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .padding(.horizontal, 4)
    }
}

// MARK: - Helpers

private struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .tracking(0.5)
            .padding(.horizontal, 14)
            .padding(.top, 2)
            .padding(.bottom, 4)
    }
}

func iconForDeviceType(_ type: String) -> String {
    switch type.lowercased() {
    case "phone", "smartphone": return "iphone"
    case "tablet": return "ipad"
    case "desktop": return "desktopcomputer"
    case "laptop": return "laptopcomputer"
    default: return "iphone"
    }
}
