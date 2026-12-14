import Foundation

// MARK: - Pure presenter protocol parsing (shared with Tools/LogicTests)

enum PresenterAction: String, CaseIterable, Equatable {
    case goLeft
    case goRight
    case goUp
    case goDown
    case goNext
    case goPrevious
    case goBegin
    case goEnd
    case goFullscreen
    case goBlackScreen
}

struct PresenterRequest: Equatable {
    let action: PresenterAction?
    let pointerDelta: PointerDelta?
    let stop: Bool
    let wasClamped: Bool

    var isEmpty: Bool {
        action == nil && pointerDelta == nil && !stop
    }

    static let empty = PresenterRequest(
        action: nil,
        pointerDelta: nil,
        stop: false,
        wasClamped: false
    )
}

enum PresenterProtocol {
    static let type = "kdeconnect.presenter"
    static let handledTypes: [String] = [type]

    static func parse(_ body: [String: Any]) -> PresenterRequest {
        var action: PresenterAction?
        var stop = false

        if RemoteInputMath.parseBool(body["stop"]) == true
            || RemoteInputMath.parseBool(body["endSession"]) == true {
            stop = true
        }

        for key in ["action", "command", "event"] {
            guard action == nil, !stop, let raw = body[key], !(raw is NSNull) else { continue }
            if let stringValue = raw as? String {
                if PresenterActionParser.isStopAlias(stringValue) {
                    stop = true
                } else if let parsed = PresenterActionParser.action(from: stringValue) {
                    action = parsed
                }
            } else if let nested = raw as? [String: Any] {
                if let parsed = actionFromBoolFlags(nested) {
                    action = parsed
                }
            }
        }

        if action == nil && !stop {
            action = actionFromBoolFlags(body)
        }

        let rawDX = RemoteInputMath.parseNumber(body["dx"])
        let rawDY = RemoteInputMath.parseNumber(body["dy"])
        var pointerDelta: PointerDelta?
        var wasClamped = false
        if rawDX != nil || rawDY != nil {
            let dx = rawDX ?? 0
            let dy = rawDY ?? 0
            if dx.isFinite, dy.isFinite {
                if abs(dx) > RemoteInputMath.maxPointerDelta || abs(dy) > RemoteInputMath.maxPointerDelta {
                    wasClamped = true
                }
                pointerDelta = RemoteInputMath.normalizePointerDelta(dx: dx, dy: dy)
            }
        }

        return PresenterRequest(
            action: action,
            pointerDelta: pointerDelta,
            stop: stop,
            wasClamped: wasClamped
        )
    }

    private static func actionFromBoolFlags(_ body: [String: Any]) -> PresenterAction? {
        for key in body.keys.sorted() {
            guard let raw = body[key], !(raw is NSNull),
                  let flag = RemoteInputMath.parseBool(raw), flag == true,
                  let action = PresenterActionParser.action(from: key) else {
                continue
            }
            return action
        }
        return nil
    }
}

enum PresenterActionParser {
    /// Normalizes action names and common aliases to a presenter action.
    static func action(from raw: String) -> PresenterAction? {
        let normalized = normalize(raw)
        switch normalized {
        case "goleft", "left", "arrowleft", "leftarrow", "keyleft", "cursorleft":
            return .goLeft
        case "goright", "right", "arrowright", "rightarrow", "keyright", "cursorright":
            return .goRight
        case "goup", "up", "arrowup", "uparrow", "keyup", "cursorup":
            return .goUp
        case "godown", "down", "arrowdown", "downarrow", "keydown", "cursordown":
            return .goDown
        case "gonext", "next", "nextslide", "pagedown", "keypagedown", "forward":
            return .goNext
        case "goprevious", "previous", "prev", "prevslide", "previousslide",
             "pageup", "keypageup", "back":
            return .goPrevious
        case "gobegin", "begin", "first", "firstslide", "home", "keyhome", "start":
            return .goBegin
        case "goend", "end", "last", "lastslide", "keyend":
            return .goEnd
        case "gofullscreen", "fullscreen", "togglefullscreen", "f5", "keyf5", "presentationmode":
            return .goFullscreen
        case "goblackscreen", "blackscreen", "blankscreen", "blank", "black", "b", "keyb":
            return .goBlackScreen
        default:
            return nil
        }
    }

    static func isStopAlias(_ raw: String) -> Bool {
        let normalized = normalize(raw)
        return [
            "stop", "endsession", "endpresentation", "quit", "exit", "close"
        ].contains(normalized)
    }

    /// Key event mapped to each presenter action.
    static func targetKey(for action: PresenterAction) -> RemoteSpecialKey {
        switch action {
        case .goLeft: return .left
        case .goRight: return .right
        case .goUp: return .up
        case .goDown: return .down
        case .goNext: return .pageDown
        case .goPrevious: return .pageUp
        case .goBegin: return .home
        case .goEnd: return .end
        case .goFullscreen: return .f5
        case .goBlackScreen: return .keyB
        }
    }

    private static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import Combine

/// Receives `kdeconnect.presenter` actions/pointer events from paired devices
/// and translates them into key/pointer events for the focused Mac app. The
/// observable session state is consumed by the presenter window built in S12.
@MainActor
final class PresenterPlugin: PluginProtocol, ObservableObject {
    let device: Device

    private let input: InputEventController
    private var isActive = false

    @Published private(set) var isSessionActive = false
    @Published private(set) var lastAction: PresenterAction?
    @Published private(set) var lastActionDate: Date?
    @Published private(set) var lastPointerAt: Date?
    @Published private(set) var accessibilityStatus: AccessibilityPermissionStatus
    @Published private(set) var requiresAccessibilityPermission = false
    @Published private(set) var lastError: String?

    init(device: Device, input: InputEventController? = nil) {
        self.device = device
        let controller = input ?? InputEventController.shared
        self.input = controller
        self.accessibilityStatus = controller.permissionStatus
    }

    // MARK: - PluginProtocol

    func canHandle(type: String) -> Bool {
        PresenterProtocol.handledTypes.contains(type)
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
        guard packet.type == PresenterProtocol.type else { return }
        let rawBody = packet.body.mapValues { $0.value }
        let request = PresenterProtocol.parse(rawBody)

        guard device.connectionState == .paired, Config.shared.isPaired(deviceId: device.id) else {
            KLog.log("[Presenter] Ignoring packet from unpaired device")
            return
        }
        guard Config.shared.enabledPlugins(for: device.id).contains("presenter") else {
            KLog.log("[Presenter] Ignoring packet: plugin disabled for this device")
            return
        }

        if request.stop {
            endSession()
            return
        }
        guard !request.isEmpty else {
            KLog.log("[Presenter] Ignoring empty or unknown presenter packet", level: .warn)
            return
        }

        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        guard status.canPostEvents else {
            publishPermissionRequired(status)
            return
        }

        var applied = false
        var hadFailure = false

        if let action = request.action {
            let key = PresenterActionParser.targetKey(for: action)
            if input.pressSpecialKey(key) {
                applied = true
                lastAction = action
                lastActionDate = Date()
                input.recordActivity(for: device, source: "presenter")
            } else {
                hadFailure = true
                publishPostFailure()
            }
        }

        if let delta = request.pointerDelta {
            if input.moveMouse(dx: delta.dx, dy: delta.dy) {
                applied = true
                lastPointerAt = Date()
                input.recordActivity(for: device, source: "presenter")
            } else {
                hadFailure = true
                publishPostFailure()
            }
        }

        if applied && !hadFailure {
            isSessionActive = true
            requiresAccessibilityPermission = false
            lastError = nil
            if request.wasClamped {
                KLog.log("[Presenter] Applied clamped presenter request")
            }
        }
    }

    /// Ends the presenter session locally (S12 presenter window exit button) or
    /// on remote stop/disconnect. Releases pointer/inhibit state.
    func endSession() {
        let wasActive = isSessionActive
        isSessionActive = false
        input.stopRemoteInput(for: device, source: "presenter")
        if wasActive {
            KLog.log("[Presenter] Session ended")
        }
    }

    // MARK: - Permission / failure state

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
        KLog.log("[Presenter] Accessibility permission required (\(status.rawValue))", level: .warn)
    }

    private func publishPostFailure() {
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        if status.requiresAction {
            publishPermissionRequired(status)
        } else {
            let message = input.lastError ?? String(localized: "Failed to post presenter key event")
            lastError = message
            KLog.log("[Presenter] Presenter event was not delivered", level: .warn)
        }
    }

    private func teardown() {
        isActive = false
        endSession()
    }
}

#endif
