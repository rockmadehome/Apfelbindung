import SwiftUI
import AppKit
import Combine
import CoreGraphics
import UserNotifications

// MARK: - Central permission state (preflight only, explicit user requests)

@MainActor
final class PermissionCenter: ObservableObject {
    static let shared = PermissionCenter()

    @Published private(set) var accessibility: AccessibilityPermissionStatus
    @Published private(set) var inputMonitoringGranted: Bool
    @Published private(set) var contacts: ContactsAuthorizationState
    @Published private(set) var screenRecordingGranted: Bool
    @Published private(set) var notificationStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var notificationChecked = false

    private var cancellables = Set<AnyCancellable>()
    private let inputCapture = InputCaptureController()

    private init() {
        self.accessibility = AccessibilityPermission.shared.status
        self.inputMonitoringGranted = CGPreflightListenEventAccess()
        self.contacts = ContactsService.shared.authorizationState
        self.screenRecordingGranted = CGPreflightScreenCaptureAccess()

        AccessibilityPermission.shared.$status
            .receive(on: RunLoop.main)
            .sink { [weak self] status in self?.accessibility = status }
            .store(in: &cancellables)

        ContactsService.shared.$authorizationState
            .receive(on: RunLoop.main)
            .sink { [weak self] state in self?.contacts = state }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAll()
            }
        }

        // Preflight as soon as the center exists so UI opened while the app is
        // already active never shows a stale "Not requested" state. This only
        // reads settings and never triggers a prompt.
        refreshNotifications()
    }

    /// Refreshes every permission state without prompting.
    func refreshAll() {
        refreshCoreGraphics()
        ContactsService.shared.refreshIfAuthorized()
        contacts = ContactsService.shared.authorizationState
        refreshNotifications()
    }

    func refreshCoreGraphics() {
        AccessibilityPermission.shared.refresh()
        accessibility = AccessibilityPermission.shared.status
        _ = inputCapture.currentPermission(requestListenAccessIfNeeded: false)
        inputMonitoringGranted = CGPreflightListenEventAccess()
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
    }

    func refreshNotifications() {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            Task { @MainActor in
                self?.notificationStatus = settings.authorizationStatus
                self?.notificationChecked = true
            }
        }
    }

    // MARK: Explicit user-initiated requests

    func requestAccessibility() {
        accessibility = AccessibilityPermission.shared.requestAccess()
    }

    func openAccessibilitySettings() {
        _ = AccessibilityPermission.shared.openSystemSettings()
    }

    func requestInputMonitoring() {
        NSApp.activate(ignoringOtherApps: true)
        _ = CGRequestListenEventAccess()
        _ = inputCapture.currentPermission(requestListenAccessIfNeeded: false)
        inputMonitoringGranted = CGPreflightListenEventAccess()
        AccessibilityPermission.shared.refresh()
        accessibility = AccessibilityPermission.shared.status
        let granted = inputMonitoringGranted
        KLog.log("[Permissions] Input Monitoring request result: \(granted ? "granted" : "not granted")")
        if PermissionRequestPolicy.shouldOpenSettings(afterGranted: granted) {
            let delay = PermissionRequestPolicy.settingsOpenDelay
            Task { @MainActor [weak self] in
                if delay > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                }
                guard let self else { return }
                self.inputMonitoringGranted = CGPreflightListenEventAccess()
                if !self.inputMonitoringGranted {
                    self.openInputMonitoringSettings()
                }
            }
        }
    }

    func openInputMonitoringSettings() {
        openSettingsURL(PermissionRequestPolicy.inputMonitoringSettingsURLString)
    }

    func requestContacts() {
        Task { @MainActor [weak self] in
            let state = await ContactsService.shared.requestAccessAndRefresh()
            self?.contacts = state
        }
    }

    func openContactsSettings() {
        openSettingsURL("x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")
    }

    func openScreenRecordingSettings() {
        openSettingsURL("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshNotifications()
            }
        }
    }

    func openNotificationSettings() {
        openSettingsURL("x-apple.systempreferences:com.apple.Notifications-Settings")
    }

    private func openSettingsURL(_ string: String) {
        guard let url = URL(string: string) else { return }
        if !NSWorkspace.shared.open(url) {
            KLog.log("[Permissions] Could not open System Settings URL", level: .warn)
        }
    }
}

// MARK: - Display helpers

func accessibilityDisplayText(_ status: AccessibilityPermissionStatus) -> String {
    switch status {
    case .granted: return String(localized: "Granted")
    case .denied: return String(localized: "Denied")
    case .notDetermined: return String(localized: "Not granted")
    }
}

func accessibilityDisplayColor(_ status: AccessibilityPermissionStatus) -> Color {
    status.canPostEvents ? .green : AppTheme.amber
}

func contactsDisplayText(_ state: ContactsAuthorizationState) -> String {
    switch state {
    case .authorized: return String(localized: "Granted")
    case .denied: return String(localized: "Denied")
    case .restricted: return String(localized: "Restricted")
    case .notDetermined: return String(localized: "Optional · not granted")
    }
}

func contactsDisplayColor(_ state: ContactsAuthorizationState) -> Color {
    state == .authorized ? .green : AppTheme.amber
}

func notificationAuthorizationGranted(_ status: UNAuthorizationStatus) -> Bool {
    NotificationPermissionState(rawValue: status.rawValue).isGranted
}

func notificationDisplayText(_ status: UNAuthorizationStatus) -> String {
    switch NotificationPermissionState(rawValue: status.rawValue) {
    case .granted: return String(localized: "Granted")
    case .denied: return String(localized: "Denied")
    case .notDetermined: return String(localized: "Not requested")
    case .unknown: return String(localized: "Unknown")
    }
}

func notificationDisplayColor(_ status: UNAuthorizationStatus) -> Color {
    switch NotificationPermissionState(rawValue: status.rawValue) {
    case .granted: return .green
    case .denied: return AppTheme.danger
    default: return AppTheme.amber
    }
}

// MARK: - Permissions settings panel (prototype 04)

struct PermissionsPanelView: View {
    @ObservedObject var permissions = PermissionCenter.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Permissions & onboarding")
                            .font(.system(size: 16, weight: .bold))
                        Text("Each permission explains why it is needed. The app remains usable when optional permissions are denied.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Re-check all") { permissions.refreshAll() }
                        .controlSize(.small)
                }

                PermissionCard(
                    icon: "bell.badge.fill",
                    title: String(localized: "Notifications"),
                    statusText: notificationDisplayText(permissions.notificationStatus),
                    statusColor: notificationDisplayColor(permissions.notificationStatus),
                    why: String(localized: "Shows mirrored phone notifications and call alerts on this Mac. Onboarding covers OTP/SMS visibility on Android 15+."),
                    actions: {
                        AnyView(HStack(spacing: 8) {
                            if permissions.notificationStatus == .notDetermined {
                                Button("Allow Notifications") { permissions.requestNotifications() }
                            }
                            Button("Open Settings") { permissions.openNotificationSettings() }
                            Button("Re-check") { permissions.refreshNotifications() }
                        })
                    }
                )

                PermissionCard(
                    icon: "cursorarrow.rays",
                    title: String(localized: "Accessibility"),
                    statusText: accessibilityDisplayText(permissions.accessibility),
                    statusColor: accessibilityDisplayColor(permissions.accessibility),
                    why: String(localized: "Required for remote mousepad and keyboard input, presenter keys, digitizer input, and input sharing. Without this permission events are not posted and no success is simulated."),
                    actions: {
                        AnyView(HStack(spacing: 8) {
                            if !permissions.accessibility.canPostEvents {
                                Button("Request Access") { permissions.requestAccessibility() }
                            }
                            Button("Open System Settings") { permissions.openAccessibilitySettings() }
                            Button("Re-check") { permissions.refreshAll() }
                        })
                    }
                )

                PermissionCard(
                    icon: "keyboard.fill",
                    title: String(localized: "Input Monitoring"),
                    statusText: permissions.inputMonitoringGranted ? String(localized: "Granted") : String(localized: "Not granted"),
                    statusColor: permissions.inputMonitoringGranted ? .green : AppTheme.amber,
                    why: String(localized: "Required only for Input Sharing (forwarding this Mac's keyboard and mouse to a paired device using a listen-only event tap). Remote mousepad, keyboard, presenter, and digitizer do not need it."),
                    actions: {
                        AnyView(HStack(spacing: 8) {
                            if !permissions.inputMonitoringGranted {
                                Button("Request Input Monitoring") { permissions.requestInputMonitoring() }
                            }
                            Button("Open System Settings") { permissions.openInputMonitoringSettings() }
                            Button("Re-check") { permissions.refreshAll() }
                        })
                    }
                )

                PermissionCard(
                    icon: "person.crop.circle.fill",
                    title: String(localized: "Contacts"),
                    statusText: contactsDisplayText(permissions.contacts),
                    statusColor: contactsDisplayColor(permissions.contacts),
                    why: String(localized: "Optional. Lets paired devices request your Mac contacts and resolves contact names in SMS and notifications. Without access the app keeps working and shows phone numbers."),
                    actions: {
                        AnyView(HStack(spacing: 8) {
                            if permissions.contacts == .notDetermined {
                                Button("Allow Contacts") { permissions.requestContacts() }
                            }
                            Button("Open System Settings") { permissions.openContactsSettings() }
                            Button("Re-check") { permissions.refreshAll() }
                        })
                    }
                )

                PermissionCard(
                    icon: "display",
                    title: String(localized: "Screen Recording"),
                    statusText: permissions.screenRecordingGranted ? String(localized: "Granted") : String(localized: "Optional · not granted"),
                    statusColor: permissions.screenRecordingGranted ? .green : .secondary,
                    why: String(localized: "Only needed if presenter screen preview is enabled. Core presenter control sends slide/navigation key events and uses a status window, so it works without Screen Recording."),
                    actions: {
                        AnyView(HStack(spacing: 8) {
                            Button("Open System Settings") { permissions.openScreenRecordingSettings() }
                            Button("Re-check") { permissions.refreshAll() }
                        })
                    }
                )

                Text("The app never prompts for these permissions automatically at launch. Request or open System Settings from a step or button when you are ready.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .onAppear { permissions.refreshAll() }
    }
}

struct PermissionCard<Actions: View>: View {
    let icon: String
    let title: String
    let statusText: String
    var statusColor: Color = AppTheme.amber
    let why: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        CardView {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(AppTheme.green)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                        StatusBadge(text: statusText, color: statusColor)
                        Spacer()
                    }
                    Text(why)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    actions()
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .padding(.top, 2)
                }
            }
        }
    }
}
