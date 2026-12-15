import SwiftUI
import AppKit

struct RemoteInputView: View {
    @ObservedObject var device: Device
    @ObservedObject var permissions = PermissionCenter.shared
    @ObservedObject var config = Config.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remote input & presenter")
                            .font(.system(size: 19, weight: .bold))
                        Text(String(format: String(localized: "%@ · events are sent to the focused Mac app"), device.name))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusPill(
                        icon: "hand.raised.fill",
                        text: accessibilityDisplayText(permissions.accessibility),
                        color: accessibilityDisplayColor(permissions.accessibility)
                    )
                }

                if !permissions.accessibility.canPostEvents {
                    BannerView(
                        icon: "exclamationmark.triangle.fill",
                        title: String(localized: "Accessibility permission required"),
                        message: String(localized: "Without this permission, mousepad, keyboard, presenter, digitizer, and input sharing cannot post events to the Mac. The UI shows the state and never simulates success."),
                        tint: AppTheme.amber
                    )
                    HStack(spacing: 8) {
                        Button("Request Access") { permissions.requestAccessibility() }
                        Button("Open System Settings") { permissions.openAccessibilitySettings() }
                        Button("Re-check") { refreshAll() }
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }
                if !permissions.inputMonitoringGranted {
                    BannerView(
                        icon: "keyboard",
                        title: String(localized: "Input Monitoring permission"),
                        message: String(localized: "Required only for Input Sharing (forwarding this Mac's keyboard and mouse with a listen-only event tap). Other remote input features do not need it."),
                        tint: AppTheme.amber
                    )
                    HStack(spacing: 8) {
                        Button("Request Input Monitoring") { permissions.requestInputMonitoring() }
                        Button("Open Input Monitoring Settings") { permissions.openInputMonitoringSettings() }
                        Button("Re-check") { refreshAll() }
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }

                LazyVGrid(columns: [GridItem(.flexible(), alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 14) {
                    MousepadKeyboardCard(device: device)
                    RemoteSystemStateCard(device: device)
                    DigitizerCard(device: device)
                    InputSharingCard(device: device)
                }

                PresenterSectionCard(device: device)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tint(AppTheme.green)
        .onAppear { refreshAll() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshAll()
        }
    }

    private func refreshAll() {
        permissions.refreshAll()
        refreshPluginPermissions()
    }

    private func refreshPluginPermissions() {
        (device.plugins["mousepad"] as? MousepadPlugin)?.refreshPermissionState()
        (device.plugins["remotekeyboard"] as? RemoteKeyboardPlugin)?.refreshPermissionState()
        (device.plugins["presenter"] as? PresenterPlugin)?.refreshPermissionState()
        (device.plugins["digitizer"] as? DigitizerPlugin)?.refreshPermissionState()
        (device.plugins["inputsharing"] as? InputSharingPlugin)?.refreshPermissionState()
    }
}

// MARK: - Mousepad, keyboard, presenter row

private struct MousepadKeyboardCard: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        let mousepadSupported = device.isPluginSupported("mousepad")
        let keyboardSupported = device.isPluginSupported("remotekeyboard")
        let presenterSupported = device.isPluginSupported("presenter")
        let anySupported = mousepadSupported || keyboardSupported || presenterSupported
        CardView {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mousepad & remote keyboard")
                            .font(.system(size: 13, weight: .semibold))
                        Text("kdeconnect.mousepad.request · remotekeyboard")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if anySupported {
                        StatusBadge(
                            text: device.connectionState == .paired ? String(localized: "Ready") : String(localized: "Offline"),
                            color: device.connectionState == .paired ? .green : .secondary
                        )
                    } else {
                        StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                    }
                }

                if !mousepadSupported {
                    UnsupportedInlineRow(device: device, title: String(localized: "Cursor, clicks and scroll"))
                } else if let mousepad = device.plugins["mousepad"] as? MousepadPlugin {
                    MousepadPluginRow(plugin: mousepad, isOnline: device.connectionState == .paired)
                } else {
                    Text("Mousepad is disabled for this device.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Divider()

                if !keyboardSupported {
                    UnsupportedInlineRow(device: device, title: String(localized: "Keyboard"))
                } else if let keyboard = device.plugins["remotekeyboard"] as? RemoteKeyboardPlugin {
                    RemoteKeyboardPluginRow(plugin: keyboard, isOnline: device.connectionState == .paired)
                } else {
                    Text("Remote Keyboard is disabled for this device.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Divider()

                PresenterInlineRow(device: device)
            }
        }
    }
}

private struct MousepadPluginRow: View {
    @ObservedObject var plugin: MousepadPlugin
    let isOnline: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Cursor, clicks and scroll")
                        .font(.system(size: 11, weight: .semibold))
                    StatusBadge(text: statusText, color: statusColor)
                }
                Text("Movement proportional to the active screen")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                if let activity = plugin.lastActivityAt {
                    Text(String(format: String(localized: "Last input %@"), localizedRelativeDate(activity)))
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
                if let error = plugin.lastError {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
        }
    }

    private var statusText: String {
        if !isOnline { return String(localized: "Offline") }
        if !plugin.accessibilityStatus.canPostEvents { return String(localized: "Needs Accessibility") }
        if plugin.lastActivityAt != nil { return String(localized: "Active") }
        return String(localized: "Ready")
    }

    private var statusColor: Color {
        if !isOnline { return .secondary }
        if !plugin.accessibilityStatus.canPostEvents { return AppTheme.amber }
        if plugin.lastActivityAt != nil { return .green }
        return .secondary
    }
}

private struct RemoteKeyboardPluginRow: View {
    @ObservedObject var plugin: RemoteKeyboardPlugin
    let isOnline: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Keyboard")
                        .font(.system(size: 11, weight: .semibold))
                    StatusBadge(text: statusText, color: statusColor)
                }
                Text("Unicode text and special keys")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                if let keyAt = plugin.lastKeyAt {
                    Text(String(format: String(localized: "Last key %@"), localizedRelativeDate(keyAt)))
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
                if let error = plugin.lastError {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
        }
    }

    private var statusText: String {
        if !isOnline { return String(localized: "Offline") }
        if !plugin.accessibilityStatus.canPostEvents { return String(localized: "Needs Accessibility") }
        if plugin.remoteKeyboardReady == false { return String(localized: "Not ready") }
        if plugin.lastKeyAt != nil { return String(localized: "Active") }
        return String(localized: "Ready")
    }

    private var statusColor: Color {
        if !isOnline { return .secondary }
        if !plugin.accessibilityStatus.canPostEvents { return AppTheme.amber }
        if plugin.remoteKeyboardReady == false { return AppTheme.amber }
        if plugin.lastKeyAt != nil { return .green }
        return .secondary
    }
}

private struct PresenterInlineRow: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        if !device.isPluginSupported("presenter") {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Presenter session")
                            .font(.system(size: 11, weight: .semibold))
                        StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                    }
                    UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
                }
                Spacer()
                Button("Open Window") { PresenterWindowManager.shared.open(deviceId: device.id) }
                    .controlSize(.small)
                    .disabled(true)
            }
            .opacity(0.78)
        } else if let plugin = device.plugins["presenter"] as? PresenterPlugin {
            PresenterInlineObserved(device: device, plugin: plugin)
        } else {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Presenter session")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Presenter plugin is disabled for this device.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open Window") { PresenterWindowManager.shared.open(deviceId: device.id) }
                    .controlSize(.small)
                    .disabled(true)
            }
        }
    }
}

private struct PresenterInlineObserved: View {
    @ObservedObject var device: Device
    @ObservedObject var plugin: PresenterPlugin

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Presenter session")
                        .font(.system(size: 11, weight: .semibold))
                    StatusBadge(
                        text: plugin.isSessionActive ? String(localized: "Active") : String(localized: "Idle"),
                        color: plugin.isSessionActive ? .green : .secondary
                    )
                }
                if let action = plugin.lastAction {
                    Text(String(format: String(localized: "Last action: %@"), action.displayTitle))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else {
                    Text("Arrows, Page Up/Down and F5 from the phone")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                if let error = plugin.lastError {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.amber)
                        .lineLimit(2)
                }
            }
            Spacer()
            Button("Open Window") {
                PresenterWindowManager.shared.open(deviceId: device.id)
            }
            .controlSize(.small)
            .accessibilityLabel(String(format: String(localized: "Open presenter window for %@"), device.name))
        }
    }
}

// MARK: - System state card

private struct RemoteSystemStateCard: View {
    @ObservedObject var device: Device
    @ObservedObject var permissions = PermissionCenter.shared
    @ObservedObject var input = InputEventController.shared
    @ObservedObject var inhibit = ScreensaverInhibitController.shared
    @ObservedObject var config = Config.shared

    var body: some View {
        CardView {
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("System state")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Observable in UI and logs without sensitive data")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                stateRow(String(localized: "Accessibility")) {
                    StatusBadge(text: accessibilityDisplayText(permissions.accessibility), color: accessibilityDisplayColor(permissions.accessibility))
                }
                stateRow(String(localized: "Input Monitoring")) {
                    StatusBadge(
                        text: permissions.inputMonitoringGranted ? String(localized: "Granted") : String(localized: "Not granted"),
                        color: permissions.inputMonitoringGranted ? .green : AppTheme.amber
                    )
                }
                stateRow(String(localized: "Remote input")) {
                    if input.lastActivityAt != nil, inhibit.isRemoteInputActive {
                        StatusBadge(text: String(localized: "Active"), color: .green)
                    } else if let last = input.lastActivityAt {
                        Text(String(format: String(localized: "Last input %@"), localizedRelativeDate(last)))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    } else {
                        StatusBadge(text: String(localized: "No events"), color: .secondary)
                    }
                }
                stateRow(String(localized: "Screensaver")) {
                    VStack(alignment: .trailing, spacing: 2) {
                        StatusBadge(
                            text: inhibit.isAssertionActive ? String(localized: "Inhibited") : String(localized: "Inactive"),
                            color: inhibit.isAssertionActive ? .green : .secondary
                        )
                        Text(String(format: String(localized: "IOPMAssertion · %lld active"), inhibit.activeRemoteInputCount))
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                }
                if let error = inhibit.lastAssertionError {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                stateRow(String(localized: "Input sharing")) {
                    InputSharingInlineStatus(device: device)
                }
                stateRow(String(localized: "Device")) {
                    Text(String(format: String(localized: "%@ · %@"), device.name, connectionStateLabel(for: device)))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let error = input.lastError {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 6) {
                    Button("Accessibility…") { permissions.openAccessibilitySettings() }
                        .accessibilityLabel("Open Accessibility settings")
                    Button("Input Monitoring…") { permissions.openInputMonitoringSettings() }
                        .accessibilityLabel("Open Input Monitoring settings")
                    Button("Re-check") {
                        permissions.refreshAll()
                        input.refreshPermissionStatus()
                    }
                    Spacer()
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }
        }
    }

    private func stateRow<Content: View>(_ label: String, @ViewBuilder value: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 104, alignment: .leading)
            Spacer(minLength: 0)
            value()
        }
    }
}

private struct InputSharingInlineStatus: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        if !device.isPluginSupported("inputsharing") {
            StatusBadge(text: String(localized: "Not supported"), color: .secondary)
        } else if let plugin = device.plugins["inputsharing"] as? InputSharingPlugin {
            InputSharingInlineObserved(plugin: plugin)
        } else {
            StatusBadge(text: String(localized: "Disabled"), color: .secondary)
        }
    }
}

private struct InputSharingInlineObserved: View {
    @ObservedObject var plugin: InputSharingPlugin

    var body: some View {
        StatusBadge(
            text: plugin.isSharingEnabled ? (plugin.isCapturing ? String(localized: "Sharing") : String(localized: "Active")) : (plugin.isRemoteControlActive ? String(localized: "Remote control") : String(localized: "Off")),
            color: plugin.isSharingEnabled || plugin.isRemoteControlActive ? .green : .secondary
        )
    }
}

// MARK: - Digitizer card

private struct DigitizerCard: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        if !device.isPluginSupported("digitizer") {
            UnsupportedFeatureCard(
                title: String(localized: "Digitizer (pen / tablet)"),
                message: device.unsupportedFeatureMessage
            )
        } else if let plugin = device.plugins["digitizer"] as? DigitizerPlugin {
            DigitizerObservedContent(plugin: plugin, isOnline: device.connectionState == .paired)
        } else {
            CardView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Digitizer (pen / tablet)")
                        .font(.system(size: 13, weight: .semibold))
                    Text(String(format: String(localized: "Digitizer plugin is disabled for %@. Enable it in the plugin list."), device.name))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct DigitizerObservedContent: View {
    @ObservedObject var plugin: DigitizerPlugin
    let isOnline: Bool

    var body: some View {
        CardView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Digitizer (pen / tablet)")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Absolute coordinates + pressure/click · requires Accessibility")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusBadge(
                        text: plugin.isSessionActive ? String(localized: "Session active") : String(localized: "Inactive"),
                        color: plugin.isSessionActive ? .green : .secondary
                    )
                }

                if !plugin.accessibilityStatus.canPostEvents {
                    BannerView(
                        icon: "exclamationmark.triangle.fill",
                        title: String(localized: "Accessibility required"),
                        message: plugin.accessibilityStatus.actionMessage,
                        tint: AppTheme.amber
                    )
                } else if !isOnline {
                    Text("Connect the device to receive digitizer sessions.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    StatusBadge(text: String(format: String(localized: "Tool: %@"), digitizerToolLabel(plugin.activeTool)), color: .secondary)
                    if plugin.isTouching {
                        StatusBadge(text: String(localized: "Touching"), color: AppTheme.green)
                    }
                    if plugin.isToolActive {
                        StatusBadge(text: String(localized: "In range"), color: AppTheme.green)
                    }
                    Spacer()
                    Button("Re-check") {
                        plugin.refreshPermissionState()
                    }
                    .controlSize(.small)
                }

                if let point = plugin.lastPoint {
                    let pressureText = plugin.lastPressure.map { String(format: "%.2f", $0) } ?? "—"
                    Text(String(format: String(localized: "Last point: x %.3f · y %.3f · pressure %@"), point.normalizedX, point.normalizedY, pressureText))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("No digitizer point received yet.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                if let reason = plugin.lastRejectReason {
                    Text(String(format: String(localized: "Last packet rejected: %@"), digitizerRejectText(reason)))
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error = plugin.lastError {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func digitizerRejectText(_ reason: DigitizerRejectReason) -> String {
        switch reason {
        case .missingAction: return String(localized: "missing action")
        case .unknownAction: return String(localized: "unknown action")
        case .invalidDimensions: return String(localized: "invalid dimensions")
        case .invalidResolution: return String(localized: "invalid resolution")
        case .noSession: return String(localized: "no active session")
        case .empty: return String(localized: "empty packet")
        case .malformed: return String(localized: "malformed packet")
        case .nonFinite: return String(localized: "non-finite coordinate")
        case .outOfRange: return String(localized: "coordinate out of range")
        case .partialCoordinates: return String(localized: "partial coordinates")
        case .invalidPressure: return String(localized: "invalid pressure")
        case .invalidTool: return String(localized: "invalid tool")
        case .invalidState: return String(localized: "invalid state")
        }
    }
}

// MARK: - Input sharing card

private struct InputSharingCard: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        if !device.isPluginSupported("inputsharing") {
            if let plugin = device.plugins["inputsharing"] as? InputSharingPlugin {
                InputSharingObservedContent(device: device, plugin: plugin)
            } else {
                CardView {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top) {
                            Text("Input sharing")
                                .font(.system(size: 13, weight: .semibold))
                            Spacer()
                            StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                        }
                        UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
                    }
                    .opacity(0.78)
                }
            }
        } else if let plugin = device.plugins["inputsharing"] as? InputSharingPlugin {
            InputSharingObservedContent(device: device, plugin: plugin)
        } else {
            CardView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Input sharing")
                        .font(.system(size: 13, weight: .semibold))
                    Text(String(format: String(localized: "Input Sharing plugin is disabled for %@. Enable it in the plugin list to share keyboard and mouse."), device.name))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct InputSharingObservedContent: View {
    @ObservedObject var device: Device
    @ObservedObject var plugin: InputSharingPlugin
    @ObservedObject var permissions = PermissionCenter.shared
    @State private var killSwitchMessage: String?
    @State private var localError: String?

    private var isOnline: Bool { device.connectionState == .paired }
    private var isSupported: Bool { device.isPluginSupported("inputsharing") }

    var body: some View {
        CardView {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Input sharing")
                            .font(.system(size: 13, weight: .semibold))
                        Text(String(format: String(localized: "Share this Mac's keyboard and mouse with %@"), device.name))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if isSupported {
                        StatusBadge(
                            text: plugin.isCapturing ? String(localized: "Sharing") : (plugin.isSharingEnabled ? String(localized: "Active") : (plugin.isRemoteControlActive ? String(localized: "Remote control") : String(localized: "Off"))),
                            color: plugin.isSharingEnabled || plugin.isRemoteControlActive ? .green : .secondary
                        )
                    } else {
                        StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                    }
                }

                if !isSupported {
                    UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
                        .opacity(0.85)
                }
                if !isOnline && isSupported {
                    Text(String(format: String(localized: "Connect %@ before enabling input sharing."), device.name))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                if !permissions.accessibility.canPostEvents {
                    BannerView(
                        icon: "exclamationmark.triangle.fill",
                        title: String(localized: "Accessibility + Input Monitoring required"),
                        message: String(localized: "Input sharing needs both Accessibility and Input Monitoring. No events are captured until both are granted."),
                        tint: AppTheme.amber
                    )
                    HStack(spacing: 8) {
                        Button("Request Accessibility") { permissions.requestAccessibility() }
                        Button("Request Input Monitoring") { permissions.requestInputMonitoring() }
                        Button("Open Settings") { permissions.openAccessibilitySettings() }
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                } else if !permissions.inputMonitoringGranted {
                    BannerView(
                        icon: "keyboard",
                        title: String(localized: "Input Monitoring required"),
                        message: String(format: String(localized: "The listen-only event tap needs Input Monitoring permission. %@"), InputCapturePermission.listenAccessRequired.message),
                        tint: AppTheme.amber
                    )
                    HStack(spacing: 8) {
                        Button("Request") { permissions.requestInputMonitoring() }
                            .accessibilityLabel("Request Input Monitoring")
                        Button("Open Settings") { permissions.openInputMonitoringSettings() }
                            .accessibilityLabel("Open Input Monitoring Settings")
                        Button("Re-check") { permissions.refreshAll(); plugin.refreshPermissionState() }
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }

                Toggle("Share keyboard and mouse with this device", isOn: Binding(
                    get: { plugin.isSharingEnabled },
                    set: { enabled in
                        guard device.isPluginSupported("inputsharing") else { return }
                        killSwitchMessage = nil
                        localError = nil
                        plugin.setSharingEnabled(enabled)
                        if !enabled {
                            killSwitchMessage = String(localized: "Input sharing disabled.")
                        }
                        permissions.refreshAll()
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!isOnline || !isSupported)
                .accessibilityLabel(String(format: String(localized: "Share keyboard and mouse with %@"), device.name))
                .opacity(isSupported ? 1 : 0.55)

                if let error = plugin.lastError ?? localError {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let message = killSwitchMessage {
                    Text(message)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.green)
                }

                Text("Disabling, disconnecting, or receiving a stop request releases event capture immediately and returns control to the Mac.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let activity = plugin.lastActivityAt {
                    Text(String(format: String(localized: "Last shared input %@"), localizedRelativeDate(activity)))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }

                HStack(spacing: 8) {
                    Button("Kill Switch: Release Input") {
                        engageKillSwitch()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.danger)
                    .accessibilityLabel("Kill switch: stop input sharing and release input capture")
                    Button("Re-check") {
                        permissions.refreshAll()
                        plugin.refreshPermissionState()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private func engageKillSwitch() {
        for device in DeviceManager.shared.devices.values {
            (device.plugins["inputsharing"] as? InputSharingPlugin)?.setSharingEnabled(false)
        }
        InputCaptureController.stopAllActiveControllers()
        InputEventController.shared.stopAllRemoteInput()
        plugin.refreshPermissionState()
        permissions.refreshAll()
        localError = nil
        killSwitchMessage = String(localized: "Input sharing stopped; control returned to the Mac.")
    }
}

// MARK: - Presenter card

private struct PresenterSectionCard: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        let supported = device.isPluginSupported("presenter")
        CardView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Presenter")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Slide navigation from the phone and a local presenter status window")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !supported {
                        StatusBadge(text: String(localized: "Not supported"), color: .secondary)
                    } else if let plugin = device.plugins["presenter"] as? PresenterPlugin {
                        StatusBadge(
                            text: plugin.isSessionActive ? String(localized: "Active") : String(localized: "Idle"),
                            color: plugin.isSessionActive ? .green : .secondary
                        )
                    } else {
                        StatusBadge(text: String(localized: "Disabled"), color: .secondary)
                    }
                }

                if !supported {
                    UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
                        .opacity(0.85)
                } else if let plugin = device.plugins["presenter"] as? PresenterPlugin {
                    PresenterSectionObserved(device: device, plugin: plugin)
                } else {
                    Text("Presenter plugin is disabled for this device. Enable it in the plugin list to open the presenter window and receive slide controls.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .opacity(supported ? 1 : 0.82)
    }
}

private struct PresenterSectionObserved: View {
    @ObservedObject var device: Device
    @ObservedObject var plugin: PresenterPlugin
    @ObservedObject var accessibility = AccessibilityPermission.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    if let action = plugin.lastAction {
                        Text(String(format: String(localized: "Current action: %@"), action.displayTitle))
                            .font(.system(size: 11, weight: .medium))
                    } else {
                        Text("No presenter action received yet.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    if let date = plugin.lastActionDate, plugin.isSessionActive {
                        Text(String(format: String(localized: "Last action %@"), localizedRelativeDate(date)))
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                    if let error = plugin.lastError {
                        Text(error)
                            .font(.system(size: 10))
                            .foregroundStyle(AppTheme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if device.connectionState != .paired {
                        Text(String(format: String(localized: "%@ is not connected; the presenter window will explain that controls are unavailable."), device.name))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Open Presenter Window") {
                    PresenterWindowManager.shared.open(deviceId: device.id)
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.green)
            }
            if !accessibility.status.canPostEvents {
                Text("Accessibility is required before presenter keys can be delivered. The window lets you request or open System Settings and exit locally.")
                    .font(.system(size: 10))
                    .foregroundStyle(AppTheme.amber)
            }
        }
    }
}

private func digitizerToolLabel(_ tool: DigitizerTool) -> String {
    switch tool {
    case .pen: return String(localized: "Pen")
    case .rubber: return String(localized: "Rubber")
    }
}

private struct UnsupportedInlineRow: View {
    @ObservedObject var device: Device
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                StatusBadge(text: String(localized: "Not supported"), color: .secondary)
            }
            UnsupportedFeatureNotice(message: device.unsupportedFeatureMessage)
        }
        .opacity(0.78)
    }
}
