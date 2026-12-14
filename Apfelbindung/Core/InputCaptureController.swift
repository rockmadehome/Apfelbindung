import Foundation

// MARK: - Pure input-capture permission and encoding helpers (shared with Tools/LogicTests)

enum InputCapturePermission: Equatable {
    case granted
    case accessibilityRequired(AccessibilityPermissionStatus)
    case listenAccessRequired
    case denied

    var canCapture: Bool {
        self == .granted
    }

    var requiresAction: Bool {
        !canCapture
    }

    var message: String {
        switch self {
        case .granted:
            return ""
        case .accessibilityRequired(let status):
            return status.actionMessage
        case .listenAccessRequired:
            return String(localized: "Input Monitoring permission is required. Enable Apfelbindung in System Settings > Privacy & Security > Input Monitoring, then try again.")
        case .denied:
            return String(localized: "Input capture permission is denied. Enable Apfelbindung in System Settings > Privacy & Security > Accessibility and Input Monitoring, then try again.")
        }
    }
}

enum InputCapturePermissionPolicy {
    /// Input sharing requires both the existing Accessibility posting trust and
    /// listen-event access for a listen-only CGEventTap. A missing listen access
    /// is reported as `listenAccessRequired` until the app has explicitly asked
    /// (from a user-initiated enable toggle), after which it is `denied`.
    static func evaluate(
        accessibility: AccessibilityPermissionStatus,
        listenAccess: Bool,
        listenRequested: Bool
    ) -> InputCapturePermission {
        guard accessibility.canPostEvents else {
            return .accessibilityRequired(accessibility)
        }
        if listenAccess { return .granted }
        return listenRequested ? .denied : .listenAccessRequired
    }
}

enum InputCapturePayloadValue: Equatable {
    case bool(Bool)
    case number(Double)
    case integer(Int)
    case string(String)

    var anyValue: Any {
        switch self {
        case .bool(let value): return value
        case .number(let value): return value
        case .integer(let value): return value
        case .string(let value): return value
        }
    }
}

struct InputCapturePacket: Equatable {
    static let mousepadRequestType = "kdeconnect.mousepad.request"
    let type: String
    let body: [String: InputCapturePayloadValue]
}

enum InputCaptureEvent: Equatable {
    case mouseMove(dx: Double, dy: Double)
    case mouseButton(RemoteMouseButton, down: Bool)
    case scroll(horizontal: Double, vertical: Double)
    case key(text: String?, specialKey: RemoteSpecialKey?, modifiers: RemoteKeyModifiers)
}

struct InputCaptureModifierFlags: Equatable {
    var shift = false
    var control = false
    var option = false
    var command = false

    var remoteModifiers: RemoteKeyModifiers {
        var modifiers: RemoteKeyModifiers = []
        if shift { modifiers.insert(.shift) }
        if control { modifiers.insert(.control) }
        if option { modifiers.insert(.option) }
        if command { modifiers.insert(.command) }
        return modifiers
    }
}

enum InputCaptureKeyMap {
    /// Maps a macOS virtual key code to a special key. Letter keys (including
    /// the presenter-style `.keyB`) are always forwarded as text characters.
    static func specialKey(forVirtualKeyCode code: UInt16) -> RemoteSpecialKey? {
        for key in RemoteSpecialKey.allCases where key != .keyB && key.virtualKeyCode == code {
            return key
        }
        return nil
    }

    /// KDE Connect `mousepad.request` specialKey codes (1...32). Space and
    /// letter B have no dedicated code and are sent as text.
    static func kdeSpecialKeyCode(for key: RemoteSpecialKey) -> Int? {
        switch key {
        case .backspace: return 1
        case .tab: return 2
        case .left: return 4
        case .up: return 5
        case .right: return 6
        case .down: return 7
        case .pageUp: return 8
        case .pageDown: return 9
        case .home: return 10
        case .end: return 11
        case .returnKey: return 12
        case .deleteForward: return 13
        case .escape: return 14
        case .f1: return 21
        case .f2: return 22
        case .f3: return 23
        case .f4: return 24
        case .f5: return 25
        case .f6: return 26
        case .f7: return 27
        case .f8: return 28
        case .f9: return 29
        case .f10: return 30
        case .f11: return 31
        case .f12: return 32
        case .space, .keyB: return nil
        }
    }
}

enum InputCaptureEncoder {
    static let maxTextBytes = 256

    static func encode(_ event: InputCaptureEvent) -> InputCapturePacket? {
        switch event {
        case .mouseMove(let dx, let dy):
            guard let delta = RemoteInputMath.normalizePointerDelta(dx: dx, dy: dy) else {
                return nil
            }
            return InputCapturePacket(
                type: InputCapturePacket.mousepadRequestType,
                body: [
                    "dx": .number(delta.dx),
                    "dy": .number(delta.dy)
                ]
            )

        case .mouseButton(let button, let down):
            var body: [String: InputCapturePayloadValue] = [:]
            switch button {
            case .left:
                body[down ? "singlehold" : "singlerelease"] = .bool(true)
            case .right:
                guard down else { return nil }
                body["rightclick"] = .bool(true)
            case .middle:
                guard down else { return nil }
                body["middleclick"] = .bool(true)
            }
            return InputCapturePacket(type: InputCapturePacket.mousepadRequestType, body: body)

        case .scroll(let horizontal, let vertical):
            guard horizontal.isFinite, vertical.isFinite else { return nil }
            let maxDelta = RemoteInputMath.maxScrollDelta
            let clampedHorizontal = RemoteInputMath.clamp(horizontal, min: -maxDelta, max: maxDelta)
            let clampedVertical = RemoteInputMath.clamp(vertical, min: -maxDelta, max: maxDelta)
            guard clampedHorizontal != 0 || clampedVertical != 0 else { return nil }
            return InputCapturePacket(
                type: InputCapturePacket.mousepadRequestType,
                body: [
                    "scroll": .bool(true),
                    "dx": .number(clampedHorizontal),
                    "dy": .number(clampedVertical)
                ]
            )

        case .key(let text, let specialKey, let modifiers):
            return encodeKey(text: text, specialKey: specialKey, modifiers: modifiers)
        }
    }

    static func encodeKey(
        text: String?,
        specialKey: RemoteSpecialKey?,
        modifiers: RemoteKeyModifiers
    ) -> InputCapturePacket? {
        var body: [String: InputCapturePayloadValue] = [:]
        if let specialKey {
            switch specialKey {
            case .space:
                body["key"] = .string(" ")
            case .keyB:
                body["key"] = .string("b")
            default:
                guard let code = InputCaptureKeyMap.kdeSpecialKeyCode(for: specialKey) else {
                    return nil
                }
                body["specialKey"] = .integer(code)
            }
        } else if let text {
            guard isValidText(text) else { return nil }
            body["key"] = .string(text)
        } else {
            return nil
        }
        body["shift"] = .bool(modifiers.contains(.shift))
        body["ctrl"] = .bool(modifiers.contains(.control))
        body["alt"] = .bool(modifiers.contains(.option))
        body["super"] = .bool(modifiers.contains(.command))
        return InputCapturePacket(type: InputCapturePacket.mousepadRequestType, body: body)
    }

    static func isValidText(_ text: String) -> Bool {
        guard !text.isEmpty, text.utf8.count <= maxTextBytes else { return false }
        return !text.unicodeScalars.contains { scalar in
            scalar.value == 0 || scalar.value < 0x20 || scalar.value == 0x7f
        }
    }
}

/// Pure capture state: tracks forwarded events, held left-button state and tap
/// re-enable accounting, and produces deterministic release packets on stop.
struct InputCaptureState: Equatable {
    private(set) var isCapturing = false
    private(set) var heldLeftButton = false
    private(set) var forwardedEventCount = 0
    private(set) var droppedEventCount = 0
    private(set) var tapReenableCount = 0

    @discardableResult
    mutating func start() -> Bool {
        guard !isCapturing else { return true }
        isCapturing = true
        heldLeftButton = false
        return true
    }

    mutating func recordForwarded(_ packet: InputCapturePacket) {
        guard isCapturing else { return }
        forwardedEventCount += 1
        if packet.body["singlehold"] == .bool(true) {
            heldLeftButton = true
        } else if packet.body["singlerelease"] == .bool(true) {
            heldLeftButton = false
        }
    }

    mutating func recordDropped() {
        droppedEventCount += 1
    }

    mutating func noteTapReenabled() {
        tapReenableCount += 1
    }

    /// Stops capture and returns the release packets that must be sent for any
    /// still-held input so the remote device never keeps a stuck button.
    mutating func stop() -> [InputCapturePacket] {
        var releases: [InputCapturePacket] = []
        if heldLeftButton, let release = InputCaptureEncoder.encode(.mouseButton(.left, down: false)) {
            releases.append(release)
        }
        isCapturing = false
        heldLeftButton = false
        return releases
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import Combine
import CoreFoundation
import CoreGraphics

/// Thread-safe bridge between the C event-tap callback and the main actor.
private final class InputCaptureTapBox: @unchecked Sendable {
    private let lock = NSLock()
    private var active = false
    private var generation: UInt64 = 0
    private var machPort: CFMachPort?
    private var runLoop: CFRunLoop?
    private var source: CFRunLoopSource?
    private var onPacket: ((InputCapturePacket, UInt64) -> Void)?
    private var onTapReenabled: ((UInt64) -> Void)?
    private var startFailure: String?
    let readySemaphore = DispatchSemaphore(value: 0)
    let finishedSemaphore = DispatchSemaphore(value: 0)

    func configure(
        onPacket: @escaping (InputCapturePacket, UInt64) -> Void,
        onTapReenabled: @escaping (UInt64) -> Void
    ) {
        lock.lock()
        self.onPacket = onPacket
        self.onTapReenabled = onTapReenabled
        lock.unlock()
    }

    func activate(generation: UInt64) {
        lock.lock()
        self.generation = generation
        active = true
        lock.unlock()
    }

    func deactivate() {
        lock.lock()
        active = false
        generation &+= 1
        lock.unlock()
    }

    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return active
    }

    var failure: String? {
        lock.lock()
        defer { lock.unlock() }
        return startFailure
    }

    func failStart(_ message: String) {
        lock.lock()
        startFailure = message
        active = false
        lock.unlock()
        readySemaphore.signal()
    }

    func attach(machPort: CFMachPort, source: CFRunLoopSource?, runLoop: CFRunLoop) {
        lock.lock()
        self.machPort = machPort
        self.source = source
        self.runLoop = runLoop
        lock.unlock()
    }

    func signalReady() {
        readySemaphore.signal()
    }

    func signalFinished() {
        finishedSemaphore.signal()
    }

    func clearResources() {
        lock.lock()
        machPort = nil
        source = nil
        runLoop = nil
        lock.unlock()
    }

    func requestStop() {
        lock.lock()
        let tap = machPort
        let runLoop = self.runLoop
        lock.unlock()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let runLoop {
            CFRunLoopStop(runLoop)
        }
    }

    func forceCleanup() {
        lock.lock()
        let tap = machPort
        let source = self.source
        let runLoop = self.runLoop
        lock.unlock()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoop, let source {
            CFRunLoopRemoveSource(runLoop, source, .defaultMode)
        }
    }

    func handleTapEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            guard active else {
                lock.unlock()
                return
            }
            let tap = machPort
            let generation = self.generation
            let callback = onTapReenabled
            lock.unlock()
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            callback?(generation)
            return
        }

        lock.lock()
        guard active, let onPacket else {
            lock.unlock()
            return
        }
        let generation = self.generation
        lock.unlock()

        guard let captureEvent = InputCaptureCGEvents.event(from: type, event: event),
              let packet = InputCaptureEncoder.encode(captureEvent) else {
            return
        }
        onPacket(packet, generation)
    }
}

private func inputCaptureTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let refcon {
        let box = Unmanaged<InputCaptureTapBox>.fromOpaque(refcon).takeUnretainedValue()
        box.handleTapEvent(type: type, event: event)
    }
    return Unmanaged.passUnretained(event)
}

private enum InputCaptureCGEvents {
    static func event(from type: CGEventType, event: CGEvent) -> InputCaptureEvent? {
        switch type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            let dx = event.getDoubleValueField(.mouseEventDeltaX)
            let dy = event.getDoubleValueField(.mouseEventDeltaY)
            return .mouseMove(dx: dx, dy: dy)

        case .leftMouseDown:
            return .mouseButton(.left, down: true)
        case .leftMouseUp:
            return .mouseButton(.left, down: false)
        case .rightMouseDown:
            return .mouseButton(.right, down: true)
        case .rightMouseUp:
            return .mouseButton(.right, down: false)
        case .otherMouseDown:
            let buttonNumber = event.getIntegerValueField(.mouseEventButtonNumber)
            return buttonNumber == 2 ? .mouseButton(.middle, down: true) : nil
        case .otherMouseUp:
            let buttonNumber = event.getIntegerValueField(.mouseEventButtonNumber)
            return buttonNumber == 2 ? .mouseButton(.middle, down: false) : nil

        case .scrollWheel:
            let vertical = event.getDoubleValueField(.scrollWheelEventDeltaAxis1)
            let horizontal = event.getDoubleValueField(.scrollWheelEventDeltaAxis2)
            return .scroll(horizontal: horizontal, vertical: vertical)

        case .keyDown:
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return nil }
            let keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            let modifiers = modifiers(from: event.flags).remoteModifiers
            if let special = InputCaptureKeyMap.specialKey(forVirtualKeyCode: keyCode) {
                if special == .space {
                    return .key(text: " ", specialKey: nil, modifiers: modifiers)
                }
                return .key(text: nil, specialKey: special, modifiers: modifiers)
            }
            guard let text = unicodeString(from: event) else { return nil }
            return .key(text: text, specialKey: nil, modifiers: modifiers)

        default:
            return nil
        }
    }

    static func modifiers(from flags: CGEventFlags) -> InputCaptureModifierFlags {
        var result = InputCaptureModifierFlags()
        result.shift = flags.contains(.maskShift)
        result.control = flags.contains(.maskControl)
        result.option = flags.contains(.maskAlternate)
        result.command = flags.contains(.maskCommand)
        return result
    }

    static func unicodeString(from event: CGEvent) -> String? {
        var length = 0
        var chars = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(
            maxStringLength: chars.count,
            actualStringLength: &length,
            unicodeString: &chars
        )
        guard length > 0, length <= chars.count else { return nil }
        let text = String(utf16CodeUnits: chars, count: length)
        return InputCaptureEncoder.isValidText(text) ? text : nil
    }
}

/// Listen-only CGEventTap capture controller for input sharing. Runs the tap on
/// its own thread/run loop so the local Mac keeps working (no event suppression)
/// and stops deterministically on disable/disconnect/unpair/quit.
@MainActor
final class InputCaptureController: ObservableObject {
    @Published private(set) var isCapturing = false
    @Published private(set) var permissionState: InputCapturePermission
    @Published private(set) var lastError: String?
    @Published private(set) var capturedEventCount = 0
    @Published private(set) var tapReenableCount = 0

    /// Stream of encoded packets. Called on the main actor.
    var onPacket: ((InputCapturePacket) -> Void)?

    private let accessibility: AccessibilityPermission
    private var listenAccessRequested = false
    private var state = InputCaptureState()
    private var captureBox: InputCaptureTapBox?
    private var captureThread: Thread?
    private var captureGeneration: UInt64 = 0

    private static var activeControllers: [ObjectIdentifier: InputCaptureController] = [:]

    init(accessibility: AccessibilityPermission? = nil) {
        self.accessibility = accessibility ?? AccessibilityPermission.shared
        let listenAccess = CGPreflightListenEventAccess()
        self.permissionState = InputCapturePermissionPolicy.evaluate(
            accessibility: self.accessibility.status,
            listenAccess: listenAccess,
            listenRequested: false
        )
    }

    /// Preflights permission without prompting. Only when
    /// `requestListenAccessIfNeeded` is true (user-initiated enable toggle)
    /// does it request listen-event access from the system.
    func currentPermission(requestListenAccessIfNeeded: Bool = false) -> InputCapturePermission {
        accessibility.refresh()
        var listenAccess = CGPreflightListenEventAccess()
        if !listenAccess && requestListenAccessIfNeeded && accessibility.status.canPostEvents {
            listenAccessRequested = true
            _ = CGRequestListenEventAccess()
            listenAccess = CGPreflightListenEventAccess()
        }
        let updated = InputCapturePermissionPolicy.evaluate(
            accessibility: accessibility.status,
            listenAccess: listenAccess,
            listenRequested: listenAccessRequested
        )
        if permissionState != updated {
            permissionState = updated
        }
        return updated
    }

    private func resolvePermission(requestListenAccessIfNeeded: Bool) -> InputCapturePermission {
        let permission = currentPermission(requestListenAccessIfNeeded: requestListenAccessIfNeeded)
        if permission.canCapture {
            if !isCapturing {
                lastError = nil
            }
        } else {
            lastError = permission.message
        }
        return permission
    }

    @discardableResult
    func start(requestListenAccessIfNeeded: Bool = true) -> Bool {
        if isCapturing { return true }
        let permission = resolvePermission(requestListenAccessIfNeeded: requestListenAccessIfNeeded)
        guard permission.canCapture else {
            KLog.log("[InputSharing] Input capture blocked: permission required", level: .warn)
            return false
        }

        captureGeneration &+= 1
        let generation = captureGeneration
        let box = InputCaptureTapBox()
        box.configure(
            onPacket: { [weak self] packet, packetGeneration in
                Task { @MainActor [weak self] in
                    self?.deliver(packet, generation: packetGeneration)
                }
            },
            onTapReenabled: { [weak self] callbackGeneration in
                Task { @MainActor [weak self] in
                    self?.handleTapReenabled(generation: callbackGeneration)
                }
            }
        )
        box.activate(generation: generation)

        let thread = Thread {
            defer { box.signalFinished() }
            var mask: CGEventMask = 0
            let interesting: [CGEventType] = [
                .mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged,
                .otherMouseDragged, .scrollWheel, .keyDown, .flagsChanged
            ]
            for type in interesting {
                mask |= CGEventMask(1) << CGEventMask(type.rawValue)
            }
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .listenOnly,
                eventsOfInterest: mask,
                callback: inputCaptureTapCallback,
                userInfo: Unmanaged.passUnretained(box).toOpaque()
            ) else {
                box.failStart(String(localized: "Could not create input capture tap. Check Accessibility and Input Monitoring permissions."))
                return
            }
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            guard let runLoop = CFRunLoopGetCurrent() else {
                CGEvent.tapEnable(tap: tap, enable: false)
                CFMachPortInvalidate(tap)
                box.failStart(String(localized: "Could not get input capture run loop."))
                return
            }
            box.attach(machPort: tap, source: source, runLoop: runLoop)
            if let source {
                CFRunLoopAddSource(runLoop, source, .defaultMode)
            }
            CGEvent.tapEnable(tap: tap, enable: true)
            box.signalReady()
            // Run in short slices while active so stop() is deterministic even
            // if CFRunLoopStop races with the first run-loop entry.
            while box.isActive {
                _ = CFRunLoopRunInMode(.defaultMode, 0.05, false)
            }
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source {
                CFRunLoopRemoveSource(runLoop, source, .defaultMode)
            }
            CFMachPortInvalidate(tap)
            box.clearResources()
        }
        thread.name = "Apfelbindung.InputCapture"
        thread.start()

        let ready = box.readySemaphore.wait(timeout: .now() + 2.0)
        if ready == .timedOut || box.failure != nil || !box.isActive {
            let message = box.failure ?? (ready == .timedOut ? String(localized: "Input capture timed out starting") : String(localized: "Input capture could not start"))
            box.deactivate()
            box.requestStop()
            _ = box.finishedSemaphore.wait(timeout: .now() + 1.0)
            box.forceCleanup()
            lastError = message
            state = InputCaptureState()
            isCapturing = false
            KLog.log("[InputSharing] Input capture failed to start", level: .warn)
            return false
        }

        captureBox = box
        captureThread = thread
        state.start()
        isCapturing = true
        capturedEventCount = state.forwardedEventCount
        tapReenableCount = state.tapReenableCount
        lastError = nil
        Self.activeControllers[ObjectIdentifier(self)] = self
        KLog.log("[InputSharing] Input capture started (listen-only)")
        return true
    }

    /// Deterministically stops capture: disables the tap, stops the dedicated
    /// run loop, invalidates the mach port, joins the thread and sends release
    /// packets for any held local input.
    func stop() {
        captureGeneration &+= 1
        if let box = captureBox {
            box.deactivate()
            box.requestStop()
            if box.finishedSemaphore.wait(timeout: .now() + 1.0) == .timedOut {
                box.forceCleanup()
                _ = box.finishedSemaphore.wait(timeout: .now() + 0.5)
            }
            box.clearResources()
            captureBox = nil
        }
        captureThread = nil
        let releases = state.stop()
        let wasCapturing = isCapturing
        isCapturing = false
        capturedEventCount = state.forwardedEventCount
        tapReenableCount = state.tapReenableCount
        Self.activeControllers.removeValue(forKey: ObjectIdentifier(self))
        for release in releases {
            onPacket?(release)
        }
        if wasCapturing {
            KLog.log("[InputSharing] Input capture stopped")
        }
    }

    /// Refreshes permission state for the UI (for example after returning from
    /// System Settings) without prompting. Revoking permission stops capture
    /// immediately.
    func refreshPermissionState() {
        let permission = currentPermission(requestListenAccessIfNeeded: false)
        if isCapturing && !permission.canCapture {
            lastError = permission.message
            stop()
            KLog.log("[InputSharing] Input capture stopped: permission revoked", level: .warn)
        }
    }

    private func deliver(_ packet: InputCapturePacket, generation: UInt64) {
        guard isCapturing, generation == captureGeneration else { return }
        state.recordForwarded(packet)
        capturedEventCount = state.forwardedEventCount
        onPacket?(packet)
    }

    private func handleTapReenabled(generation: UInt64) {
        guard isCapturing, generation == captureGeneration else { return }
        state.noteTapReenabled()
        tapReenableCount = state.tapReenableCount
        KLog.log("[InputSharing] Event tap re-enabled after disable event")
    }

    @MainActor
    static func stopAllActiveControllers() {
        for controller in Array(activeControllers.values) {
            controller.stop()
        }
        activeControllers.removeAll()
    }
}

#endif
