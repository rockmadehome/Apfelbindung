import Foundation

// MARK: - Pure remote keyboard protocol parsing (shared with Tools/LogicTests)

enum RemoteKeyboardKey: Equatable {
    case text(String)
    case special(RemoteSpecialKey)
}

struct RemoteKeyboardKeyEvent: Equatable {
    let key: RemoteKeyboardKey
    let modifiers: RemoteKeyModifiers
}

enum RemoteKeyboardRejectReason: Equatable {
    case emptyPayload
    case keyRelease
    case modifierOnly
    case unknownKey
    case invalidKeyState
    case malformed
    case oversized
}

enum RemoteKeyboardParseOutcome: Equatable {
    case key(RemoteKeyboardKeyEvent)
    case keyboardState(Bool)
    case ignored(RemoteKeyboardRejectReason)
}

enum RemoteKeyboardProtocol {
    static let remoteKeyboardType = "kdeconnect.remotekeyboard"
    static let keyboardStateType = "kdeconnect.keyboardstate"
    static let mousepadKeyboardStateType = "kdeconnect.mousepad.keyboardstate"

    static let handledTypes: [String] = [
        remoteKeyboardType,
        keyboardStateType,
        mousepadKeyboardStateType
    ]

    static let maxTextBytes = 256

    static func isKeyboardStateType(_ type: String) -> Bool {
        type == keyboardStateType || type == mousepadKeyboardStateType
    }

    static func parse(type: String, body: [String: Any]) -> RemoteKeyboardParseOutcome {
        if isKeyboardStateType(type) {
            guard let rawState = body["state"], !(rawState is NSNull),
                  let state = RemoteInputMath.parseBool(rawState) else {
                return .ignored(.invalidKeyState)
            }
            return .keyboardState(state)
        }
        guard type == remoteKeyboardType else {
            return .ignored(.malformed)
        }
        return parseKeyboardBody(body)
    }

    /// Parses the keyboard fields used by `kdeconnect.remotekeyboard` and by
    /// keyboard payloads carried inside `kdeconnect.mousepad.request`.
    static func parseKeyboardBody(_ body: [String: Any]) -> RemoteKeyboardParseOutcome {
        guard let rawKeyState = body["keyState"], !(rawKeyState is NSNull) else {
            return parseKeyFields(body)
        }
        if let stringState = rawKeyState as? String {
            let normalized = stringState.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch normalized {
            case "press", "pressed", "down", "keydown":
                return parseKeyFields(body)
            case "release", "released", "up", "keyup":
                return .ignored(.keyRelease)
            default:
                return .ignored(.invalidKeyState)
            }
        }
        if let boolState = RemoteInputMath.parseBool(rawKeyState) {
            return boolState ? parseKeyFields(body) : .ignored(.keyRelease)
        }
        return .ignored(.invalidKeyState)
    }

    private static func parseKeyFields(_ body: [String: Any]) -> RemoteKeyboardParseOutcome {
        let modifiers = parseModifiers(body)

        if let rawSpecial = body["specialKey"], !(rawSpecial is NSNull) {
            guard !(rawSpecial is Bool),
                  let number = RemoteInputMath.parseNumber(rawSpecial),
                  number == number.rounded() else {
                return .ignored(.unknownKey)
            }
            let code = Int(number)
            // KDE Connect remote keyboard packets commonly include
            // `"specialKey": 0` alongside a text `key`; zero means "not a
            // special key" and must fall through to the text key.
            if code != 0 {
                guard code >= 1,
                      code <= RemoteSpecialKeyCodec.maxKDEKeyCode,
                      let special = RemoteSpecialKeyCodec.specialKey(forKDEKeyCode: code) else {
                    return .ignored(.unknownKey)
                }
                return .key(RemoteKeyboardKeyEvent(key: .special(special), modifiers: modifiers))
            }
        }

        guard let rawKey = body["key"], !(rawKey is NSNull) else {
            return .ignored(.emptyPayload)
        }

        if let rawString = rawKey as? String {
            let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .ignored(.emptyPayload) }
            guard !trimmed.unicodeScalars.contains(where: { $0.value == 0 }) else {
                return .ignored(.malformed)
            }
            guard trimmed.utf8.count <= maxTextBytes else { return .ignored(.oversized) }
            if RemoteSpecialKeyCodec.isModifierName(trimmed) {
                return .ignored(.modifierOnly)
            }
            if let special = RemoteSpecialKeyCodec.specialKey(forName: trimmed) {
                return .key(RemoteKeyboardKeyEvent(key: .special(special), modifiers: modifiers))
            }
            if looksLikeUnknownSpecialKeyName(trimmed) {
                return .ignored(.unknownKey)
            }
            return .key(RemoteKeyboardKeyEvent(key: .text(trimmed), modifiers: modifiers))
        }

        guard !(rawKey is Bool),
              let number = RemoteInputMath.parseNumber(rawKey),
              number.isFinite,
              number == number.rounded() else {
            return .ignored(.unknownKey)
        }
        guard let special = RemoteSpecialKeyCodec.specialKey(forAndroidKeyCode: Int(number)) else {
            return .ignored(.unknownKey)
        }
        return .key(RemoteKeyboardKeyEvent(key: .special(special), modifiers: modifiers))
    }

    private static func parseModifiers(_ body: [String: Any]) -> RemoteKeyModifiers {
        var modifiers: RemoteKeyModifiers = []
        if RemoteInputMath.parseBool(body["shift"]) == true { modifiers.insert(.shift) }
        if RemoteInputMath.parseBool(body["ctrl"]) == true
            || RemoteInputMath.parseBool(body["control"]) == true {
            modifiers.insert(.control)
        }
        if RemoteInputMath.parseBool(body["alt"]) == true
            || RemoteInputMath.parseBool(body["option"]) == true {
            modifiers.insert(.option)
        }
        if RemoteInputMath.parseBool(body["super"]) == true
            || RemoteInputMath.parseBool(body["meta"]) == true
            || RemoteInputMath.parseBool(body["command"]) == true
            || RemoteInputMath.parseBool(body["cmd"]) == true {
            modifiers.insert(.command)
        }
        return modifiers
    }

    private static func looksLikeUnknownSpecialKeyName(_ raw: String) -> Bool {
        let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lowered.hasPrefix("keycode_") || lowered.hasPrefix("keycode")
            || lowered.hasPrefix("key_") {
            return true
        }
        let normalized = RemoteSpecialKeyCodec.normalizedName(raw)
        if normalized.hasPrefix("f"), normalized.count >= 2,
           Int(normalized.dropFirst()) != nil {
            return true
        }
        return normalized.contains("unknown")
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import Combine

/// Receives remote keyboard input from paired devices (`kdeconnect.remotekeyboard`
/// and keyboard-state variants) and types text or presses special keys in the
/// focused Mac app through `InputEventController`.
@MainActor
final class RemoteKeyboardPlugin: PluginProtocol, ObservableObject {
    let device: Device

    private let input: InputEventController
    private var isActive = false

    @Published private(set) var accessibilityStatus: AccessibilityPermissionStatus
    @Published private(set) var requiresAccessibilityPermission = false
    @Published private(set) var lastError: String?
    @Published private(set) var remoteKeyboardReady: Bool?
    @Published private(set) var lastKeyAt: Date?
    @Published private(set) var lastRejectedReason: RemoteKeyboardRejectReason?

    init(device: Device, input: InputEventController? = nil) {
        self.device = device
        let controller = input ?? InputEventController.shared
        self.input = controller
        self.accessibilityStatus = controller.permissionStatus
    }

    // MARK: - PluginProtocol

    func canHandle(type: String) -> Bool {
        RemoteKeyboardProtocol.handledTypes.contains(type)
    }

    func start() {
        isActive = true
        refreshPermission()
    }

    func onDeviceReady() {
        isActive = true
        refreshPermission()
    }

    func stop() {
        teardown()
    }

    func onDisconnect() {
        teardown()
    }

    func handle(packet: NetworkPacket) {
        handleKeyboardBody(packet.body.mapValues { $0.value }, packetType: packet.type)
    }

    /// Entry point shared with MousepadPlugin for keyboard payloads carried in
    /// `kdeconnect.mousepad.request` (KDE Connect's actual remote-key packet).
    func handleKeyboardBody(_ rawBody: [String: Any], packetType: String) {
        guard device.connectionState == .paired, Config.shared.isPaired(deviceId: device.id) else {
            KLog.log("[RemoteKeyboard] Ignoring packet from unpaired device")
            return
        }
        guard Config.shared.enabledPlugins(for: device.id).contains("remotekeyboard") else {
            KLog.log("[RemoteKeyboard] Ignoring packet: plugin disabled for this device")
            return
        }

        let outcome: RemoteKeyboardParseOutcome
        if packetType == MousepadRequestParser.requestType {
            outcome = RemoteKeyboardProtocol.parseKeyboardBody(rawBody)
        } else {
            outcome = RemoteKeyboardProtocol.parse(type: packetType, body: rawBody)
        }

        switch outcome {
        case .keyboardState(let state):
            remoteKeyboardReady = state
            KLog.log("[RemoteKeyboard] Keyboard state updated")
        case .ignored(let reason):
            lastRejectedReason = reason
            if reason != .keyRelease {
                KLog.log("[RemoteKeyboard] Ignored keyboard packet (\(reason))", level: .warn)
            }
        case .key(let event):
            apply(event)
        }
    }

    // MARK: - Input

    private func apply(_ event: RemoteKeyboardKeyEvent) {
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        guard status.canPostEvents else {
            publishPermissionRequired(status)
            return
        }

        let succeeded: Bool
        switch event.key {
        case .text(let text):
            succeeded = input.typeText(text, modifiers: event.modifiers)
        case .special(let key):
            succeeded = input.pressSpecialKey(key, modifiers: event.modifiers)
        }

        if succeeded {
            requiresAccessibilityPermission = false
            lastError = nil
            lastRejectedReason = nil
            lastKeyAt = Date()
            input.recordActivity(for: device, source: "remotekeyboard")
            KLog.log("[RemoteKeyboard] Applied remote key event")
        } else {
            publishPostFailure()
        }
    }

    /// Refreshes the observable permission state for the UI (for example after
    /// returning from System Settings) without prompting.
    func refreshPermissionState() {
        refreshPermission()
    }

    private func refreshPermission() {
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        if status.canPostEvents && !requiresAccessibilityPermission {
            lastError = nil
        }
    }

    private func publishPermissionRequired(_ status: AccessibilityPermissionStatus) {
        requiresAccessibilityPermission = true
        lastError = status.actionMessage
        KLog.log("[RemoteKeyboard] Accessibility permission required (\(status.rawValue))", level: .warn)
    }

    private func publishPostFailure() {
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        if status.requiresAction {
            publishPermissionRequired(status)
        } else {
            let message = input.lastError ?? String(localized: "Failed to post remote keyboard event")
            lastError = message
            KLog.log("[RemoteKeyboard] Remote key event was not delivered", level: .warn)
        }
    }

    private func teardown() {
        isActive = false
        input.stopRemoteInput(for: device, source: "remotekeyboard")
    }
}

#endif
