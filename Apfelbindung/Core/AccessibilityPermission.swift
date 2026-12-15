import Foundation

// MARK: - Pure accessibility permission policy (shared with Tools/LogicTests)

enum AccessibilityPermissionStatus: String, Equatable {
    case notDetermined
    case denied
    case granted

    var canPostEvents: Bool {
        self == .granted
    }

    var requiresAction: Bool {
        !canPostEvents
    }

    /// User-facing explanation for the actionable permission-required state.
    var actionMessage: String {
        switch self {
        case .granted:
            return ""
        case .notDetermined:
            return String(localized: "Accessibility permission is required. Open System Settings > Privacy & Security > Accessibility and enable Apfelbindung to allow remote input.")
        case .denied:
            return String(localized: "Accessibility permission is denied. Enable Apfelbindung in System Settings > Privacy & Security > Accessibility, then try again.")
        }
    }
}

enum AccessibilityPermissionPolicy {
    /// macOS has no direct "not determined" flag for Accessibility. A false
    /// preflight result is reported as `notDetermined` until the app has
    /// explicitly requested access (for example from onboarding), after which
    /// a false result is reported as `denied`.
    static func status(isTrusted: Bool, hasRequested: Bool) -> AccessibilityPermissionStatus {
        if isTrusted { return .granted }
        return hasRequested ? .denied : .notDetermined
    }

    static func canPostEvents(status: AccessibilityPermissionStatus) -> Bool {
        status.canPostEvents
    }
}

/// Pure policy for explicit, user-initiated permission requests. Requesting
/// permission must always trigger the system prompt/request API and then open
/// the matching System Settings pane when access is still not granted (after
/// the prompt has had time to appear). Launch-time preflight never uses this.
enum PermissionRequestPolicy {
    static let accessibilitySettingsURLString =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    static let inputMonitoringSettingsURLString =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
    static let settingsOpenDelay: TimeInterval = 0.35

    static func shouldOpenSettings(afterGranted granted: Bool) -> Bool {
        !granted
    }
}

/// Classification of macOS notification authorization without importing
/// UserNotifications in the pure-testable layer. `UNAuthorizationStatus` raw
/// values are stable: 0 notDetermined, 1 denied, 2 authorized, 3 provisional,
/// 4 ephemeral. Authorized, provisional and ephemeral all count as granted.
enum NotificationPermissionState: String, Equatable {
    case notDetermined
    case denied
    case granted
    case unknown

    init(rawValue: Int) {
        switch rawValue {
        case 0: self = .notDetermined
        case 1: self = .denied
        case 2, 3, 4: self = .granted
        default: self = .unknown
        }
    }

    var isGranted: Bool { self == .granted }

    static func isGranted(rawValue: Int) -> Bool {
        NotificationPermissionState(rawValue: rawValue).isGranted
    }
}

enum InputDispatchDecision: Equatable {
    case ignoreUnpaired
    case ignoreDisabled
    case permissionRequired(AccessibilityPermissionStatus)
    case allow
}

enum RemoteInputPolicy {
    /// Shared gate for all remote input receivers: only paired devices may
    /// inject input, the plugin must be enabled for that device, and macOS
    /// Accessibility permission must be granted.
    static func decision(
        isPaired: Bool,
        isEnabled: Bool,
        status: AccessibilityPermissionStatus
    ) -> InputDispatchDecision {
        guard isPaired else { return .ignoreUnpaired }
        guard isEnabled else { return .ignoreDisabled }
        guard status.canPostEvents else { return .permissionRequired(status) }
        return .allow
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import ApplicationServices
import AppKit
import Combine

/// Single owner of the macOS Accessibility / event-posting permission state.
/// Launch-time initialization only preflights the permission; it never shows a
/// prompt. Onboarding (S12) calls `requestAccess()` explicitly, and
/// `openSystemSettings()` opens the Accessibility pane.
@MainActor
final class AccessibilityPermission: ObservableObject {
    static let shared = AccessibilityPermission()

    static let settingsURLString = PermissionRequestPolicy.accessibilitySettingsURLString
    static let requestDefaultsKey = "accessibilityPermissionRequested"

    @Published private(set) var status: AccessibilityPermissionStatus

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.status = Self.currentStatus(defaults: defaults)
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    var settingsURL: URL? {
        URL(string: Self.settingsURLString)
    }

    /// Refreshes the preflighted status without prompting.
    func refresh() {
        let updated = Self.currentStatus(defaults: defaults)
        if updated != status {
            status = updated
        }
    }

    /// Explicit onboarding request. This is the only API that triggers the
    /// system prompt and must only be called from a user-initiated action.
    @discardableResult
    func requestAccess() -> AccessibilityPermissionStatus {
        defaults.set(true, forKey: Self.requestDefaultsKey)
        // Make the request visible even when initiated from a background/menu
        // bar window, then trigger both the Accessibility prompt and the
        // PostEvent request used for synthetic keyboard/mouse events.
        NSApp.activate(ignoringOtherApps: true)
        _ = AXIsProcessTrustedWithOptions(Self.axOptions(prompt: true))
        _ = CGRequestPostEventAccess()
        let updated = Self.currentStatus(defaults: defaults)
        status = updated
        KLog.log("[Accessibility] Permission request result: \(updated.rawValue)")
        if PermissionRequestPolicy.shouldOpenSettings(afterGranted: updated.canPostEvents) {
            scheduleSystemSettingsOpen()
        }
        return updated
    }

    private func scheduleSystemSettingsOpen() {
        let delay = PermissionRequestPolicy.settingsOpenDelay
        Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard let self else { return }
            self.refresh()
            if !self.status.canPostEvents {
                _ = self.openSystemSettings()
            }
        }
    }

    @discardableResult
    func openSystemSettings() -> Bool {
        guard let url = settingsURL else { return false }
        let opened = NSWorkspace.shared.open(url)
        if !opened {
            KLog.log("[Accessibility] Could not open System Settings", level: .warn)
        }
        return opened
    }

    private static func currentStatus(defaults: UserDefaults) -> AccessibilityPermissionStatus {
        let cgAllowed = CGPreflightPostEventAccess()
        let axTrusted = AXIsProcessTrustedWithOptions(axOptions(prompt: false))
        let requested = defaults.bool(forKey: requestDefaultsKey)
        return AccessibilityPermissionPolicy.status(
            isTrusted: cgAllowed || axTrusted,
            hasRequested: requested
        )
    }

    private static func axOptions(prompt: Bool) -> CFDictionary {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return [key: prompt] as CFDictionary
    }
}

#endif
