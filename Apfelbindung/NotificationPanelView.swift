import SwiftUI
import AppKit

struct NotificationPanelView: View {
    @ObservedObject var store = NotificationStore.shared
    @ObservedObject var manager = DeviceManager.shared
    @ObservedObject var localization = LocalizationManager.shared

    private var selectedDevice: Device? { manager.selectedDevice }

    private var notifications: [NotificationItem] {
        guard let id = selectedDevice?.id else { return [] }
        return store.notifications.filter { $0.id.deviceId == id }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if notifications.isEmpty {
                emptyState
            } else {
                notificationList
            }
        }
        .frame(minWidth: 380, idealWidth: 420, minHeight: 400, idealHeight: 520)
        .tint(AppTheme.green)
        .environment(\.locale, localization.locale)
    }

    private var header: some View {
        HStack {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Notifications")
                        .font(.system(size: 15, weight: .semibold))
                    if let selectedDevice {
                        Text(selectedDevice.name)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                if notifications.count > 0 {
                    Text(String(notifications.count))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(AppTheme.green))
                }
            }
            Spacer()
            if !notifications.isEmpty {
                Button("Clear All") {
                    for item in notifications {
                        store.dismiss(item)
                    }
                }
                .font(.system(size: 12))
                .foregroundColor(.red.opacity(0.7))
                .buttonStyle(.plain)
                .accessibilityLabel(String(format: String(localized: "Clear all notifications for %@"), selectedDevice?.name ?? String(localized: "selected device")))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "bell.slash")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(.quaternary)
            Text("No Notifications")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
            Text(selectedDevice == nil
                 ? String(localized: "Select a device to see its notifications")
                 : String(format: String(localized: "Notifications from %@ will appear here"), selectedDevice?.name ?? String(localized: "this device")))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var notificationList: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(notifications) { item in
                    NotificationRow(item: item)
                }
            }
            .padding(.vertical, 6)
        }
    }
}

private struct NotificationRow: View {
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
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(hovered ? Color.primary.opacity(0.04) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

struct NotificationAppIcon: View {
    let item: NotificationItem

    var body: some View {
        if let data = item.imageData, let img = NSImage(data: data) {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(0.06))
                Image(systemName: Self.fallbackSymbols[item.content.packageName] ?? "app")
                    .font(.system(size: 14))
                    .foregroundStyle(.quaternary)
            }
        }
    }

    private static let fallbackSymbols: [String: String] = [
        "com.google.android.gm": "envelope.fill",
        "com.microsoft.office.outlook": "envelope.fill",
        "com.whatsapp": "message.fill",
        "com.whatsapp.w4b": "message.fill",
        "com.google.android.apps.messaging": "message.fill",
        "org.telegram.messenger": "paperplane.fill",
        "com.instagram.android": "camera.fill",
        "com.google.android.youtube": "play.rectangle.fill",
        "com.spotify.music": "music.note",
        "com.google.android.dialer": "phone.fill",
        "com.samsung.android.dialer": "phone.fill"
    ]
}

struct NotificationActionsMenu: View {
    let item: NotificationItem

    var body: some View {
        if !item.content.actions.isEmpty {
            Menu("Phone actions") {
                ForEach(item.content.actions.indices, id: \.self) { index in
                    let action = item.content.actions[index]
                    Button(action) { NotificationStore.shared.performAction(action, on: item) }
                }
            }
            .menuStyle(.borderlessButton)
            .controlSize(.small)
            .fixedSize()
            .accessibilityLabel("Phone actions")
        }
    }
}
