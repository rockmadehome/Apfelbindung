import Foundation

// MARK: - Pure mousepad protocol parsing (shared with Tools/LogicTests)

enum RemoteMouseButtonEvent: Equatable {
    case click(RemoteMouseButton, count: Int)
    case down(RemoteMouseButton)
    case up(RemoteMouseButton)
}

struct MousepadRequest: Equatable {
    let movement: PointerDelta?
    let scroll: RemoteScrollDelta?
    let buttonEvents: [RemoteMouseButtonEvent]
    let wasClamped: Bool

    var isEmpty: Bool {
        movement == nil && scroll == nil && buttonEvents.isEmpty
    }

    static let empty = MousepadRequest(
        movement: nil,
        scroll: nil,
        buttonEvents: [],
        wasClamped: false
    )
}

enum MousepadRequestParser {
    static let requestType = "kdeconnect.mousepad.request"
    static let handledTypes: [String] = [requestType]
    static let maxTapsPerPacket = 5

    static func hasKeyboardFields(_ body: [String: Any]) -> Bool {
        let hasKey = body["key"] != nil && !(body["key"] is NSNull)
        let hasSpecialKey = body["specialKey"] != nil && !(body["specialKey"] is NSNull)
        return hasKey || hasSpecialKey
    }

    /// Keyboard fields in `kdeconnect.mousepad.request` (the KDE Connect
    /// mousepad/remote-keyboard payload) are handled by the remote keyboard
    /// plugin through this pure parser.
    static func keyboardOutcome(_ body: [String: Any]) -> RemoteKeyboardParseOutcome? {
        guard hasKeyboardFields(body) else { return nil }
        return RemoteKeyboardProtocol.parseKeyboardBody(body)
    }

    /// Tolerantly parses `kdeconnect.mousepad.request` bodies. Invalid values
    /// are ignored; oversized pointer/scroll/tap values are clamped and
    /// reported through `wasClamped`.
    static func parse(_ body: [String: Any]) -> MousepadRequest {
        var movement: PointerDelta?
        var scroll: RemoteScrollDelta?
        var buttonEvents: [RemoteMouseButtonEvent] = []
        var wasClamped = false

        let rawDX = RemoteInputMath.parseNumber(body["dx"])
        let rawDY = RemoteInputMath.parseNumber(body["dy"])

        var scrollFlag: Bool?
        var scrollNumeric: Double?
        if let rawScroll = body["scroll"], !(rawScroll is NSNull) {
            if let boolValue = rawScroll as? Bool {
                scrollFlag = boolValue
            } else if let stringValue = rawScroll as? String {
                let trimmed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if ["true", "false", "yes", "no"].contains(trimmed) {
                    scrollFlag = RemoteInputMath.parseBool(stringValue)
                } else if let parsed = RemoteInputMath.parseNumber(stringValue) {
                    scrollNumeric = parsed
                }
            } else if let parsed = RemoteInputMath.parseNumber(rawScroll) {
                scrollNumeric = parsed
            } else if let boolValue = RemoteInputMath.parseBool(rawScroll) {
                scrollFlag = boolValue
            }
        }

        if scrollFlag == true {
            let dx = rawDX ?? 0
            let dy = rawDY ?? 0
            if dx.isFinite, dy.isFinite {
                if abs(dx) > RemoteInputMath.maxScrollDelta || abs(dy) > RemoteInputMath.maxScrollDelta {
                    wasClamped = true
                }
                scroll = RemoteInputMath.scrollDelta(horizontal: dx, vertical: dy)
            }
        } else {
            if rawDX != nil || rawDY != nil {
                let dx = rawDX ?? 0
                let dy = rawDY ?? 0
                if dx.isFinite, dy.isFinite {
                    if abs(dx) > RemoteInputMath.maxPointerDelta || abs(dy) > RemoteInputMath.maxPointerDelta {
                        wasClamped = true
                    }
                    movement = RemoteInputMath.normalizePointerDelta(dx: dx, dy: dy)
                }
            }
            if let scrollNumeric {
                if abs(scrollNumeric) > RemoteInputMath.maxScrollDelta {
                    wasClamped = true
                }
                scroll = RemoteInputMath.scrollDelta(horizontal: 0, vertical: scrollNumeric)
            }
        }

        let leftClick = boolField(body, keys: ["singleclick", "leftclick", "click"]) == true
        let doubleClick = boolField(body, keys: ["doubleclick", "doubleleftclick", "doubletap"]) == true
        let rightClick = boolField(body, keys: ["rightclick", "righttap"]) == true
        let middleClick = boolField(body, keys: ["middleclick", "middletap"]) == true

        if doubleClick {
            buttonEvents.append(.click(.left, count: 2))
        } else if leftClick {
            buttonEvents.append(.click(.left, count: 1))
        }
        if rightClick {
            buttonEvents.append(.click(.right, count: 1))
        }
        if middleClick {
            buttonEvents.append(.click(.middle, count: 1))
        }

        // String form of `click`, e.g. {"click": "right"}.
        if let rawClick = body["click"], !(rawClick is NSNull),
           RemoteInputMath.parseBool(rawClick) == nil,
           let name = rawClick as? String,
           let button = button(named: name) {
            buttonEvents.append(.click(button, count: 1))
        }

        // Taps: numeric count of primary-button clicks.
        if let rawTaps = body["taps"], !(rawTaps is NSNull),
           let tapsNumber = RemoteInputMath.parseNumber(rawTaps), tapsNumber >= 1 {
            let rounded = Int(tapsNumber.rounded())
            if tapsNumber > Double(maxTapsPerPacket) || Double(rounded) != tapsNumber {
                wasClamped = true
            }
            let count = max(1, min(rounded, maxTapsPerPacket))
            buttonEvents.append(.click(.left, count: count))
        } else if RemoteInputMath.parseBool(body["tap"]) == true && !doubleClick && !leftClick {
            buttonEvents.append(.click(.left, count: 1))
        }

        // Holds and releases.
        if boolField(body, keys: ["singlehold"]) == true {
            buttonEvents.append(.down(.left))
        }
        if boolField(body, keys: ["singlerelease"]) == true {
            buttonEvents.append(.up(.left))
        }
        if let rawHold = body["hold"], !(rawHold is NSNull) {
            if let holdBool = RemoteInputMath.parseBool(rawHold) {
                buttonEvents.append(holdBool ? .down(.left) : .up(.left))
            } else if let name = rawHold as? String, let button = button(named: name) {
                buttonEvents.append(.down(button))
            }
        }
        let namedHolds: [(String, RemoteMouseButton)] = [
            ("holdLeft", .left),
            ("holdRight", .right),
            ("holdMiddle", .middle)
        ]
        for (key, button) in namedHolds {
            if let rawValue = body[key], let flag = RemoteInputMath.parseBool(rawValue) {
                buttonEvents.append(flag ? .down(button) : .up(button))
            }
        }
        if let rawRelease = body["release"], !(rawRelease is NSNull) {
            if let releaseBool = RemoteInputMath.parseBool(rawRelease) {
                if releaseBool {
                    buttonEvents.append(.up(.left))
                }
            } else if let name = rawRelease as? String {
                let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if lower == "all" {
                    buttonEvents.append(.up(.left))
                    buttonEvents.append(.up(.right))
                    buttonEvents.append(.up(.middle))
                } else if let button = button(named: name) {
                    buttonEvents.append(.up(button))
                }
            }
        }
        if boolField(body, keys: ["releaseall", "releaseAll"]) == true {
            buttonEvents.append(.up(.left))
            buttonEvents.append(.up(.right))
            buttonEvents.append(.up(.middle))
        }

        return MousepadRequest(
            movement: movement,
            scroll: scroll,
            buttonEvents: buttonEvents,
            wasClamped: wasClamped
        )
    }

    private static func boolField(_ body: [String: Any], keys: [String]) -> Bool? {
        for key in keys where body[key] != nil {
            if let value = RemoteInputMath.parseBool(body[key]) {
                return value
            }
        }
        return nil
    }

    private static func button(named raw: String) -> RemoteMouseButton? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "left", "primary", "l": return .left
        case "right", "secondary", "r": return .right
        case "middle", "center", "centre", "m": return .middle
        default: return nil
        }
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import Combine

/// Receives `kdeconnect.mousepad.request` from paired devices and injects the
/// pointer/click/scroll events into the focused Mac app through
/// `InputEventController`. Key payloads in the same packet are forwarded to the
/// device's `RemoteKeyboardPlugin` so there is a single handler per packet type.
@MainActor
final class MousepadPlugin: PluginProtocol, ObservableObject {
    let device: Device

    private let input: InputEventController
    private var isActive = false
    private var heldButtons: Set<RemoteMouseButton> = []

    @Published private(set) var accessibilityStatus: AccessibilityPermissionStatus
    @Published private(set) var requiresAccessibilityPermission = false
    @Published private(set) var lastError: String?
    @Published private(set) var lastActivityAt: Date?

    init(device: Device, input: InputEventController? = nil) {
        self.device = device
        let controller = input ?? InputEventController.shared
        self.input = controller
        self.accessibilityStatus = controller.permissionStatus
    }

    // MARK: - PluginProtocol

    func canHandle(type: String) -> Bool {
        MousepadRequestParser.handledTypes.contains(type)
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
        guard packet.type == MousepadRequestParser.requestType else { return }
        let rawBody = packet.body.mapValues { $0.value }

        let request = MousepadRequestParser.parse(rawBody)
        if MousepadRequestParser.hasKeyboardFields(rawBody) {
            if let presenterAction = PresenterActionParser.action(fromMousepadBody: rawBody) {
                (device.plugins["presenter"] as? PresenterPlugin)?
                    .recordRemoteAction(presenterAction)
            }
            if let keyboardPlugin = device.plugins["remotekeyboard"] as? RemoteKeyboardPlugin {
                keyboardPlugin.handleKeyboardBody(rawBody, packetType: packet.type)
            } else {
                KLog.log("[Mousepad] Ignoring keyboard payload because remote keyboard is disabled")
            }
        }
        guard !request.isEmpty else { return }
        guard applyPolicy() else { return }

        apply(request)
    }

    // MARK: - Input

    private var isDevicePaired: Bool {
        device.connectionState == .paired && Config.shared.isPaired(deviceId: device.id)
    }

    private var isDeviceEnabled: Bool {
        Config.shared.enabledPlugins(for: device.id).contains("mousepad")
    }

    private func applyPolicy() -> Bool {
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        switch RemoteInputPolicy.decision(
            isPaired: isDevicePaired,
            isEnabled: isDeviceEnabled,
            status: status
        ) {
        case .ignoreUnpaired:
            KLog.log("[Mousepad] Ignoring request from unpaired device")
            return false
        case .ignoreDisabled:
            KLog.log("[Mousepad] Ignoring request: plugin disabled for this device")
            return false
        case .permissionRequired(let permissionStatus):
            publishPermissionRequired(permissionStatus)
            return false
        case .allow:
            return true
        }
    }

    private func apply(_ request: MousepadRequest) {
        var applied = false
        var hadFailure = false

        if let movement = request.movement {
            if input.moveMouse(dx: movement.dx, dy: movement.dy) {
                applied = true
                input.recordActivity(for: device, source: "mousepad")
            } else {
                hadFailure = true
                publishPostFailure()
            }
        }

        if let scroll = request.scroll {
            if input.scroll(horizontal: scroll.horizontal, vertical: scroll.vertical) {
                applied = true
                input.recordActivity(for: device, source: "mousepad")
            } else {
                hadFailure = true
                publishPostFailure()
            }
        }

        for event in request.buttonEvents {
            let succeeded: Bool
            switch event {
            case .click(let button, let count):
                succeeded = input.click(button, count: count)
            case .down(let button):
                succeeded = input.hold(button)
                if succeeded { heldButtons.insert(button) }
            case .up(let button):
                succeeded = input.release(button)
                if succeeded { heldButtons.remove(button) }
            }
            if succeeded {
                applied = true
                input.recordActivity(for: device, source: "mousepad")
            } else {
                hadFailure = true
                publishPostFailure()
            }
        }

        if applied && !hadFailure {
            lastActivityAt = Date()
            requiresAccessibilityPermission = false
            lastError = nil
            if request.wasClamped {
                KLog.log("[Mousepad] Applied clamped remote input request")
            }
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
        KLog.log("[Mousepad] Accessibility permission required (\(status.rawValue))", level: .warn)
    }

    private func publishPostFailure() {
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        if status.requiresAction {
            publishPermissionRequired(status)
        } else {
            let message = input.lastError ?? String(localized: "Failed to post remote input event")
            lastError = message
            KLog.log("[Mousepad] Remote input event was not delivered", level: .warn)
        }
    }

    private func teardown() {
        isActive = false
        releaseHeldButtons()
        input.stopRemoteInput(for: device, source: "mousepad")
        KLog.log("[Mousepad] Stopped remote input for device")
    }

    private func releaseHeldButtons() {
        let buttons = heldButtons
        var failed = false
        for button in buttons {
            if !input.release(button) {
                failed = true
            }
        }
        heldButtons.removeAll()
        if failed {
            publishPostFailure()
        }
    }
}

#endif
