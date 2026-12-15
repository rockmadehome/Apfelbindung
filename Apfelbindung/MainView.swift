import SwiftUI
import AppKit

enum MainWindowTab: CaseIterable {
    case overview, notifications, messages, commands, remoteInput, settings

    var icon: String {
        switch self {
        case .overview: return "rectangle.3.group"
        case .notifications: return "bell.fill"
        case .messages: return "message.fill"
        case .commands: return "terminal.fill"
        case .remoteInput: return "keyboard.fill"
        case .settings: return "gearshape"
        }
    }

    var label: String {
        switch self {
        case .overview: return String(localized: "Device")
        case .notifications: return String(localized: "Notifications")
        case .messages: return String(localized: "Messages")
        case .commands: return String(localized: "Commands")
        case .remoteInput: return String(localized: "Remote Input")
        case .settings: return String(localized: "Settings")
        }
    }
}

@MainActor
class MainWindowState: ObservableObject {
    static let shared = MainWindowState()
    @Published var selectedTab: MainWindowTab = .overview
}

struct MainView: View {
    @ObservedObject var manager = DeviceManager.shared
    @ObservedObject var store = NotificationStore.shared
    @ObservedObject var config = Config.shared
    @ObservedObject var windowState = MainWindowState.shared
    @ObservedObject var pendingCommands = PendingCommandCenter.shared
    @ObservedObject var localization = LocalizationManager.shared
    @State private var hoveredTab: MainWindowTab?

    private var selectedDevice: Device? { manager.selectedDevice }

    private var selectedDeviceNotificationCount: Int {
        guard let id = selectedDevice?.id else { return 0 }
        return store.notifications.filter { $0.id.deviceId == id }.count
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            contentArea
        }
        .frame(minWidth: 880, idealWidth: 1080, minHeight: 560, idealHeight: 680)
        .tint(AppTheme.green)
        .environment(\.locale, localization.locale)
        .sheet(item: Binding(
            get: { pendingCommands.pending },
            set: { newValue in
                // Treat any non-button dismissal as an explicit deny; never allow.
                if newValue == nil, pendingCommands.pending != nil {
                    pendingCommands.confirm(allow: false)
                }
            }
        )) { request in
            RunCommandConfirmationSheet(
                pending: request.pending,
                deviceName: request.deviceName,
                onDeny: { pendingCommands.confirm(allow: false) },
                onAllow: { pendingCommands.confirm(allow: true) }
            )
            .interactiveDismissDisabled(true)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                DeviceSwitcherList(manager: manager, title: String(localized: "Devices"))
                    .padding(.horizontal, 8)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
            }
            .frame(maxHeight: 190)

            Divider().padding(.vertical, 4)

            if let device = selectedDevice {
                SelectedDeviceQuickActions(device: device)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            }

            Divider().padding(.vertical, 6)

            VStack(spacing: 2) {
                SidebarNavItem(
                    tab: .overview,
                    selectedTab: windowState.selectedTab,
                    hoveredTab: hoveredTab,
                    badge: nil
                ) { hoveredTab = $0 } onSelect: { windowState.selectedTab = .overview }
                SidebarNavItem(
                    tab: .notifications,
                    selectedTab: windowState.selectedTab,
                    hoveredTab: hoveredTab,
                    badge: selectedDeviceNotificationCount
                ) { hoveredTab = $0 } onSelect: { windowState.selectedTab = .notifications }
                SidebarNavItem(
                    tab: .messages,
                    selectedTab: windowState.selectedTab,
                    hoveredTab: hoveredTab,
                    badge: nil
                ) { hoveredTab = $0 } onSelect: { windowState.selectedTab = .messages }
                SidebarNavItem(
                    tab: .commands,
                    selectedTab: windowState.selectedTab,
                    hoveredTab: hoveredTab,
                    badge: nil
                ) { hoveredTab = $0 } onSelect: { windowState.selectedTab = .commands }
                SidebarNavItem(
                    tab: .remoteInput,
                    selectedTab: windowState.selectedTab,
                    hoveredTab: hoveredTab,
                    badge: nil
                ) { hoveredTab = $0 } onSelect: { windowState.selectedTab = .remoteInput }
            }
            .padding(.horizontal, 8)

            Spacer(minLength: 8)

            VStack(spacing: 2) {
                SidebarNavItem(
                    tab: .settings,
                    selectedTab: windowState.selectedTab,
                    hoveredTab: hoveredTab,
                    badge: nil
                ) { hoveredTab = $0 } onSelect: { windowState.selectedTab = .settings }
            }
            .padding(.horizontal, 8)

            VStack(alignment: .leading, spacing: 1) {
                Text(String(format: String(localized: "Apfelbindung %@"), bundleShortVersion()))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("macOS 14+ · protocol v8")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 10)
        }
        .frame(width: 230)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Content Area

    @ViewBuilder
    private var contentArea: some View {
        switch windowState.selectedTab {
        case .overview:
            if let device = selectedDevice {
                DeviceOverviewView(device: device)
                    .id(device.id)
            } else {
                noDeviceState
            }
        case .notifications:
            if let device = selectedDevice {
                DeviceNotificationsView(device: device)
                    .id(device.id)
            } else {
                noDeviceState
            }
        case .messages:
            if let device = selectedDevice {
                MessagesView(device: device)
                    .id(device.id)
            } else {
                noDeviceState
            }
        case .commands:
            if let device = selectedDevice {
                CommandsView(device: device)
                    .id(device.id)
            } else {
                noDeviceState
            }
        case .remoteInput:
            if let device = selectedDevice {
                RemoteInputView(device: device)
                    .id(device.id)
            } else {
                noDeviceState
            }
        case .settings:
            PreferencesView(embedded: true)
        }
    }

    private var noDeviceState: some View {
        EmptyStatePane(
            icon: "antenna.radiowaves.left.and.right.slash",
            title: String(localized: "No device selected"),
            message: String(localized: "Open KDE Connect on your phone on the same Wi-Fi network, pair a device, or select one in the sidebar.")
        )
    }
}

// MARK: - Sidebar quick actions (selected device only)

private struct SelectedDeviceQuickActions: View {
    @ObservedObject var device: Device

    private var isOnline: Bool { device.connectionState == .paired }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(format: String(localized: "Quick actions · %@"), device.name))
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                QuickActionButton(icon: "bell", label: String(localized: "Ping")) {
                    guard device.isPluginSupported("ping") else { return }
                    (device.plugins["ping"] as? PingPlugin)?.sendPing()
                }
                .disabled(!isOnline || !device.isPluginSupported("ping"))
                .help(device.isPluginSupported("ping") ? String(localized: "Ping") : device.unsupportedFeatureMessage)
                QuickActionButton(icon: "location.fill", label: String(localized: "Find")) {
                    guard device.isPluginSupported("findmyphone") else { return }
                    (device.plugins["findmyphone"] as? FindMyPhonePlugin)?.ringPhone()
                }
                .disabled(!isOnline || !device.isPluginSupported("findmyphone"))
                .help(device.isPluginSupported("findmyphone") ? String(localized: "Find") : device.unsupportedFeatureMessage)
                QuickActionButton(icon: "paperplane.fill", label: String(localized: "Send")) {
                    guard device.isPluginSupported("share") else { return }
                    AppDelegate.instance?.sendFileFor(device: device)
                }
                .disabled(!isOnline || !device.isPluginSupported("share"))
                .help(device.isPluginSupported("share") ? String(localized: "Send") : device.unsupportedFeatureMessage)
            }
        }
    }
}

// MARK: - Per-device notifications tab

private struct DeviceNotificationsView: View {
    @ObservedObject var device: Device
    @ObservedObject var store = NotificationStore.shared

    private var items: [NotificationItem] {
        store.notifications.filter { $0.id.deviceId == device.id }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Notifications")
                            .font(.system(size: 20, weight: .bold))
                        if !items.isEmpty {
                            Text(String(items.count))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(AppTheme.green))
                        }
                    }
                    Text(device.name)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !items.isEmpty {
                    Button("Clear All") {
                        for item in items {
                            store.dismiss(item)
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundColor(AppTheme.danger.opacity(0.8))
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Divider()

            if items.isEmpty {
                EmptyStatePane(
                    icon: "bell.slash",
                    title: String(localized: "No Notifications"),
                    message: String(format: String(localized: "Notifications from %@ will appear here."), device.name)
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(items) { item in
                            DeviceNotificationRow(item: item)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }
}

private struct DeviceNotificationRow: View {
    let item: NotificationItem
    @State private var hovered = false

    private var displayText: String {
        item.text.isEmpty ? item.ticker : item.text
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            NotificationAppIcon(item: item)
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.appName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    Text(item.timestamp, style: .relative)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }

                if !item.title.isEmpty && item.title != item.appName {
                    Text(item.title)
                        .font(.system(size: 12))
                        .lineLimit(1)
                }

                if !displayText.isEmpty {
                    Text(displayText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                NotificationActionsMenu(item: item)
            }

            Button {
                NotificationStore.shared.dismiss(item)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
            .opacity(hovered ? 1 : 0)
            .accessibilityLabel("Dismiss notification")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(hovered ? Color.primary.opacity(0.04) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

// MARK: - Sidebar Nav Item

private struct SidebarNavItem: View {
    let tab: MainWindowTab
    let selectedTab: MainWindowTab
    let hoveredTab: MainWindowTab?
    let badge: Int?
    let onHover: (MainWindowTab?) -> Void
    let onSelect: () -> Void

    private var isSelected: Bool { selectedTab == tab }
    private var isHovered: Bool { hoveredTab == tab }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: tab.icon)
                        .font(.system(size: 14))
                        .foregroundStyle(isSelected ? .white : .secondary)
                        .frame(width: 20)
                    if let badge, badge > 0 {
                        Text(String(min(badge, 99)))
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 3)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.red))
                            .offset(x: 8, y: -6)
                    }
                }
                Text(tab.label)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? AppTheme.green : (isHovered ? Color.primary.opacity(0.06) : .clear))
            )
            .contentShape(Rectangle())
            .onHover { onHover($0 ? tab : nil) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Quick Action Button

private struct QuickActionButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                Text(label)
                    .font(.system(size: 9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(hovered ? .primary : .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(hovered ? AppTheme.green.opacity(0.12) : Color.primary.opacity(0.04))
            )
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
