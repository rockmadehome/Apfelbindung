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
    case escape
    case zoomIn
    case zoomOut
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
    /// Overlay auto-hide delay after the last pointer packet (matches KDE
    /// Connect desktop presenterplugin's 500 ms single-shot timer).
    static let pointerHideDelay: TimeInterval = 0.5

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
            if dx.isFinite, dy.isFinite, dx != 0 || dy != 0 {
                if abs(dx) > RemoteInputMath.maxPointerDelta || abs(dy) > RemoteInputMath.maxPointerDelta {
                    wasClamped = true
                }
                // Presenter gyroscope deltas are normalized fractions and may be
                // much smaller than pointer deltas; keep every non-zero finite
                // packet while bounding pathological values.
                let clampedX = RemoteInputMath.clamp(dx, min: -RemoteInputMath.maxPointerDelta, max: RemoteInputMath.maxPointerDelta)
                let clampedY = RemoteInputMath.clamp(dy, min: -RemoteInputMath.maxPointerDelta, max: RemoteInputMath.maxPointerDelta)
                pointerDelta = PointerDelta(dx: clampedX, dy: clampedY)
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
        let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lowered == "zoom+" { return .zoomIn }
        if lowered == "zoom-" { return .zoomOut }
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
        case "escape", "esc", "keyescape", "keyesc":
            return .escape
        case "zoomin", "zoom+", "zoomplus", "zoomincrement":
            return .zoomIn
        case "zoomout", "zoom-", "zoomminus", "zoomdecrement":
            return .zoomOut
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

    /// Key event mapped to each presenter action. Zoom in/out are sent as
    /// Ctrl+`+`/`-` text keys by Android's PresenterPlugin, not special keys.
    static func targetKey(for action: PresenterAction) -> RemoteSpecialKey? {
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
        case .escape: return .escape
        case .zoomIn, .zoomOut: return nil
        }
    }

    /// Maps Android presenter mousepad.request keyboard packets
    /// (specialKey 8/9/25/14 or Ctrl +/-) to presenter actions for the visible
    /// presenter session state. The key itself is delivered by
    /// RemoteKeyboardPlugin/InputEventController.
    static func action(fromMousepadBody body: [String: Any]) -> PresenterAction? {
        guard let outcome = MousepadRequestParser.keyboardOutcome(body) else { return nil }
        return action(fromKeyboardOutcome: outcome)
    }

    static func action(fromKeyboardOutcome outcome: RemoteKeyboardParseOutcome) -> PresenterAction? {
        guard case .key(let event) = outcome else { return nil }
        return action(fromKeyboardEvent: event)
    }

    static func action(fromKeyboardEvent event: RemoteKeyboardKeyEvent) -> PresenterAction? {
        switch event.key {
        case .special(let key):
            switch key {
            case .pageUp: return .goPrevious
            case .pageDown: return .goNext
            case .f5: return .goFullscreen
            case .escape: return .escape
            default: return nil
            }
        case .text(let text):
            guard event.modifiers.contains(.control) else { return nil }
            switch text.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "+", "=": return .zoomIn
            case "-", "_": return .zoomOut
            default: return nil
            }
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

/// Normalized presenter pointer/laser overlay position. Coordinates are 0...1
/// from the top-left of the active screen display; vertical deltas are scaled
/// by the screen aspect ratio (width / height) as in KDE Connect's presenter
/// plugin, then clamped to the visible area.
struct PresenterPointerState: Equatable {
    static let center: Double = 0.5

    private(set) var x: Double
    private(set) var y: Double
    private(set) var isVisible: Bool

    init(x: Double = PresenterPointerState.center, y: Double = PresenterPointerState.center, isVisible: Bool = false) {
        self.x = x.isFinite ? Self.clamp(x) : Self.center
        self.y = y.isFinite ? Self.clamp(y) : Self.center
        self.isVisible = isVisible
    }

    @discardableResult
    mutating func applyDelta(dx: Double, dy: Double, aspectRatio: Double) -> Bool {
        guard dx.isFinite, dy.isFinite, aspectRatio.isFinite, aspectRatio > 0 else {
            return false
        }
        x = Self.clamp(x + dx)
        y = Self.clamp(y + dy * aspectRatio)
        isVisible = true
        return true
    }

    @discardableResult
    mutating func applyDelta(dx: Double, dy: Double, screenWidth: Double, screenHeight: Double) -> Bool {
        guard screenWidth.isFinite, screenHeight.isFinite, screenWidth > 0, screenHeight > 0 else {
            return false
        }
        return applyDelta(dx: dx, dy: dy, aspectRatio: screenWidth / screenHeight)
    }

    /// Hides the overlay and resets to the center for the next pointer gesture.
    mutating func stop() {
        x = Self.center
        y = Self.center
        isVisible = false
    }

    mutating func reset() {
        stop()
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import Combine
import AppKit

/// Receives `kdeconnect.presenter` actions/pointer events from paired devices
/// and translates them into key/pointer events for the focused Mac app. The
/// observable session state is consumed by the presenter window built in S12.
@MainActor
final class PresenterPlugin: PluginProtocol, ObservableObject {
    let device: Device

    private let input: InputEventController
    private var isActive = false
    private var pointerHideTimer: Timer?

    @Published private(set) var isSessionActive = false
    @Published private(set) var lastAction: PresenterAction?
    @Published private(set) var lastActionDate: Date?
    @Published private(set) var lastPointerAt: Date?
    @Published private(set) var pointerState = PresenterPointerState()
    @Published private(set) var accessibilityStatus: AccessibilityPermissionStatus
    @Published private(set) var requiresAccessibilityPermission = false
    @Published private(set) var lastError: String?

    var isPointerOverlayVisible: Bool { pointerState.isVisible }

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
            stopPointer()
            return
        }
        guard !request.isEmpty else {
            KLog.log("[Presenter] Ignoring empty or unknown presenter packet", level: .warn)
            return
        }

        if let delta = request.pointerDelta {
            applyPointer(delta)
        }
        if let action = request.action {
            applyLegacyAction(action)
        }
    }

    // MARK: - Remote presenter activity

    /// Called by MousepadPlugin when Android's presenter sends slide/fullscreen/
    /// escape/zoom keys through `kdeconnect.mousepad.request`. The key delivery
    /// itself stays in RemoteKeyboardPlugin/InputEventController; here we update
    /// the observable presenter session state immediately even if Accessibility
    /// is not yet granted (the error is still surfaced).
    func recordRemoteAction(_ action: PresenterAction) {
        guard device.connectionState == .paired, Config.shared.isPaired(deviceId: device.id) else {
            KLog.log("[Presenter] Ignoring action from unpaired device")
            return
        }
        guard Config.shared.enabledPlugins(for: device.id).contains("presenter") else {
            KLog.log("[Presenter] Ignoring action: plugin disabled for this device")
            return
        }
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        lastAction = action
        lastActionDate = Date()
        isSessionActive = true
        input.recordActivity(for: device, source: "presenter")
        if status.canPostEvents {
            requiresAccessibilityPermission = false
            lastError = nil
        } else {
            requiresAccessibilityPermission = true
            lastError = status.actionMessage
            KLog.log("[Presenter] Accessibility permission required (\(status.rawValue))", level: .warn)
        }
        KLog.log("[Presenter] Remote action \(action.rawValue)")
    }

    private func applyLegacyAction(_ action: PresenterAction) {
        let status = input.refreshPermissionStatus()
        accessibilityStatus = status
        lastAction = action
        lastActionDate = Date()
        isSessionActive = true
        input.recordActivity(for: device, source: "presenter")
        guard status.canPostEvents else {
            publishPermissionRequired(status)
            return
        }
        guard let key = PresenterActionParser.targetKey(for: action) else {
            requiresAccessibilityPermission = false
            lastError = nil
            return
        }
        if input.pressSpecialKey(key) {
            requiresAccessibilityPermission = false
            lastError = nil
        } else {
            publishPostFailure()
        }
    }

    private func applyPointer(_ delta: PointerDelta) {
        let aspectRatio = PresenterPointerOverlayController.shared.activeScreenAspectRatio()
        guard pointerState.applyDelta(dx: delta.dx, dy: delta.dy, aspectRatio: aspectRatio) else {
            return
        }
        isSessionActive = true
        lastPointerAt = Date()
        requiresAccessibilityPermission = false
        lastError = nil
        input.recordActivity(for: device, source: "presenter-pointer")
        PresenterPointerOverlayController.shared.showPointer(state: pointerState)
        schedulePointerHideTimer()
        KLog.log("[Presenter] Pointer moved")
    }

    private func schedulePointerHideTimer() {
        pointerHideTimer?.invalidate()
        let timer = Timer(timeInterval: PresenterProtocol.pointerHideDelay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stopPointer()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pointerHideTimer = timer
    }

    private func stopPointer() {
        pointerHideTimer?.invalidate()
        pointerHideTimer = nil
        let wasVisible = pointerState.isVisible
        pointerState.stop()
        PresenterPointerOverlayController.shared.hidePointer()
        input.stopRemoteInput(for: device, source: "presenter-pointer")
        if wasVisible {
            KLog.log("[Presenter] Pointer stopped")
        }
    }

    /// Ends the presenter session locally (presenter window exit button) or
    /// on disconnect/plugin stop. Releases overlay, pointer/inhibit state.
    func endSession() {
        pointerHideTimer?.invalidate()
        pointerHideTimer = nil
        let wasActive = isSessionActive || pointerState.isVisible
        isSessionActive = false
        pointerState.reset()
        PresenterPointerOverlayController.shared.hidePointer()
        input.stopRemoteInput(for: device, source: "presenter")
        input.stopRemoteInput(for: device, source: "presenter-pointer")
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

/// Transparent, click-through, always-on-top red-dot/laser overlay used for
/// `kdeconnect.presenter` pointer deltas (Android sends gyroscope dx/dy and
/// stop:true). Never moves the Mac cursor; does not require Accessibility.
@MainActor
final class PresenterPointerOverlayController {
    static let shared = PresenterPointerOverlayController()

    private var window: NSWindow?
    private var pointerView: PresenterPointerView?
    private(set) var renderedState = PresenterPointerState()

    private init() {}

    func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) {
            return screen
        }
        if let screen = NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    func activeScreenAspectRatio() -> Double {
        guard let frame = activeScreen()?.frame,
              frame.width.isFinite, frame.height.isFinite,
              frame.width > 0, frame.height > 0 else {
            return 16.0 / 9.0
        }
        return Double(frame.width / frame.height)
    }

    func showPointer(state: PresenterPointerState) {
        guard state.isVisible else {
            hidePointer()
            return
        }
        renderedState = state
        guard let screen = activeScreen() else { return }
        if window == nil {
            createWindow(frame: screen.frame)
        }
        if window?.frame != screen.frame {
            window?.setFrame(screen.frame, display: true)
        }
        pointerView?.normalizedPoint = CGPoint(x: state.x, y: state.y)
        window?.orderFrontRegardless()
    }

    func hidePointer() {
        renderedState.stop()
        pointerView?.normalizedPoint = CGPoint(x: PresenterPointerState.center, y: PresenterPointerState.center)
        window?.orderOut(nil)
    }

    func cleanup() {
        hidePointer()
        window?.close()
        window = nil
        pointerView = nil
    }

    private func createWindow(frame: NSRect) {
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = false
        let view = PresenterPointerView(frame: NSRect(origin: .zero, size: frame.size))
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        window = panel
        pointerView = view
    }

}

private final class PresenterPointerView: NSView {
    var normalizedPoint = CGPoint(x: PresenterPointerState.center, y: PresenterPointerState.center) {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let center = CGPoint(
            x: normalizedPoint.x * bounds.width,
            y: normalizedPoint.y * bounds.height
        )
        // Soft red laser halo, then a crisp red dot with a bright center.
        NSColor(calibratedRed: 1.0, green: 0.12, blue: 0.08, alpha: 0.16).setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - 18, y: center.y - 18, width: 36, height: 36)).fill()
        NSColor(calibratedRed: 1.0, green: 0.12, blue: 0.08, alpha: 0.32).setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - 11, y: center.y - 11, width: 22, height: 22)).fill()
        NSColor(calibratedRed: 1.0, green: 0.16, blue: 0.12, alpha: 0.95).setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12)).fill()
        NSColor(calibratedWhite: 1.0, alpha: 0.85).setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - 2.5, y: center.y - 2.5, width: 5, height: 5)).fill()
    }
}

#endif
