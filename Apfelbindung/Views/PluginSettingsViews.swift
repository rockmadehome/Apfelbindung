import SwiftUI
import AppKit

// MARK: - Manifest-driven plugin configuration (per selected device)

struct PluginListView: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared
    @State private var showNotificationApps = false

    private var manifests: [PluginManifest] { PluginRegistry.shared.manifests }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: iconForDeviceType(device.type))
                        .foregroundColor(AppTheme.green)
                    Text(device.name)
                        .font(.headline)
                    StatusBadge(
                        text: connectionStateLabel(for: device),
                        color: connectionStateColor(for: device)
                    )
                    Spacer()
                    Text("Toggles apply only to this device")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 8)

                ForEach(Array(manifests.enumerated()), id: \.element.id) { index, manifest in
                    pluginRow(manifest)
                    if index < manifests.count - 1 {
                        Divider().padding(.leading, 26)
                    }
                }
            }
            .padding(4)
        }
        .sheet(isPresented: $showNotificationApps) {
            NotificationAppsSettings(device: device)
        }
    }

    @ViewBuilder
    private func pluginRow(_ manifest: PluginManifest) -> some View {
        let enabled = config.enabledPlugins(for: device.id).contains(manifest.id)
        let supported = device.isPluginSupported(manifest)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: manifest.iconName)
                    .frame(width: 18)
                    .foregroundColor((enabled && supported) ? AppTheme.green : .secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(manifest.displayName)
                            .font(.system(size: 12, weight: .medium))
                        if manifest.id == "sendnotifications" {
                            StatusBadge(text: String(localized: "Experimental"), color: AppTheme.amber)
                        }
                        if !manifest.defaultEnabled && manifest.id != "sendnotifications" {
                            StatusBadge(text: String(localized: "Default off"), color: .secondary)
                        }
                        if !supported {
                            StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                        }
                    }
                    Text(manifest.description)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !supported {
                        UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
                            .padding(.top, 2)
                    }
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { config.enabledPlugins(for: device.id).contains(manifest.id) },
                    set: { on in
                        guard device.isPluginSupported(manifest) else { return }
                        var enabledPlugins = config.enabledPlugins(for: device.id)
                        if on { enabledPlugins.insert(manifest.id) }
                        else { enabledPlugins.remove(manifest.id) }
                        config.setEnabledPlugins(enabledPlugins, for: device.id)
                        DeviceManager.shared.reloadPlugins(for: device.id)
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .disabled(!supported)
                .accessibilityLabel(Text(String(format: String(localized: "%@ for %@"), manifest.displayName, device.name)))
            }
            .padding(.vertical, 4)
            .opacity(supported ? 1 : 0.62)

            if enabled && supported {
                if manifest.id == "notification" {
                    Button("Notification apps…") { showNotificationApps = true }
                        .controlSize(.small)
                        .padding(.leading, 28)
                        .padding(.bottom, 6)
                } else if manifest.id == "clipboard" {
                    clipboardSettings
                        .padding(.leading, 28)
                        .padding(.bottom, 6)
                } else if manifest.id == "sftp" {
                    SFTPPanelView(device: device)
                        .padding(.leading, 28)
                        .padding(.bottom, 8)
                } else if manifest.id == "sendnotifications" {
                    Text("Experimental and disabled by default. Configure and test it in the panel below.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 28)
                        .padding(.bottom, 6)
                }
            }
        }
    }

    private var clipboardSettings: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Send Mac clipboard automatically", isOn: clipboardBinding(.send))
            Toggle("Receive phone clipboard", isOn: clipboardBinding(.receive))
            Button("Send clipboard now") {
                (device.plugins["clipboard"] as? ClipboardPlugin)?.sendCurrentClipboard()
            }
            .disabled(device.connectionState != .paired)
            Text("On Android 10 or later, use “Send clipboard” on the phone if background clipboard access is unavailable.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
    }

    private func clipboardBinding(_ direction: Config.ClipboardDirection) -> Binding<Bool> {
        Binding(
            get: { config.clipboardEnabled(direction, for: device.id) },
            set: { config.setClipboardEnabled($0, direction, for: device.id) }
        )
    }
}

// MARK: - SFTP panel (state, request browsing, mount/unmount, Finder)

struct SFTPPanelView: View {
    let device: Device
    var compact: Bool = false

    var body: some View {
        if !device.isPluginSupported("sftp") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                    Text("SFTP")
                        .font(.system(size: 11, weight: .semibold))
                }
                UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
            }
            .opacity(0.75)
        } else if let plugin = device.plugins["sftp"] as? SFTPPlugin {
            SFTPPluginPanel(device: device, plugin: plugin, compact: compact)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    StatusBadge(text: String(localized: "Disabled"), color: .secondary)
                    Text(String(format: String(localized: "SFTP plugin is disabled for %@."), device.name))
                        .font(.system(size: 11))
                }
                if !compact {
                    Text("Enable the SFTP plugin toggle above to request browsing from this device.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct SFTPPluginPanel: View {
    let device: Device
    @ObservedObject var plugin: SFTPPlugin
    let compact: Bool
    @State private var localMessage: String?
    @State private var localError: String?

    private var stateText: String {
        switch plugin.state {
        case .unavailable(let reason):
            return reason
        case .ready:
            return plugin.hasSession ? String(localized: "Session details received; ready to mount.") : String(localized: "Ready. Request browsing from the device.")
        case .mounting:
            return String(localized: "Mounting SFTP session…")
        case .mounted(let path):
            return String(format: String(localized: "Mounted at %@"), path)
        case .failed(let reason):
            return reason
        }
    }

    private var stateColor: Color {
        switch plugin.state {
        case .mounted: return .green
        case .mounting: return AppTheme.amber
        case .failed, .unavailable: return AppTheme.danger
        case .ready: return AppTheme.green
        }
    }

    private var stateBadge: String {
        switch plugin.state {
        case .unavailable: return String(localized: "Unavailable")
        case .ready: return plugin.hasSession ? String(localized: "Session ready") : String(localized: "Ready")
        case .mounting: return String(localized: "Mounting")
        case .mounted: return String(localized: "Mounted")
        case .failed: return String(localized: "Failed")
        }
    }

    private var mountedPath: String? {
        if case .mounted(let path) = plugin.state { return path }
        return nil
    }

    private var connected: Bool { device.connectionState == .paired }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(AppTheme.green)
                VStack(alignment: .leading, spacing: 1) {
                    Text("SFTP browsing")
                        .font(.system(size: 12, weight: .semibold))
                    Text(compact ? String(localized: "Request/mount state") : String(localized: "Mount the phone's SFTP session with optional sshfs/macFUSE"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusBadge(text: stateBadge, color: stateColor)
            }

            Text(stateText)
                .font(.system(size: 11))
                .foregroundStyle(plugin.state.isMounted ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)

            if plugin.sshfsPath == nil {
                BannerView(
                    icon: "exclamationmark.triangle.fill",
                    title: String(localized: "sshfs / macFUSE not found"),
                    message: String(format: String(localized: "SFTP mounts require macFUSE and sshfs. %@"), SFTPMessages.sshfsMissing),
                    tint: AppTheme.amber
                )
            }

            if let error = plugin.lastError, error != stateText {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message = localMessage {
                Text(message)
                    .font(.system(size: 10))
                    .foregroundStyle(AppTheme.green)
            }
            if let error = localError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(AppTheme.danger)
            }
            if let summary = plugin.sessionSummary, !compact {
                Text(String(format: String(localized: "Session: %@"), summary))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if !connected {
                Text(String(format: String(localized: "Connect %@ to request or mount SFTP browsing."), device.name))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Re-check sshfs") {
                    plugin.refreshState()
                    localMessage = plugin.sshfsPath != nil ? String(localized: "sshfs is available.") : nil
                    localError = nil
                }
                .controlSize(.small)

                Button("Request browsing") {
                    localMessage = nil
                    localError = nil
                    if !connected {
                        localError = String(format: String(localized: "Connect %@ before requesting SFTP browsing."), device.name)
                        return
                    }
                    plugin.requestBrowsing()
                    if plugin.sshfsPath == nil {
                        localError = SFTPMessages.sshfsMissing
                    } else {
                        localMessage = String(format: String(localized: "Browsing request sent to %@."), device.name)
                    }
                }
                .controlSize(.small)
                .disabled(!connected)

                Button("Mount") {
                    localMessage = nil
                    localError = nil
                    guard connected else {
                        localError = String(format: String(localized: "Connect %@ before mounting."), device.name)
                        return
                    }
                    plugin.mountSession()
                }
                .controlSize(.small)
                .disabled(!connected || plugin.sshfsPath == nil || !plugin.hasSession || plugin.isMounted)

                if plugin.isMounted {
                    Button("Unmount") {
                        localMessage = nil
                        localError = nil
                        plugin.unmount()
                    }
                    .controlSize(.small)

                    Button("Open in Finder") {
                        guard let path = mountedPath else { return }
                        let url = URL(fileURLWithPath: path)
                        if FileManager.default.fileExists(atPath: path) {
                            NSWorkspace.shared.open(url)
                        } else {
                            localError = String(localized: "Mount folder is not accessible yet.")
                        }
                    }
                    .controlSize(.small)
                }
            }
            .buttonStyle(.bordered)

            if !compact {
                Text("Mounts are confined to Application Support/Apfelbindung/SFTP. Credentials stay in memory only and are cleared on unmount or disconnect.")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(compact ? 0 : 8)
        .onAppear {
            if plugin.sshfsPath == nil && !plugin.isMounted {
                plugin.refreshState()
            }
        }
    }
}

// MARK: - Experimental Mac -> phone notifications

struct SendNotificationsPanelView: View {
    let device: Device
    @ObservedObject private var config = Config.shared
    @State private var outcomeMessage: String?
    @State private var outcomeIsError = false

    private var plugin: SendNotificationsPlugin? {
        device.plugins["sendnotifications"] as? SendNotificationsPlugin
    }

    private var canTest: Bool {
        plugin != nil
            && config.sendNotificationsEnabled(for: device.id)
            && device.connectionState == .paired
            && device.kdeConn?.running == true
    }

    var body: some View {
        if !device.isPluginSupported("sendnotifications") {
            UnsupportedFeatureCard(
                title: String(localized: "Send Mac notifications to phone"),
                message: device.unsupportedFeatureMessage,
                systemImage: "paperplane.fill"
            )
        } else {
            cardContent
        }
    }

    private var cardContent: some View {
        CardView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Send Mac notifications to phone")
                                .font(.system(size: 13, weight: .semibold))
                            StatusBadge(text: String(localized: "Experimental"), color: AppTheme.amber)
                        }
                        Text(String(format: String(localized: "For %@ · disabled by default"), device.name))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let plugin {
                        SendNotificationsPluginStatus(plugin: plugin)
                    }
                }

                if plugin == nil {
                    Text(String(format: String(localized: "The Send Notifications plugin is disabled for %@. Enable it in the plugin list above to send notifications."), device.name))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Toggle("Enable experimental Mac-to-phone notifications for this device", isOn: Binding(
                    get: { config.sendNotificationsEnabled(for: device.id) },
                    set: { on in
                        guard device.isPluginSupported("sendnotifications") else { return }
                        if let plugin {
                            plugin.setExperimentalEnabled(on)
                        } else {
                            config.setSendNotificationsEnabled(on, for: device.id)
                        }
                        outcomeMessage = nil
                        outcomeIsError = false
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel(String(format: String(localized: "Enable experimental Mac-to-phone notifications for %@"), device.name))

                BannerView(
                    icon: "exclamationmark.triangle.fill",
                    title: String(localized: "Experimental"),
                    message: OutgoingNotificationCodec.supportedSourcesExplanation,
                    tint: AppTheme.amber
                )

                Text(OutgoingNotificationCodec.disabledExplanation)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button("Send test notification") {
                        sendTestNotification()
                    }
                    .controlSize(.small)
                    .disabled(!canTest)

                    if !canTest {
                        Text(testDisabledReason)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .buttonStyle(.bordered)

                if let outcomeMessage {
                    Text(outcomeMessage)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(outcomeIsError ? AppTheme.danger : AppTheme.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var testDisabledReason: String {
        if plugin == nil { return String(localized: "Plugin disabled for this device.") }
        if !config.sendNotificationsEnabled(for: device.id) { return String(localized: "Turn on the experimental toggle first.") }
        if device.connectionState != .paired || device.kdeConn?.running != true {
            return String(localized: "Connect this device to send a test.")
        }
        return ""
    }

    private func sendTestNotification() {
        guard let plugin else {
            outcomeMessage = String(localized: "The Send Notifications plugin is disabled for this device.")
            outcomeIsError = true
            return
        }
        let outcome = plugin.postTestNotification()
        switch outcome {
        case .sent:
            outcomeMessage = String(format: String(localized: "Test notification sent to %@."), device.name)
            outcomeIsError = false
        case .suppressed(let reason):
            outcomeMessage = Self.message(for: reason)
            outcomeIsError = true
        case .failed(let reason):
            outcomeMessage = String(format: String(localized: "Could not send test notification: %@"), reason)
            outcomeIsError = true
        }
    }

    private static func message(for reason: SendNotificationsSuppressionReason) -> String {
        switch reason {
        case .unpaired:
            return String(localized: "Pair and connect this device before sending notifications.")
        case .disabled:
            return OutgoingNotificationCodec.disabledExplanation
        case .incomingEcho:
            return String(localized: "Refusing to echo an incoming phone notification back to the phone.")
        case .duplicate:
            return String(localized: "This notification was already sent.")
        case .invalid(let reason):
            return String(format: String(localized: "The test notification was invalid: %@"), OutgoingNotificationCodec.outcomeMessage(for: reason))
        }
    }
}

private struct SendNotificationsPluginStatus: View {
    @ObservedObject var plugin: SendNotificationsPlugin

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            StatusBadge(
                text: plugin.isAvailable ? String(localized: "Ready") : (plugin.isEnabled ? String(localized: "Waiting") : String(localized: "Off")),
                color: plugin.isAvailable ? .green : (plugin.isEnabled ? AppTheme.amber : .secondary)
            )
            if let lastSent = plugin.lastSentAt {
                Text(String(format: String(localized: "Last sent %@"), localizedRelativeDate(lastSent)))
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            if let error = plugin.lastError {
                Text(error)
                    .font(.system(size: 9))
                    .foregroundStyle(AppTheme.danger)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .frame(maxWidth: 180, alignment: .trailing)
            }
        }
    }
}

// MARK: - Notification app filters (preserved behavior)

struct NotificationAppsSettings: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared
    @ObservedObject var localization = LocalizationManager.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let apps = config.notificationApps(for: device.id)
        let packages = apps.keys.sorted {
            let comparison = (apps[$0] ?? $0).localizedStandardCompare(apps[$1] ?? $1)
            return comparison == .orderedSame ? $0 < $1 : comparison == .orderedAscending
        }
        let supported = device.isPluginSupported("notification")
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(String(format: String(localized: "Notification apps — %@"), device.name)).font(.headline)
                if !supported {
                    StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                }
            }
            if !supported {
                UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
                Spacer()
            } else {
                Text("Choose which apps can show notifications on this Mac. Apps appear here once they send a notification.")
                Text("To stop an app before it sends anything, change the notification plugin settings in KDE Connect on Android. macOS does not let Apfelbindung forward notifications from other Mac apps.")
                if packages.isEmpty {
                    Text("No apps seen yet.").foregroundStyle(.secondary)
                        .frame(maxHeight: .infinity)
                } else {
                    List(packages, id: \.self) { package in
                        Toggle(isOn: Binding(
                            get: { config.receivesNotifications(from: package, for: device.id) },
                            set: { enabled in
                                guard device.isPluginSupported("notification") else { return }
                                config.setReceivesNotifications(enabled, from: package, for: device.id)
                                if enabled {
                                    (device.plugins["notification"] as? NotificationPlugin)?.requestNotifications()
                                } else {
                                    NotificationStore.shared.hideNotifications(for: device.id, packageName: package)
                                }
                            }
                        )) {
                            VStack(alignment: .leading) {
                                Text(apps[package] ?? package)
                                if !package.hasPrefix("app:") {
                                    Text(package).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 450, height: 360)
        .environment(\.locale, localization.locale)
    }
}
