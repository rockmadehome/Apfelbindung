import Foundation

// MARK: - Pure lock policy shared with Tools/LogicTests

enum LockMethod: Equatable {
    case securityAgent
    case syntheticShortcut
}

enum LockFailureReason: Equatable {
    case accessibilityPermissionRequired
    case eventSynthesisFailed
    case noMechanismAvailable
    case notPaired
    case notConnected
}

enum LockStrategy: Equatable {
    case securityAgent
    case syntheticShortcut
    case unavailable(LockFailureReason)
}

enum LockAttemptResult: Equatable {
    case locked(LockMethod)
    case failed(LockFailureReason)
    case ignoredUnpaired
}

enum LockRequestAction: Equatable {
    case ignoreUnpaired
    case rejectNotConnected
    case lockLocal
    case sendRemoteLockRequest
}

/// Chooses the lock mechanism: SecurityAgent if available, otherwise the
/// synthetic ⌃⌘Q shortcut when Accessibility is granted, otherwise a clear
/// failure instead of pretending the Mac locked.
enum LockStrategyPolicy {
    static func preferred(securityAgentAvailable: Bool, accessibilityGranted: Bool) -> LockStrategy {
        if securityAgentAvailable { return .securityAgent }
        if accessibilityGranted { return .syntheticShortcut }
        return .unavailable(.accessibilityPermissionRequired)
    }

    /// Fallback after SecurityAgent is present but fails at runtime.
    static func fallback(accessibilityGranted: Bool) -> LockStrategy {
        accessibilityGranted ? .syntheticShortcut : .unavailable(.accessibilityPermissionRequired)
    }
}

/// Paired-only policy for incoming lock commands and outgoing phone-lock
/// requests.
enum LockRequestPolicy {
    static func incoming(isPaired: Bool) -> LockRequestAction {
        isPaired ? .lockLocal : .ignoreUnpaired
    }

    static func outgoing(isPaired: Bool, isConnected: Bool) -> LockRequestAction {
        guard isPaired else { return .ignoreUnpaired }
        guard isConnected else { return .rejectNotConnected }
        return .sendRemoteLockRequest
    }
}

extension LockFailureReason {
    var userMessage: String {
        switch self {
        case .accessibilityPermissionRequired:
            return String(localized: "Could not lock the Mac. Enable Accessibility permission in System Settings.")
        case .eventSynthesisFailed:
            return String(localized: "Could not lock the Mac: the lock shortcut could not be generated.")
        case .noMechanismAvailable:
            return String(localized: "Could not lock the Mac: no lock mechanism is available.")
        case .notPaired:
            return String(localized: "Could not lock the phone: the device is not paired.")
        case .notConnected:
            return String(localized: "Could not lock the phone: the device is not connected.")
        }
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import CoreGraphics
import Darwin

/// Locks the macOS session. Prefers SecurityAgent's private
/// `SACLockScreenImmediate` when available, then falls back to a synthetic
/// ⌃⌘Q keystroke requiring Accessibility permission. Every attempt returns an
/// explicit result — it never reports success when neither mechanism works.
@MainActor
final class LockScreenController {
    static let shared = LockScreenController()

    private typealias SACLockScreenImmediateFunc = @convention(c) () -> Int32

    private static let securityAgentFunction: SACLockScreenImmediateFunc? = {
        let paths = [
            "/System/Library/PrivateFrameworks/SecurityAgent.framework/Versions/A/SecurityAgent",
            "/System/Library/PrivateFrameworks/SecurityAgent.framework/SecurityAgent"
        ]
        for path in paths {
            guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { continue }
            if let symbol = dlsym(handle, "SACLockScreenImmediate") {
                return unsafeBitCast(symbol, to: SACLockScreenImmediateFunc.self)
            }
            dlclose(handle)
        }
        return nil
    }()

    private init() {}

    var isSecurityAgentAvailable: Bool {
        Self.securityAgentFunction != nil
    }

    var isAccessibilityGranted: Bool {
        CGPreflightPostEventAccess()
    }

    @discardableResult
    func lock() -> LockAttemptResult {
        let preferred = LockStrategyPolicy.preferred(
            securityAgentAvailable: isSecurityAgentAvailable,
            accessibilityGranted: isAccessibilityGranted
        )
        switch preferred {
        case .securityAgent:
            if attemptSecurityAgent() {
                KLog.log("[LockScreen] Locked via SecurityAgent")
                return .locked(.securityAgent)
            }
            let fallback = LockStrategyPolicy.fallback(accessibilityGranted: isAccessibilityGranted)
            switch fallback {
            case .syntheticShortcut:
                if attemptSyntheticShortcut() {
                    KLog.log("[LockScreen] Locked via synthetic shortcut")
                    return .locked(.syntheticShortcut)
                }
                KLog.log("[LockScreen] Synthetic lock shortcut failed", level: .error)
                return .failed(.eventSynthesisFailed)
            case .unavailable(let reason):
                KLog.log("[LockScreen] Lock failed: no fallback mechanism", level: .error)
                return .failed(reason)
            case .securityAgent:
                KLog.log("[LockScreen] Lock failed: no mechanism available", level: .error)
                return .failed(.noMechanismAvailable)
            }
        case .syntheticShortcut:
            if attemptSyntheticShortcut() {
                KLog.log("[LockScreen] Locked via synthetic shortcut")
                return .locked(.syntheticShortcut)
            }
            KLog.log("[LockScreen] Synthetic lock shortcut failed", level: .error)
            return .failed(.eventSynthesisFailed)
        case .unavailable(let reason):
            KLog.log("[LockScreen] Lock failed: no mechanism available", level: .error)
            return .failed(reason)
        }
    }

    private func attemptSecurityAgent() -> Bool {
        guard let function = Self.securityAgentFunction else { return false }
        let status = function()
        if status == 0 { return true }
        KLog.log("[LockScreen] SecurityAgent lock returned error \(status)", level: .error)
        return false
    }

    private func attemptSyntheticShortcut() -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 12, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 12, keyDown: false)
        else { return false }
        let flags: CGEventFlags = [.maskControl, .maskCommand]
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.05)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}

#endif
