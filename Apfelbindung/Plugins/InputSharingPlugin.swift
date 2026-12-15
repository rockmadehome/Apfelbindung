import Foundation

// MARK: - Pure input-sharing protocol and policy (shared with Tools/LogicTests)

/// Raw Qt edge values sent as `exitEdge` in `kdeconnect.shareinputdevices.request`.
enum InputSharingEdge: Int, Equatable, CaseIterable {
    case top = 1
    case left = 2
    case right = 4
    case bottom = 8
}

struct InputSharingEntryPoint: Equatable {
    let edge: InputSharingEdge
    let deltaX: Double
    let deltaY: Double
}

enum InputSharingRejectReason: Equatable, Error {
    case unsupportedType
    case empty
    case malformed
    case nonFinite
    case outOfRange
    case unknownEdge
    case invalidState
}

enum InputSharingIncoming: Equatable {
    case release(deltaX: Double?, deltaY: Double?)
    case edgeEntry(InputSharingEntryPoint)
    case pointer(MousepadRequest)
    case enableRequested
    case disableRequested
    case ignored(InputSharingRejectReason)
}

enum InputSharingProtocol {
    static let shareType = "kdeconnect.shareinputdevices"
    static let requestType = "kdeconnect.shareinputdevices.request"
    static let handledTypes: [String] = [shareType, requestType]
    static let outgoingTypes: [String] = [InputCapturePacket.mousepadRequestType, requestType]
    static let maxDeltaMagnitude: Double = 1_000_000

    private enum StateFlag {
        case enable
        case disable
    }

    private enum NumberResult {
        case value(Double)
        case nonFinite
        case malformed
    }

    /// Parses `kdeconnect.shareinputdevices` and
    /// `kdeconnect.shareinputdevices.request` from a paired device:
    /// - `shareinputdevices` with `releaseDeltax`/`releaseDeltay` returns
    ///   control to the Mac (KDE/Android release packet).
    /// - `shareinputdevices.request` with `exitEdge`/`startEdge` and optional
    ///   `deltax`/`deltay` requests entry at the opposite edge of this screen.
    /// - explicit enable/disable flags (`enabled`, `active`, `action`, `stop`,
    ///   `release`, `start`, `share`) request local capture state changes.
    /// - mousepad-style fields (`dx`, `dy`, clicks, scroll, holds) are decoded
    ///   through `MousepadRequestParser` as a tolerant fallback.
    static func parse(type: String, body: [String: Any]) -> InputSharingIncoming {
        guard handledTypes.contains(type) else { return .ignored(.unsupportedType) }

        let rawReleaseX = present(body, "releaseDeltax") ?? present(body, "releaseDeltaX")
        let rawReleaseY = present(body, "releaseDeltay") ?? present(body, "releaseDeltaY")
        if rawReleaseX != nil || rawReleaseY != nil {
            var deltaX: Double?
            var deltaY: Double?
            if let rawReleaseX {
                switch parseFinite(rawReleaseX) {
                case .value(let value):
                    guard abs(value) <= maxDeltaMagnitude else { return .ignored(.outOfRange) }
                    deltaX = value
                case .nonFinite:
                    return .ignored(.nonFinite)
                case .malformed:
                    return .ignored(.malformed)
                }
            }
            if let rawReleaseY {
                switch parseFinite(rawReleaseY) {
                case .value(let value):
                    guard abs(value) <= maxDeltaMagnitude else { return .ignored(.outOfRange) }
                    deltaY = value
                case .nonFinite:
                    return .ignored(.nonFinite)
                case .malformed:
                    return .ignored(.malformed)
                }
            }
            return .release(deltaX: deltaX, deltaY: deltaY)
        }

        let flag: StateFlag?
        switch stateFlag(in: body) {
        case .success(let value):
            flag = value
        case .failure(let reason):
            return .ignored(reason)
        }

        if flag == .disable {
            return .disableRequested
        }

        if type == requestType {
            if let rawEdge = present(body, "exitEdge") ?? present(body, "startEdge") {
                let edgeResult = parseFinite(rawEdge)
                switch edgeResult {
                case .nonFinite:
                    return .ignored(.nonFinite)
                case .malformed:
                    return .ignored(.malformed)
                case .value(let value):
                    guard value == value.rounded(), let edge = InputSharingEdge(rawValue: Int(value)) else {
                        return .ignored(.unknownEdge)
                    }
                    var deltaX = 0.0
                    var deltaY = 0.0
                    let rawDX = present(body, "deltax") ?? present(body, "deltaX") ?? present(body, "dx")
                    let rawDY = present(body, "deltay") ?? present(body, "deltaY") ?? present(body, "dy")
                    if let rawDX {
                        switch parseFinite(rawDX) {
                        case .value(let parsed):
                            guard abs(parsed) <= maxDeltaMagnitude else { return .ignored(.outOfRange) }
                            deltaX = parsed
                        case .nonFinite:
                            return .ignored(.nonFinite)
                        case .malformed:
                            return .ignored(.malformed)
                        }
                    }
                    if let rawDY {
                        switch parseFinite(rawDY) {
                        case .value(let parsed):
                            guard abs(parsed) <= maxDeltaMagnitude else { return .ignored(.outOfRange) }
                            deltaY = parsed
                        case .nonFinite:
                            return .ignored(.nonFinite)
                        case .malformed:
                            return .ignored(.malformed)
                        }
                    }
                    return .edgeEntry(InputSharingEntryPoint(edge: edge, deltaX: deltaX, deltaY: deltaY))
                }
            }
        }

        if flag == .enable {
            return .enableRequested
        }

        if hasPointerFields(body) {
            let request = MousepadRequestParser.parse(body)
            if !request.isEmpty {
                return .pointer(request)
            }
            return .ignored(.empty)
        }

        return .ignored(.empty)
    }

    /// Builds the session enable/disable request sent to the paired device.
    static func encodeSessionState(enabled: Bool) -> InputCapturePacket {
        InputCapturePacket(
            type: requestType,
            body: ["enabled": .bool(enabled)]
        )
    }

    private static func stateFlag(in body: [String: Any]) -> Result<StateFlag?, InputSharingRejectReason> {
        if let rawAction = present(body, "action") {
            if let string = rawAction as? String {
                switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "start", "enable", "begin", "share", "active", "resume":
                    return .success(.enable)
                case "stop", "disable", "end", "release", "cancel", "pause", "inactive":
                    return .success(.disable)
                default:
                    return .failure(.invalidState)
                }
            } else if let flag = RemoteInputMath.parseBool(rawAction) {
                return .success(flag ? .enable : .disable)
            } else {
                return .failure(.invalidState)
            }
        }
        for key in ["stop", "disable", "cancel"] {
            if let raw = present(body, key) {
                guard let flag = RemoteInputMath.parseBool(raw) else {
                    return .failure(.invalidState)
                }
                if flag { return .success(.disable) }
            }
        }
        if let rawRelease = present(body, "release") {
            if let flag = RemoteInputMath.parseBool(rawRelease) {
                if flag { return .success(.disable) }
            }
            // A string release ("all", "left", ...) is a mousepad pointer field.
        }
        if let raw = present(body, "enabled") {
            guard let flag = RemoteInputMath.parseBool(raw) else {
                return .failure(.invalidState)
            }
            return .success(flag ? .enable : .disable)
        }
        if let raw = present(body, "active") {
            guard let flag = RemoteInputMath.parseBool(raw) else {
                return .failure(.invalidState)
            }
            return .success(flag ? .enable : .disable)
        }
        if let raw = present(body, "share") {
            guard let flag = RemoteInputMath.parseBool(raw) else {
                return .failure(.invalidState)
            }
            return .success(flag ? .enable : .disable)
        }
        if let raw = present(body, "start") {
            guard let flag = RemoteInputMath.parseBool(raw) else {
                return .failure(.invalidState)
            }
            if flag { return .success(.enable) }
        }
        return .success(nil)
    }

    private static func hasPointerFields(_ body: [String: Any]) -> Bool {
        let keys = [
            "dx", "dy", "scroll", "singleclick", "doubleclick", "rightclick",
            "middleclick", "singlehold", "singlerelease", "hold", "release",
            "taps", "tap", "click", "releaseall", "releaseAll", "holdLeft",
            "holdRight", "holdMiddle"
        ]
        return keys.contains { present(body, $0) != nil }
    }

    private static func present(_ body: [String: Any], _ key: String) -> Any? {
        guard let value = body[key], !(value is NSNull) else { return nil }
        return value
    }

    private static func parseFinite(_ value: Any?) -> NumberResult {
        guard let value, !(value is NSNull), !(value is Bool) else {
            return .malformed
        }
        if let doubleValue = value as? Double, !doubleValue.isFinite { return .nonFinite }
        if let floatValue = value as? Float, !floatValue.isFinite { return .nonFinite }
        if let number = value as? NSNumber {
            let objCType = String(cString: number.objCType)
            if objCType != "c", objCType != "B", !number.doubleValue.isFinite {
                return .nonFinite
            }
        }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = Double(trimmed), !parsed.isFinite {
                return .nonFinite
            }
        }
        guard let parsed = RemoteInputMath.parseNumber(value), parsed.isFinite else {
            return .malformed
        }
        return .value(parsed)
    }
}

enum InputSharingMath {
    /// Maps an incoming exit edge plus delta onto the opposite edge of the
    /// local active screen, clamped to the screen bounds (same convention as
    /// KDE Connect Android's input devices receiver).
    static func entryPoint(
        exitEdge: InputSharingEdge,
        deltaX: Double,
        deltaY: Double,
        in bounds: RemotePointerBounds
    ) -> RemotePointerPoint? {
        guard deltaX.isFinite, deltaY.isFinite,
              bounds.x.isFinite, bounds.y.isFinite,
              bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0 else {
            return nil
        }
        let rawPoint: RemotePointerPoint
        switch exitEdge {
        case .bottom:
            rawPoint = RemotePointerPoint(x: bounds.x + deltaX, y: bounds.y)
        case .top:
            rawPoint = RemotePointerPoint(x: bounds.x + deltaX, y: bounds.y + bounds.height)
        case .right:
            rawPoint = RemotePointerPoint(x: bounds.x, y: bounds.y + deltaY)
        case .left:
            rawPoint = RemotePointerPoint(x: bounds.x + bounds.width, y: bounds.y + deltaY)
        }
        return RemoteInputMath.clampedPointer(rawPoint, to: bounds)
    }
}

enum InputSharingPolicy {
    enum Decision: Equatable {
        case startCapture
        case stopCapture
        case rejectUnpaired
        case rejectDisabled
        case permissionRequired(InputCapturePermission)
    }

    /// Only paired devices with the plugin enabled for that device and an
    /// explicit capture permission may start or keep input sharing active.
    static func decision(
        isPaired: Bool,
        isPluginEnabled: Bool,
        permission: InputCapturePermission
    ) -> Decision {
        guard isPaired else { return .rejectUnpaired }
        guard isPluginEnabled else { return .rejectDisabled }
        guard permission.canCapture else { return .permissionRequired(permission) }
        return .startCapture
    }
}

struct InputSharingLifecycle: Equatable {
    private(set) var wantsSharing = false
    private(set) var isSharingEnabled = false
    private(set) var isRemoteControlActive = false

    /// Returns whether capture should be active after a local toggle.
    @discardableResult
    mutating func setUserEnabled(_ enabled: Bool, decision: InputSharingPolicy.Decision) -> Bool {
        if !enabled {
            wantsSharing = false
            isSharingEnabled = false
            return false
        }
        switch decision {
        case .startCapture:
            wantsSharing = true
            isSharingEnabled = true
            return true
        case .stopCapture, .rejectUnpaired, .rejectDisabled, .permissionRequired:
            wantsSharing = false
            isSharingEnabled = false
            return false
        }
    }

    /// A remote enable request never turns sharing on by itself: it can only
    /// resume capture when the local user already opted in.
    @discardableResult
    mutating func incomingEnable(decision: InputSharingPolicy.Decision) -> Bool {
        guard wantsSharing, case .startCapture = decision else { return false }
        if isSharingEnabled { return false }
        isSharingEnabled = true
        return true
    }

    @discardableResult
    mutating func incomingDisable() -> Bool {
        let wasActive = wantsSharing || isSharingEnabled || isRemoteControlActive
        wantsSharing = false
        isSharingEnabled = false
        isRemoteControlActive = false
        return wasActive
    }

    @discardableResult
    mutating func teardown() -> Bool {
        let wasActive = isSharingEnabled || isRemoteControlActive
        wantsSharing = false
        isSharingEnabled = false
        isRemoteControlActive = false
        return wasActive
    }

    mutating func setRemoteControlActive(_ active: Bool) {
        isRemoteControlActive = active
    }

    /// Returns true when a permission loss must stop an active capture.
    @discardableResult
    mutating func permissionRevoked() -> Bool {
        guard isSharingEnabled else { return false }
        wantsSharing = false
        isSharingEnabled = false
        return true
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import Combine

/// Bidirectional input-sharing plugin. Local enabling starts a listen-only
/// capture controller and streams encoded mouse/keyboard packets to the paired
/// device; disabling, disconnect, unpair, app quit or an incoming stop/release
/// packet tears the capture down immediately. Incoming edge/pointer packets
/// from the phone are applied through `InputEventController` without claiming
/// `kdeconnect.mousepad.request` (that type stays owned by `MousepadPlugin`).
@MainActor
final class InputSharingPlugin: PluginProtocol, ObservableObject {
    let device: Device

    private let input: InputEventController
    private let capture: InputCaptureController
    private var lifecycle = InputSharingLifecycle()
    private var isActive = false
    private var heldIncomingButtons: Set<RemoteMouseButton> = []

    @Published private(set) var isSharingEnabled = false
    @Published private(set) var isCapturing = false
    @Published private(set) var isRemoteControlActive = false
    @Published private(set) var permissionState: InputCapturePermission
    @Published private(set) var accessibilityStatus: AccessibilityPermissionStatus
    @Published private(set) var requiresAccessibilityPermission = false
    @Published private(set) var lastError: String?
    @Published private(set) var lastRejectReason: InputSharingRejectReason?
    @Published private(set) var lastReleaseDeltaX: Double?
    @Published private(set) var lastReleaseDeltaY: Double?
    @Published private(set) var lastActivityAt: Date?
    @Published private(set) var lastIncomingRequestAt: Date?

    init(
        device: Device,
        input: InputEventController? = nil,
        capture: InputCaptureController? = nil
    ) {
        self.device = device
        let inputController = input ?? InputEventController.shared
        self.input = inputController
        let captureController = capture ?? InputCaptureController()
        self.capture = captureController
        self.accessibilityStatus = inputController.permissionStatus
        self.permissionState = captureController.permissionState
        captureController.onPacket = { [weak self] packet in
            self?.transmitCapturedPacket(packet)
        }
    }

    // MARK: - PluginProtocol

    func canHandle(type: String) -> Bool {
        InputSharingProtocol.handledTypes.contains(type)
    }

    func start() {
        isActive = true
        refreshPermissionState()
    }

    func onDeviceReady() {
        isActive = true
        refreshPermissionState()
    }

    func stop() {
        teardown()
    }

    func onDisconnect() {
        teardown()
    }

    // MARK: - Local toggle API (S12)

    /// Enables or disables sharing local keyboard/mouse events with the paired
    /// device. Enabling requires a paired device, the plugin enabled for that
    /// device and Accessibility + listen-event permission; without permission
    /// no capture starts and observable error/permission state is published.
    func setSharingEnabled(_ enabled: Bool) {
        if !enabled {
            let wasSharing = lifecycle.isSharingEnabled || capture.isCapturing
            _ = lifecycle.setUserEnabled(false, decision: .stopCapture)
            capture.stop()
            if wasSharing, isDevicePaired, isPluginEnabled {
                transmit(InputSharingProtocol.encodeSessionState(enabled: false))
            }
            lastError = nil
            publishState()
            KLog.log("[InputSharing] Sharing disabled locally")
            return
        }

        guard device.isPluginSupported("inputsharing") else {
            _ = lifecycle.setUserEnabled(false, decision: .stopCapture)
            capture.stop()
            requiresAccessibilityPermission = false
            lastError = device.unsupportedFeatureMessage
            publishState()
            KLog.log("[InputSharing] Sharing blocked: remote client does not support input sharing", level: .warn)
            return
        }

        let permission = capture.currentPermission(requestListenAccessIfNeeded: true)
        permissionState = permission
        let decision = InputSharingPolicy.decision(
            isPaired: isDevicePaired,
            isPluginEnabled: isPluginEnabled,
            permission: permission
        )
        switch decision {
        case .rejectUnpaired:
            _ = lifecycle.setUserEnabled(true, decision: decision)
            capture.stop()
            requiresAccessibilityPermission = false
            lastError = String(localized: "Pair with this device before sharing input.")
            publishState()
            KLog.log("[InputSharing] Sharing blocked: device not paired", level: .warn)
        case .rejectDisabled:
            _ = lifecycle.setUserEnabled(true, decision: decision)
            capture.stop()
            requiresAccessibilityPermission = false
            lastError = String(localized: "Input sharing is disabled for this device.")
            publishState()
            KLog.log("[InputSharing] Sharing blocked: plugin disabled", level: .warn)
        case .permissionRequired(let required):
            _ = lifecycle.setUserEnabled(true, decision: decision)
            capture.stop()
            requiresAccessibilityPermission = true
            lastError = required.message
            publishState()
            KLog.log("[InputSharing] Sharing blocked: permission required", level: .warn)
        case .stopCapture:
            _ = lifecycle.setUserEnabled(true, decision: decision)
            capture.stop()
            publishState()
        case .startCapture:
            let shouldStart = lifecycle.setUserEnabled(true, decision: decision)
            guard shouldStart else {
                publishState()
                return
            }
            guard capture.start(requestListenAccessIfNeeded: false) else {
                _ = lifecycle.setUserEnabled(false, decision: .stopCapture)
                permissionState = capture.permissionState
                requiresAccessibilityPermission = !permissionState.canCapture
                lastError = capture.lastError ?? String(localized: "Could not start input capture.")
                publishState()
                return
            }
            permissionState = capture.permissionState
            requiresAccessibilityPermission = false
            lastError = nil
            lastRejectReason = nil
            publishState()
            transmit(InputSharingProtocol.encodeSessionState(enabled: true))
            KLog.log("[InputSharing] Sharing enabled for paired device")
        }
    }

    // MARK: - Incoming packets

    func handle(packet: NetworkPacket) {
        guard InputSharingProtocol.handledTypes.contains(packet.type) else { return }
        guard isDevicePaired else {
            KLog.log("[InputSharing] Ignoring packet from unpaired device")
            return
        }
        guard isPluginEnabled else {
            KLog.log("[InputSharing] Ignoring packet: plugin disabled for this device")
            return
        }

        let rawBody = packet.body.mapValues { $0.value }
        if MousepadRequestParser.hasKeyboardFields(rawBody) {
            if let keyboardPlugin = device.plugins["remotekeyboard"] as? RemoteKeyboardPlugin {
                keyboardPlugin.handleKeyboardBody(rawBody, packetType: MousepadRequestParser.requestType)
                lifecycle.setRemoteControlActive(true)
                lastActivityAt = Date()
                publishState()
            } else {
                KLog.log("[InputSharing] Ignoring keyboard payload because remote keyboard is disabled")
            }
        }

        let incoming = InputSharingProtocol.parse(type: packet.type, body: rawBody)
        switch incoming {
        case .release(let deltaX, let deltaY):
            lastReleaseDeltaX = deltaX
            lastReleaseDeltaY = deltaY
            let wasActive = lifecycle.incomingDisable()
            capture.stop()
            releaseHeldIncomingButtons()
            input.stopRemoteInput(for: device, source: "inputsharing")
            publishState()
            if wasActive {
                KLog.log("[InputSharing] Remote released control")
            }
        case .disableRequested:
            let wasActive = lifecycle.incomingDisable()
            capture.stop()
            releaseHeldIncomingButtons()
            input.stopRemoteInput(for: device, source: "inputsharing")
            publishState()
            if wasActive {
                KLog.log("[InputSharing] Remote requested stop; capture released")
            }
        case .enableRequested:
            lastIncomingRequestAt = Date()
            guard device.isPluginSupported("inputsharing") else {
                _ = lifecycle.incomingDisable()
                capture.stop()
                lastError = device.unsupportedFeatureMessage
                publishState()
                KLog.log("[InputSharing] Ignoring remote enable request: remote client does not support input sharing", level: .warn)
                return
            }
            let permission = capture.currentPermission(requestListenAccessIfNeeded: false)
            permissionState = permission
            let decision = InputSharingPolicy.decision(
                isPaired: isDevicePaired,
                isPluginEnabled: isPluginEnabled,
                permission: permission
            )
            if lifecycle.incomingEnable(decision: decision) {
                if capture.start(requestListenAccessIfNeeded: false) {
                    permissionState = capture.permissionState
                    requiresAccessibilityPermission = false
                    lastError = nil
                    KLog.log("[InputSharing] Remote enable request resumed local sharing")
                } else {
                    _ = lifecycle.incomingDisable()
                    lastError = capture.lastError ?? String(localized: "Could not start input capture.")
                    requiresAccessibilityPermission = !permissionState.canCapture
                    KLog.log("[InputSharing] Remote enable request could not start capture", level: .warn)
                }
            } else {
                KLog.log("[InputSharing] Ignoring remote enable request (local opt-in or permission required)")
            }
            publishState()
        case .edgeEntry(let entry):
            lastIncomingRequestAt = Date()
            handleEdgeEntry(entry)
        case .pointer(let request):
            lastIncomingRequestAt = Date()
            handleIncomingPointer(request)
        case .ignored(let reason):
            lastRejectReason = reason
            if reason != .empty {
                KLog.log("[InputSharing] Ignored sharing packet (\(reason))", level: .warn)
            }
        }
    }

    // MARK: - Incoming pointer application

    private func handleEdgeEntry(_ entry: InputSharingEntryPoint) {
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        guard status.canPostEvents else {
            publishPermissionRequired(status)
            return
        }
        let bounds = input.activeScreenBounds()
        guard let target = InputSharingMath.entryPoint(
            exitEdge: entry.edge,
            deltaX: entry.deltaX,
            deltaY: entry.deltaY,
            in: bounds
        ) else { return }
        let current = input.currentPointerLocation()
        let dx = target.x - current.x
        let dy = target.y - current.y
        if abs(dx) >= 0.01 || abs(dy) >= 0.01 {
            guard input.moveMouse(dx: dx, dy: dy) else {
                publishPostFailure()
                return
            }
        }
        lifecycle.setRemoteControlActive(true)
        lastActivityAt = Date()
        lastError = nil
        requiresAccessibilityPermission = false
        input.recordActivity(for: device, source: "inputsharing")
        publishState()
        KLog.log("[InputSharing] Remote edge entry applied")
    }

    private func handleIncomingPointer(_ request: MousepadRequest) {
        guard !request.isEmpty else { return }
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        guard status.canPostEvents else {
            publishPermissionRequired(status)
            return
        }

        var applied = false
        var hadFailure = false

        if let movement = request.movement {
            if input.moveMouse(dx: movement.dx, dy: movement.dy) {
                applied = true
            } else {
                hadFailure = true
                publishPostFailure()
            }
        }
        if let scroll = request.scroll {
            if input.scroll(horizontal: scroll.horizontal, vertical: scroll.vertical) {
                applied = true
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
                if succeeded { heldIncomingButtons.insert(button) }
            case .up(let button):
                succeeded = input.release(button)
                if succeeded { heldIncomingButtons.remove(button) }
            }
            if succeeded {
                applied = true
            } else {
                hadFailure = true
                publishPostFailure()
            }
        }

        if applied && !hadFailure {
            lifecycle.setRemoteControlActive(true)
            lastActivityAt = Date()
            lastError = nil
            requiresAccessibilityPermission = false
            input.recordActivity(for: device, source: "inputsharing")
            publishState()
        }
    }

    // MARK: - Outgoing capture

    private func transmitCapturedPacket(_ packet: InputCapturePacket) {
        guard isDevicePaired, isPluginEnabled, device.isPluginSupported("inputsharing") else { return }
        transmit(packet)
    }

    private func transmit(_ packet: InputCapturePacket) {
        guard isDevicePaired, isPluginEnabled, device.isPluginSupported("inputsharing") else { return }
        let body = packet.body.mapValues { AnyCodable($0.anyValue) }
        device.send(NetworkPacket(type: packet.type, body: body))
    }

    // MARK: - Permission / failure state

    /// Refreshes observable permission state for the UI without prompting.
    /// Revoking permission while sharing stops capture immediately.
    func refreshPermissionState() {
        capture.refreshPermissionState()
        permissionState = capture.permissionState
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status

        if lifecycle.isSharingEnabled && !device.isPluginSupported("inputsharing") {
            _ = lifecycle.setUserEnabled(false, decision: .stopCapture)
            capture.stop()
            requiresAccessibilityPermission = false
            lastError = device.unsupportedFeatureMessage
            publishState()
            KLog.log("[InputSharing] Sharing stopped: remote client does not support input sharing", level: .warn)
            return
        }
        if lifecycle.isSharingEnabled && !capture.permissionState.canCapture {
            _ = lifecycle.permissionRevoked()
            requiresAccessibilityPermission = true
            lastError = capture.permissionState.message
            publishState()
            KLog.log("[InputSharing] Sharing stopped: permission revoked", level: .warn)
            return
        }
        if !lifecycle.isSharingEnabled && capture.isCapturing {
            // Defensive: capture must never outlive the sharing state.
            capture.stop()
        }
        if status.canPostEvents && !requiresAccessibilityPermission {
            lastError = nil
        }
        publishState()
    }

    private func publishPermissionRequired(_ status: AccessibilityPermissionStatus) {
        requiresAccessibilityPermission = true
        lastError = status.actionMessage
        KLog.log("[InputSharing] Accessibility permission required (\(status.rawValue))", level: .warn)
    }

    private func publishPostFailure() {
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        if status.requiresAction {
            publishPermissionRequired(status)
        } else {
            let message = input.lastError ?? String(localized: "Failed to post remote input event")
            lastError = message
            KLog.log("[InputSharing] Remote input event was not delivered", level: .warn)
        }
    }

    private func publishState() {
        isSharingEnabled = lifecycle.isSharingEnabled
        isCapturing = capture.isCapturing
        isRemoteControlActive = lifecycle.isRemoteControlActive
        permissionState = capture.permissionState
    }

    private func releaseHeldIncomingButtons() {
        let buttons = heldIncomingButtons
        heldIncomingButtons.removeAll()
        for button in buttons {
            _ = input.release(button)
        }
    }

    private func teardown() {
        let wasActive = lifecycle.teardown()
        capture.stop()
        releaseHeldIncomingButtons()
        input.stopRemoteInput(for: device, source: "inputsharing")
        isActive = false
        publishState()
        if wasActive {
            KLog.log("[InputSharing] Stopped sharing for device")
        }
    }

    // MARK: - Helpers

    private var isDevicePaired: Bool {
        device.connectionState == .paired && Config.shared.isPaired(deviceId: device.id)
    }

    private var isPluginEnabled: Bool {
        Config.shared.enabledPlugins(for: device.id).contains("inputsharing")
    }
}

#endif
