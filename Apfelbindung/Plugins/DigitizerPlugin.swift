import Foundation

// MARK: - Pure digitizer protocol parsing (shared with Tools/LogicTests)

enum DigitizerTool: String, Equatable, CaseIterable {
    case pen = "Pen"
    case rubber = "Rubber"
}

struct DigitizerSession: Equatable {
    let width: Double
    let height: Double
    let resolutionX: Double
    let resolutionY: Double
    /// When true, `kdeconnect.digitizer` x/y values are already normalized to
    /// 0...1 instead of absolute tablet coordinates `0...width` / `0...height`.
    let isNormalized: Bool
}

struct DigitizerEvent: Equatable {
    let normalizedX: Double?
    let normalizedY: Double?
    let pressure: Double?
    let active: Bool?
    let touching: Bool?
    let tool: DigitizerTool?

    /// True when the packet ends the current stroke/tool contact (`active=false`
    /// leaves hover range, `touching=false` lifts the pen).
    var isLift: Bool {
        touching == false || active == false
    }
}

struct DigitizerPoint: Equatable {
    let normalizedX: Double
    let normalizedY: Double
}

enum DigitizerRejectReason: Equatable {
    case missingAction
    case unknownAction
    case invalidDimensions
    case invalidResolution
    case noSession
    case empty
    case malformed
    case nonFinite
    case outOfRange
    case partialCoordinates
    case invalidPressure
    case invalidTool
    case invalidState
}

enum DigitizerSessionOutcome: Equatable {
    case start(DigitizerSession)
    case end
    case invalid(DigitizerRejectReason)
}

enum DigitizerEventOutcome: Equatable {
    case event(DigitizerEvent)
    case ignored(DigitizerRejectReason)
}

enum DigitizerAction: Equatable {
    case hover(DigitizerPoint, pressure: Double?)
    case penDown(DigitizerPoint, pressure: Double)
    case penDrag(DigitizerPoint, pressure: Double)
    case penUp(DigitizerPoint, pressure: Double?)
}

enum DigitizerProtocol {
    static let eventType = "kdeconnect.digitizer"
    static let sessionType = "kdeconnect.digitizer.session"
    static let handledTypes: [String] = [eventType, sessionType]
    static let maxTabletDimension: Double = 1_000_000

    private enum Action {
        case start
        case end
    }

    private enum NumberResult {
        case value(Double)
        case nonFinite
        case malformed
    }

    /// Parses `kdeconnect.digitizer.session`.
    ///
    /// Standard KDE Connect sends:
    /// `{"action":"start","width":W,"height":H,"resolutionX":RX,"resolutionY":RY}`
    /// and `{"action":"end"}`. Tolerated variants:
    /// - `stop`/`end`/`release` boolean flags or `active: false` for ending,
    ///   `start`/`begin` or `active: true` for starting.
    /// - missing width/height starts a normalized 1x1 session (x/y in 0..1).
    /// - `normalized: true` or `mode`/`coordinateSpace` = `normalized` marks
    ///   absolute-dimension sessions as already-normalized coordinates.
    static func parseSession(_ body: [String: Any]) -> DigitizerSessionOutcome {
        let action: Action
        if let rawAction = present(body, "action") {
            if let string = rawAction as? String {
                switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "start", "begin", "begin_session", "open", "active":
                    action = .start
                case "end", "stop", "close", "cancel", "inactive", "lift":
                    action = .end
                default:
                    return .invalid(.unknownAction)
                }
            } else if let flag = RemoteInputMath.parseBool(rawAction) {
                action = flag ? .start : .end
            } else {
                return .invalid(.malformed)
            }
        } else if RemoteInputMath.parseBool(body["end"]) == true
            || RemoteInputMath.parseBool(body["stop"]) == true
            || RemoteInputMath.parseBool(body["release"]) == true {
            action = .end
        } else if RemoteInputMath.parseBool(body["start"]) == true
            || RemoteInputMath.parseBool(body["begin"]) == true {
            action = .start
        } else if let rawActive = present(body, "active") {
            guard let active = RemoteInputMath.parseBool(rawActive) else {
                return .invalid(.invalidState)
            }
            action = active ? .start : .end
        } else {
            return .invalid(.missingAction)
        }

        guard action == .start else { return .end }

        let rawWidth = present(body, "width") ?? present(body, "tabletWidth")
        let rawHeight = present(body, "height") ?? present(body, "tabletHeight")
        let hasWidth = rawWidth != nil
        let hasHeight = rawHeight != nil
        if hasWidth != hasHeight {
            return .invalid(.invalidDimensions)
        }

        var width = 1.0
        var height = 1.0
        if hasWidth, hasHeight {
            guard case .value(let parsedWidth) = finiteNumber(rawWidth),
                  case .value(let parsedHeight) = finiteNumber(rawHeight),
                  parsedWidth > 0, parsedWidth <= maxTabletDimension,
                  parsedHeight > 0, parsedHeight <= maxTabletDimension else {
                return .invalid(.invalidDimensions)
            }
            width = parsedWidth
            height = parsedHeight
        }

        var resolutionX = 1.0
        if let rawResolutionX = present(body, "resolutionX") {
            guard case .value(let parsed) = finiteNumber(rawResolutionX),
                  parsed > 0, parsed <= maxTabletDimension else {
                return .invalid(.invalidResolution)
            }
            resolutionX = parsed
        }
        var resolutionY = 1.0
        if let rawResolutionY = present(body, "resolutionY") {
            guard case .value(let parsed) = finiteNumber(rawResolutionY),
                  parsed > 0, parsed <= maxTabletDimension else {
                return .invalid(.invalidResolution)
            }
            resolutionY = parsed
        }

        var explicitNormalized: Bool?
        if let rawNormalized = present(body, "normalized") {
            guard let flag = RemoteInputMath.parseBool(rawNormalized) else {
                return .invalid(.malformed)
            }
            explicitNormalized = flag
        }
        if explicitNormalized == nil {
            for key in ["coordinateSpace", "coordinates", "mode"] {
                guard let rawValue = present(body, key) else { continue }
                guard let string = rawValue as? String else {
                    return .invalid(.malformed)
                }
                let normalized = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if ["normalized", "unit", "relative"].contains(normalized) {
                    explicitNormalized = true
                    break
                } else if ["absolute", "tablet", "device"].contains(normalized) {
                    explicitNormalized = false
                    break
                } else {
                    return .invalid(.malformed)
                }
            }
        }

        let isNormalized: Bool
        if let explicitNormalized {
            isNormalized = explicitNormalized
        } else {
            isNormalized = !hasWidth
        }

        return .start(DigitizerSession(
            width: width,
            height: height,
            resolutionX: resolutionX,
            resolutionY: resolutionY,
            isNormalized: isNormalized
        ))
    }

    /// Parses `kdeconnect.digitizer`.
    ///
    /// Absolute coordinates follow the protocol: integer tablet units in
    /// `0...session.width` / `0...session.height` (inclusive). For normalized
    /// sessions (or `normalized: true` sessions) x/y are `0...1` inclusive.
    /// Every present field is validated before any value is accepted, so a
    /// malformed or out-of-range packet is rejected atomically and can never
    /// cause a partial cursor jump.
    static func parseEvent(_ body: [String: Any], session: DigitizerSession?) -> DigitizerEventOutcome {
        guard let session else { return .ignored(.noSession) }

        let rawX = present(body, "x")
        let rawY = present(body, "y")
        if (rawX == nil) != (rawY == nil) {
            return .ignored(.partialCoordinates)
        }

        var normalizedX: Double?
        var normalizedY: Double?
        if let rawX, let rawY {
            let xResult = finiteNumber(rawX)
            let yResult = finiteNumber(rawY)
            if case .nonFinite = xResult { return .ignored(.nonFinite) }
            if case .nonFinite = yResult { return .ignored(.nonFinite) }
            guard case .value(let xValue) = xResult,
                  case .value(let yValue) = yResult else {
                return .ignored(.malformed)
            }
            if session.isNormalized {
                guard xValue >= 0, xValue <= 1, yValue >= 0, yValue <= 1 else {
                    return .ignored(.outOfRange)
                }
                normalizedX = xValue
                normalizedY = yValue
            } else {
                guard xValue >= 0, xValue <= session.width,
                      yValue >= 0, yValue <= session.height else {
                    return .ignored(.outOfRange)
                }
                normalizedX = xValue / session.width
                normalizedY = yValue / session.height
            }
        }

        var pressure: Double?
        if let rawPressure = present(body, "pressure") {
            guard case .value(let value) = finiteNumber(rawPressure),
                  value >= 0, value <= 1 else {
                return .ignored(.invalidPressure)
            }
            pressure = value
        }

        var active: Bool?
        if let rawActive = present(body, "active") {
            guard let flag = RemoteInputMath.parseBool(rawActive) else {
                return .ignored(.invalidState)
            }
            active = flag
        }

        var touching: Bool?
        if let rawTouching = present(body, "touching") {
            guard let flag = RemoteInputMath.parseBool(rawTouching) else {
                return .ignored(.invalidState)
            }
            touching = flag
        }

        var tool: DigitizerTool?
        if let rawTool = present(body, "tool") {
            guard let name = rawTool as? String else {
                return .ignored(.invalidTool)
            }
            switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "pen":
                tool = .pen
            case "rubber", "eraser":
                tool = .rubber
            default:
                return .ignored(.invalidTool)
            }
        }

        if normalizedX == nil, pressure == nil, active == nil, touching == nil, tool == nil {
            return .ignored(.empty)
        }

        return .event(DigitizerEvent(
            normalizedX: normalizedX,
            normalizedY: normalizedY,
            pressure: pressure,
            active: active,
            touching: touching,
            tool: tool
        ))
    }

    private static func present(_ body: [String: Any], _ key: String) -> Any? {
        guard let value = body[key], !(value is NSNull) else { return nil }
        return value
    }

    private static func finiteNumber(_ value: Any?) -> NumberResult {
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

enum DigitizerMath {
    /// Maps normalized 0...1 tablet coordinates onto the active screen bounds.
    static func screenPoint(
        normalizedX: Double,
        normalizedY: Double,
        in bounds: RemotePointerBounds
    ) -> RemotePointerPoint? {
        guard normalizedX.isFinite, normalizedY.isFinite,
              bounds.x.isFinite, bounds.y.isFinite,
              bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0 else {
            return nil
        }
        let nx = RemoteInputMath.clamp(normalizedX, min: 0, max: 1)
        let ny = RemoteInputMath.clamp(normalizedY, min: 0, max: 1)
        return RemotePointerPoint(
            x: bounds.x + nx * bounds.width,
            y: bounds.y + ny * bounds.height
        )
    }
}

/// Pure session/stroke state machine. It turns validated digitizer events into
/// hover/press/drag/lift actions and always emits a matching pen-up when a
/// stroke or session ends.
struct DigitizerStateMachine: Equatable {
    private(set) var session: DigitizerSession?
    private(set) var tool: DigitizerTool = .pen
    private(set) var isToolActive = false
    private(set) var isTouching = false
    private(set) var lastPoint: DigitizerPoint?
    private(set) var lastPressure: Double?

    var isSessionActive: Bool {
        session != nil
    }

    mutating func startSession(_ newSession: DigitizerSession) -> [DigitizerAction] {
        let actions = endSession()
        session = newSession
        tool = .pen
        isToolActive = false
        isTouching = false
        lastPoint = nil
        lastPressure = nil
        return actions
    }

    mutating func endSession() -> [DigitizerAction] {
        var actions: [DigitizerAction] = []
        if isTouching, let point = lastPoint {
            actions.append(.penUp(point, pressure: lastPressure))
        }
        session = nil
        isToolActive = false
        isTouching = false
        lastPoint = nil
        lastPressure = nil
        return actions
    }

    mutating func stop() -> [DigitizerAction] {
        endSession()
    }

    mutating func apply(_ event: DigitizerEvent) -> [DigitizerAction] {
        guard session != nil else { return [] }

        if let eventTool = event.tool {
            tool = eventTool
        }
        let eventPoint: DigitizerPoint?
        if let x = event.normalizedX, let y = event.normalizedY {
            eventPoint = DigitizerPoint(normalizedX: x, normalizedY: y)
            lastPoint = eventPoint
        } else {
            eventPoint = nil
        }
        if let pressure = event.pressure {
            lastPressure = pressure
        }
        let pressureForAction = event.pressure ?? lastPressure ?? 1.0
        let wasTouching = isTouching

        var actions: [DigitizerAction] = []

        if event.active == false || event.touching == false {
            if wasTouching {
                if let point = lastPoint {
                    actions.append(.penUp(point, pressure: event.pressure ?? lastPressure))
                }
                isTouching = false
            }
            if event.active == false {
                isToolActive = false
            } else if event.touching == false {
                isToolActive = true
            }
            return actions
        }

        let targetTouching: Bool
        if let touching = event.touching {
            targetTouching = touching
        } else {
            targetTouching = wasTouching
        }

        if targetTouching {
            guard let point = lastPoint else { return [] }
            isToolActive = true
            if wasTouching {
                if eventPoint != nil || event.pressure != nil {
                    actions.append(.penDrag(point, pressure: pressureForAction))
                }
            } else {
                isTouching = true
                actions.append(.penDown(point, pressure: pressureForAction))
            }
            return actions
        }

        if let point = eventPoint {
            isToolActive = true
            actions.append(.hover(point, pressure: event.pressure ?? lastPressure))
        } else if event.active == true {
            isToolActive = true
        }
        return actions
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import Combine
import CoreGraphics

/// Receives `kdeconnect.digitizer` / `kdeconnect.digitizer.session` from a
/// paired device and moves the Mac cursor absolutely on the active screen.
/// Posting is gated on Accessibility permission, never prompts at launch and
/// exposes observable session/error state for the UI.
@MainActor
final class DigitizerPlugin: PluginProtocol, ObservableObject {
    let device: Device

    private let input: InputEventController
    private let eventSource: CGEventSource?
    private var stateMachine = DigitizerStateMachine()
    private var isActive = false

    @Published private(set) var isSessionActive = false
    @Published private(set) var isToolActive = false
    @Published private(set) var isTouching = false
    @Published private(set) var activeTool: DigitizerTool = .pen
    @Published private(set) var lastPoint: DigitizerPoint?
    @Published private(set) var lastPressure: Double?
    @Published private(set) var lastEventAt: Date?
    @Published private(set) var lastRejectReason: DigitizerRejectReason?
    @Published private(set) var accessibilityStatus: AccessibilityPermissionStatus
    @Published private(set) var requiresAccessibilityPermission = false
    @Published private(set) var lastError: String?

    init(device: Device, input: InputEventController? = nil) {
        self.device = device
        let controller = input ?? InputEventController.shared
        self.input = controller
        self.eventSource = CGEventSource(stateID: .hidSystemState)
        self.accessibilityStatus = controller.permissionStatus
    }

    // MARK: - PluginProtocol

    func canHandle(type: String) -> Bool {
        DigitizerProtocol.handledTypes.contains(type)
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
        guard DigitizerProtocol.handledTypes.contains(packet.type) else { return }
        guard device.connectionState == .paired, Config.shared.isPaired(deviceId: device.id) else {
            KLog.log("[Digitizer] Ignoring packet from unpaired device")
            return
        }
        guard Config.shared.enabledPlugins(for: device.id).contains("digitizer") else {
            KLog.log("[Digitizer] Ignoring packet: plugin disabled for this device")
            return
        }

        let rawBody = packet.body.mapValues { $0.value }
        if packet.type == DigitizerProtocol.sessionType {
            handleSession(rawBody)
        } else {
            handleEvent(rawBody)
        }
    }

    // MARK: - Packet handling

    private func handleSession(_ rawBody: [String: Any]) {
        switch DigitizerProtocol.parseSession(rawBody) {
        case .invalid(let reason):
            lastRejectReason = reason
            KLog.log("[Digitizer] Ignoring malformed session packet (\(reason))", level: .warn)
        case .end:
            endSession()
        case .start(let session):
            guard ensurePermission() else { return }
            let endActions = stateMachine.startSession(session)
            if !endActions.isEmpty {
                apply(endActions, permissionAlreadyChecked: true)
            }
            lastRejectReason = nil
            lastError = nil
            requiresAccessibilityPermission = false
            syncPublishedState()
            isSessionActive = true
            input.recordActivity(for: device, source: "digitizer")
            KLog.log("[Digitizer] Session started")
        }
    }

    private func handleEvent(_ rawBody: [String: Any]) {
        switch DigitizerProtocol.parseEvent(rawBody, session: stateMachine.session) {
        case .ignored(let reason):
            lastRejectReason = reason
            if reason != .noSession {
                KLog.log("[Digitizer] Rejected digitizer packet (\(reason))", level: .warn)
            }
        case .event(let event):
            guard ensurePermission() else { return }
            let actions = stateMachine.apply(event)
            if !actions.isEmpty {
                apply(actions, permissionAlreadyChecked: true)
            }
            syncPublishedState()
            lastRejectReason = nil
            lastError = nil
            requiresAccessibilityPermission = false
            lastEventAt = Date()
            input.recordActivity(for: device, source: "digitizer")
        }
    }

    private func endSession() {
        let wasActive = stateMachine.isSessionActive
        let actions = stateMachine.endSession()
        if !actions.isEmpty, ensurePermission() {
            apply(actions, permissionAlreadyChecked: true)
        }
        input.stopRemoteInput(for: device, source: "digitizer")
        syncPublishedState()
        isSessionActive = false
        if wasActive {
            KLog.log("[Digitizer] Session ended")
        }
    }

    private func teardown() {
        let actions = stateMachine.endSession()
        if !actions.isEmpty {
            let status = input.refreshPermissionStatus()
            accessibilityStatus = status
            if status.canPostEvents {
                apply(actions, permissionAlreadyChecked: true)
            }
        }
        stateMachine = DigitizerStateMachine()
        isActive = false
        isSessionActive = false
        isToolActive = false
        isTouching = false
        activeTool = .pen
        lastPoint = nil
        lastPressure = nil
        input.stopRemoteInput(for: device, source: "digitizer")
        KLog.log("[Digitizer] Stopped remote input for device")
    }

    private func syncPublishedState() {
        isSessionActive = stateMachine.isSessionActive
        isToolActive = stateMachine.isToolActive
        isTouching = stateMachine.isTouching
        activeTool = stateMachine.tool
        lastPoint = stateMachine.lastPoint
        lastPressure = stateMachine.lastPressure
    }

    // MARK: - CGEvent posting

    private func apply(_ actions: [DigitizerAction], permissionAlreadyChecked: Bool) {
        guard permissionAlreadyChecked || ensurePermission() else { return }
        let bounds = input.activeScreenBounds()
        for action in actions {
            switch action {
            case .hover(let point, let pressure):
                guard let screenPoint = DigitizerMath.screenPoint(
                    normalizedX: point.normalizedX,
                    normalizedY: point.normalizedY,
                    in: bounds
                ) else { continue }
                _ = postMouse(
                    type: .mouseMoved,
                    screenPoint: screenPoint,
                    normalizedPoint: point,
                    pressure: pressure ?? 0,
                    buttons: 0
                )
            case .penDown(let point, let pressure):
                guard let screenPoint = DigitizerMath.screenPoint(
                    normalizedX: point.normalizedX,
                    normalizedY: point.normalizedY,
                    in: bounds
                ) else { continue }
                _ = postMouse(
                    type: .leftMouseDown,
                    screenPoint: screenPoint,
                    normalizedPoint: point,
                    pressure: pressure,
                    buttons: 1
                )
            case .penDrag(let point, let pressure):
                guard let screenPoint = DigitizerMath.screenPoint(
                    normalizedX: point.normalizedX,
                    normalizedY: point.normalizedY,
                    in: bounds
                ) else { continue }
                _ = postMouse(
                    type: .leftMouseDragged,
                    screenPoint: screenPoint,
                    normalizedPoint: point,
                    pressure: pressure,
                    buttons: 1
                )
            case .penUp(let point, let pressure):
                let fallback = input.currentPointerLocation()
                let screenPoint = DigitizerMath.screenPoint(
                    normalizedX: point.normalizedX,
                    normalizedY: point.normalizedY,
                    in: bounds
                ) ?? fallback
                _ = postMouse(
                    type: .leftMouseUp,
                    screenPoint: screenPoint,
                    normalizedPoint: point,
                    pressure: pressure ?? 0,
                    buttons: 0
                )
            }
        }
    }

    private func postMouse(
        type: CGEventType,
        screenPoint: RemotePointerPoint,
        normalizedPoint: DigitizerPoint,
        pressure: Double,
        buttons: Int64
    ) -> Bool {
        guard let event = CGEvent(
            mouseEventSource: eventSource,
            mouseType: type,
            mouseCursorPosition: CGPoint(x: screenPoint.x, y: screenPoint.y),
            mouseButton: .left
        ) else {
            publishPostFailure(String(localized: "Could not create digitizer pointer event"))
            return false
        }
        let nx = RemoteInputMath.clamp(normalizedPoint.normalizedX, min: 0, max: 1)
        let ny = RemoteInputMath.clamp(normalizedPoint.normalizedY, min: 0, max: 1)
        event.setIntegerValueField(.tabletEventPointX, value: Int64((nx * 65535).rounded()))
        event.setIntegerValueField(.tabletEventPointY, value: Int64((ny * 65535).rounded()))
        event.setDoubleValueField(.tabletEventPointPressure, value: RemoteInputMath.clamp(pressure, min: 0, max: 1))
        event.setIntegerValueField(.tabletEventPointButtons, value: buttons)
        event.setIntegerValueField(.mouseEventSubtype, value: Int64(CGEventMouseSubtype.tabletPoint.rawValue))
        event.post(tap: .cghidEventTap)
        return true
    }

    // MARK: - Permission / failure state

    /// Refreshes the observable permission state for the UI without prompting.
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

    private func ensurePermission() -> Bool {
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        guard status.canPostEvents else {
            publishPermissionRequired(status)
            return false
        }
        return true
    }

    private func publishPermissionRequired(_ status: AccessibilityPermissionStatus) {
        requiresAccessibilityPermission = true
        lastError = status.actionMessage
        KLog.log("[Digitizer] Accessibility permission required (\(status.rawValue))", level: .warn)
    }

    private func publishPostFailure(_ message: String) {
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        if status.requiresAction {
            publishPermissionRequired(status)
        } else {
            lastError = message
            KLog.log("[Digitizer] \(message)", level: .warn)
        }
    }
}

#endif
