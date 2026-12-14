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
                        Text("\(device.name) · events are sent to the focused Mac app")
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
                        title: "Accessibility permission required",
                        message: "Without this permission, mousepad, keyboard, presenter, digitizer, and input sharing cannot post events to the Mac. The UI shows the state and never simulates success.",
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
                        title: "Input Monitoring permission",
                        message: "Required only for Input Sharing (forwarding this Mac's keyboard and mouse with a listen-only event tap). Other remote input features do not need it.",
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
                    StatusBadge(
                        text: device.connectionState == .paired ? "Ready" : "Offline",
                        color: device.connectionState == .paired ? .green : .secondary
                    )
                }

                if let mousepad = device.plugins["mousepad"] as? MousepadPlugin {
                    MousepadPluginRow(plugin: mousepad, isOnline: device.connectionState == .paired)
                } else {
                    Text("Mousepad is disabled for this device.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Divider()

                if let keyboard = device.plugins["remotekeyboard"] as? RemoteKeyboardPlugin {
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
                    Text("Last input \(activity, style: .relative)")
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
        if !isOnline { return "Offline" }
        if !plugin.accessibilityStatus.canPostEvents { return "Needs Accessibility" }
        if plugin.lastActivityAt != nil { return "Active" }
        return "Ready"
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
                    Text("Last key \(keyAt, style: .relative)")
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
        if !isOnline { return "Offline" }
        if !plugin.accessibilityStatus.canPostEvents { return "Needs Accessibility" }
        if plugin.remoteKeyboardReady == false { return "Not ready" }
        if plugin.lastKeyAt != nil { return "Active" }
        return "Ready"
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
        if let plugin = device.plugins["presenter"] as? PresenterPlugin {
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
                        text: plugin.isSessionActive ? "Active" : "Idle",
                        color: plugin.isSessionActive ? .green : .secondary
                    )
                }
                if let action = plugin.lastAction {
                    Text("Last action: \(action.displayTitle)")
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
            .accessibilityLabel("Open presenter window for \(device.name)")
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

                stateRow("Accessibility") {
                    StatusBadge(text: accessibilityDisplayText(permissions.accessibility), color: accessibilityDisplayColor(permissions.accessibility))
                }
                stateRow("Input Monitoring") {
                    StatusBadge(
                        text: permissions.inputMonitoringGranted ? "Granted" : "Not granted",
                        color: permissions.inputMonitoringGranted ? .green : AppTheme.amber
                    )
                }
                stateRow("Remote input") {
                    if input.lastActivityAt != nil, inhibit.isRemoteInputActive {
                        StatusBadge(text: "Active", color: .green)
                    } else if let last = input.lastActivityAt {
                        Text("Last input \(last, style: .relative)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    } else {
                        StatusBadge(text: "No events", color: .secondary)
                    }
                }
                stateRow("Screensaver") {
                    VStack(alignment: .trailing, spacing: 2) {
                        StatusBadge(
                            text: inhibit.isAssertionActive ? "Inhibited" : "Inactive",
                            color: inhibit.isAssertionActive ? .green : .secondary
                        )
                        Text("IOPMAssertion · \(inhibit.activeRemoteInputCount) active")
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
                stateRow("Input sharing") {
                    InputSharingInlineStatus(device: device)
                }
                stateRow("Device") {
                    Text("\(device.name) · \(connectionStateLabel(for: device))")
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
        if let plugin = device.plugins["inputsharing"] as? InputSharingPlugin {
            InputSharingInlineObserved(plugin: plugin)
        } else {
            StatusBadge(text: "Disabled", color: .secondary)
        }
    }
}

private struct InputSharingInlineObserved: View {
    @ObservedObject var plugin: InputSharingPlugin

    var body: some View {
        StatusBadge(
            text: plugin.isSharingEnabled ? (plugin.isCapturing ? "Sharing" : "Active") : (plugin.isRemoteControlActive ? "Remote control" : "Off"),
            color: plugin.isSharingEnabled || plugin.isRemoteControlActive ? .green : .secondary
        )
    }
}

// MARK: - Digitizer card

private struct DigitizerCard: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        if let plugin = device.plugins["digitizer"] as? DigitizerPlugin {
            DigitizerObservedContent(plugin: plugin, isOnline: device.connectionState == .paired)
        } else {
            CardView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Digitizer (pen / tablet)")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Digitizer plugin is disabled for \(device.name). Enable it in the plugin list.")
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
                        text: plugin.isSessionActive ? "Session active" : "Inactive",
                        color: plugin.isSessionActive ? .green : .secondary
                    )
                }

                if !plugin.accessibilityStatus.canPostEvents {
                    BannerView(
                        icon: "exclamationmark.triangle.fill",
                        title: "Accessibility required",
                        message: plugin.accessibilityStatus.actionMessage,
                        tint: AppTheme.amber
                    )
                } else if !isOnline {
                    Text("Connect the device to receive digitizer sessions.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    StatusBadge(text: "Tool: \(plugin.activeTool.rawValue)", color: .secondary)
                    if plugin.isTouching {
                        StatusBadge(text: "Touching", color: AppTheme.green)
                    }
                    if plugin.isToolActive {
                        StatusBadge(text: "In range", color: AppTheme.green)
                    }
                    Spacer()
                    Button("Re-check") {
                        plugin.refreshPermissionState()
                    }
                    .controlSize(.small)
                }

                if let point = plugin.lastPoint {
                    let pressureText = plugin.lastPressure.map { String(format: "%.2f", $0) } ?? "—"
                    Text(String(format: "Last point: x %.3f · y %.3f · pressure %@", point.normalizedX, point.normalizedY, pressureText))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("No digitizer point received yet.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                if let reason = plugin.lastRejectReason {
                    Text("Last packet rejected: \(digitizerRejectText(reason))")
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
        case .missingAction: return "missing action"
        case .unknownAction: return "unknown action"
        case .invalidDimensions: return "invalid dimensions"
        case .invalidResolution: return "invalid resolution"
        case .noSession: return "no active session"
        case .empty: return "empty packet"
        case .malformed: return "malformed packet"
        case .nonFinite: return "non-finite coordinate"
        case .outOfRange: return "coordinate out of range"
        case .partialCoordinates: return "partial coordinates"
        case .invalidPressure: return "invalid pressure"
        case .invalidTool: return "invalid tool"
        case .invalidState: return "invalid state"
        }
    }
}

// MARK: - Input sharing card

private struct InputSharingCard: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
        if let plugin = device.plugins["inputsharing"] as? InputSharingPlugin {
            InputSharingObservedContent(device: device, plugin: plugin)
        } else {
            CardView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Input sharing")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Input Sharing plugin is disabled for \(device.name). Enable it in the plugin list to share keyboard and mouse.")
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

    var body: some View {
        CardView {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Input sharing")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Share this Mac's keyboard and mouse with \(device.name)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusBadge(
                        text: plugin.isCapturing ? "Sharing" : (plugin.isSharingEnabled ? "Active" : (plugin.isRemoteControlActive ? "Remote control" : "Off")),
                        color: plugin.isSharingEnabled || plugin.isRemoteControlActive ? .green : .secondary
                    )
                }

                if !isOnline {
                    Text("Connect \(device.name) before enabling input sharing.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                if !permissions.accessibility.canPostEvents {
                    BannerView(
                        icon: "exclamationmark.triangle.fill",
                        title: "Accessibility + Input Monitoring required",
                        message: "Input sharing needs both Accessibility and Input Monitoring. No events are captured until both are granted.",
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
                        title: "Input Monitoring required",
                        message: "The listen-only event tap needs Input Monitoring permission. \(InputCapturePermission.listenAccessRequired.message)",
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
                        killSwitchMessage = nil
                        localError = nil
                        plugin.setSharingEnabled(enabled)
                        if !enabled {
                            killSwitchMessage = "Input sharing disabled."
                        }
                        permissions.refreshAll()
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!isOnline)
                .accessibilityLabel("Share keyboard and mouse with \(device.name)")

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
                    Text("Last shared input \(activity, style: .relative)")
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
        killSwitchMessage = "Input sharing stopped; control returned to the Mac."
    }
}

// MARK: - Presenter card

private struct PresenterSectionCard: View {
    @ObservedObject var device: Device
    @ObservedObject private var config = Config.shared

    var body: some View {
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
                    if let plugin = device.plugins["presenter"] as? PresenterPlugin {
                        StatusBadge(
                            text: plugin.isSessionActive ? "Active" : "Idle",
                            color: plugin.isSessionActive ? .green : .secondary
                        )
                    } else {
                        StatusBadge(text: "Disabled", color: .secondary)
                    }
                }

                if let plugin = device.plugins["presenter"] as? PresenterPlugin {
                    PresenterSectionObserved(device: device, plugin: plugin)
                } else {
                    Text("Presenter plugin is disabled for this device. Enable it in the plugin list to open the presenter window and receive slide controls.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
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
                        Text("Current action: \(action.displayTitle)")
                            .font(.system(size: 11, weight: .medium))
                    } else {
                        Text("No presenter action received yet.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    if let date = plugin.lastActionDate, plugin.isSessionActive {
                        Text("Last action \(date, style: .relative)")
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
                        Text("\(device.name) is not connected; the presenter window will explain that controls are unavailable.")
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
