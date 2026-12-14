import Foundation

// MARK: - Pure remote-input helpers (shared with Tools/LogicTests)

enum RemoteMouseButton: Equatable, CaseIterable {
    case left
    case right
    case middle
}

struct RemotePointerPoint: Equatable {
    let x: Double
    let y: Double
}

struct RemotePointerBounds: Equatable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double
}

struct PointerDelta: Equatable {
    let dx: Double
    let dy: Double
}

struct RemoteScrollDelta: Equatable {
    let horizontal: Int32
    let vertical: Int32

    var isZero: Bool {
        horizontal == 0 && vertical == 0
    }
}

struct RemoteKeyModifiers: OptionSet, Equatable {
    let rawValue: Int

    static let shift = RemoteKeyModifiers(rawValue: 1 << 0)
    static let control = RemoteKeyModifiers(rawValue: 1 << 1)
    static let option = RemoteKeyModifiers(rawValue: 1 << 2)
    static let command = RemoteKeyModifiers(rawValue: 1 << 3)

    static let all: RemoteKeyModifiers = [.shift, .control, .option, .command]
}

enum RemoteSpecialKey: Equatable, CaseIterable {
    case backspace
    case tab
    case left
    case up
    case right
    case down
    case pageUp
    case pageDown
    case home
    case end
    case returnKey
    case deleteForward
    case escape
    case f1
    case f2
    case f3
    case f4
    case f5
    case f6
    case f7
    case f8
    case f9
    case f10
    case f11
    case f12
    case space
    case keyB

    /// macOS virtual key code (`kVK_*`) for the key. Pure data so the mapping
    /// can be asserted in logic tests without linking Carbon/CoreGraphics.
    var virtualKeyCode: UInt16 {
        switch self {
        case .backspace: return 0x33
        case .tab: return 0x30
        case .left: return 0x7B
        case .right: return 0x7C
        case .down: return 0x7D
        case .up: return 0x7E
        case .pageUp: return 0x74
        case .pageDown: return 0x79
        case .home: return 0x73
        case .end: return 0x77
        case .returnKey: return 0x24
        case .deleteForward: return 0x75
        case .escape: return 0x35
        case .f1: return 0x7A
        case .f2: return 0x78
        case .f3: return 0x63
        case .f4: return 0x76
        case .f5: return 0x60
        case .f6: return 0x61
        case .f7: return 0x62
        case .f8: return 0x64
        case .f9: return 0x65
        case .f10: return 0x6D
        case .f11: return 0x67
        case .f12: return 0x6F
        case .space: return 0x31
        case .keyB: return 0x0B
        }
    }
}

enum RemoteInputMath {
    /// Largest per-packet pointer delta accepted from a remote device.
    static let maxPointerDelta: Double = 4096
    /// Deltas smaller than this are treated as no movement.
    static let minEffectivePointerDelta: Double = 0.01
    /// Largest scroll delta (lines) accepted per packet.
    static let maxScrollDelta: Double = 32

    static func clamp(_ value: Double, min lower: Double, max upper: Double) -> Double {
        Swift.min(Swift.max(value, lower), upper)
    }

    /// Normalizes a relative pointer delta. Non-finite values are rejected and
    /// oversized deltas are clamped to `maxPointerDelta`.
    static func normalizePointerDelta(dx: Double, dy: Double) -> PointerDelta? {
        guard dx.isFinite, dy.isFinite else { return nil }
        let clampedX = clamp(dx, min: -maxPointerDelta, max: maxPointerDelta)
        let clampedY = clamp(dy, min: -maxPointerDelta, max: maxPointerDelta)
        guard abs(clampedX) >= minEffectivePointerDelta
            || abs(clampedY) >= minEffectivePointerDelta else {
            return nil
        }
        return PointerDelta(dx: clampedX, dy: clampedY)
    }

    /// Clamps an absolute cursor location to the active screen bounds.
    static func clampedPointer(_ point: RemotePointerPoint, to bounds: RemotePointerBounds) -> RemotePointerPoint {
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width >= 0, bounds.height >= 0 else {
            return point
        }
        let minX = bounds.x
        let maxX = bounds.x + bounds.width
        let minY = bounds.y
        let maxY = bounds.y + bounds.height
        guard maxX >= minX, maxY >= minY else { return point }
        return RemotePointerPoint(
            x: clamp(point.x, min: minX, max: maxX),
            y: clamp(point.y, min: minY, max: maxY)
        )
    }

    /// Moves the pointer by a normalized delta and clamps the result to the
    /// active screen so remote input can never move the cursor off-screen.
    static func movedPointer(
        from current: RemotePointerPoint,
        by delta: PointerDelta,
        in bounds: RemotePointerBounds
    ) -> RemotePointerPoint {
        let target = RemotePointerPoint(x: current.x + delta.dx, y: current.y + delta.dy)
        return clampedPointer(target, to: bounds)
    }

    static func integerWheelDelta(_ raw: Double) -> Int32 {
        guard raw.isFinite else { return 0 }
        let clamped = clamp(raw, min: -maxScrollDelta, max: maxScrollDelta)
        let rounded = clamped.rounded()
        if rounded == 0 && abs(clamped) > 0.0001 {
            return clamped > 0 ? 1 : -1
        }
        return Int32(rounded)
    }

    static func scrollDelta(horizontal: Double, vertical: Double) -> RemoteScrollDelta? {
        guard horizontal.isFinite, vertical.isFinite else { return nil }
        let delta = RemoteScrollDelta(
            horizontal: integerWheelDelta(horizontal),
            vertical: integerWheelDelta(vertical)
        )
        return delta.isZero ? nil : delta
    }

    static func parseNumber(_ value: Any?) -> Double? {
        guard let value, !(value is NSNull), !(value is Bool) else { return nil }
        if let number = value as? NSNumber {
            let objCType = String(cString: number.objCType)
            if objCType == "c" || objCType == "B" { return nil }
            let doubleValue = number.doubleValue
            return doubleValue.isFinite ? doubleValue : nil
        }
        if let doubleValue = value as? Double {
            return doubleValue.isFinite ? doubleValue : nil
        }
        if let intValue = value as? Int {
            return Double(intValue)
        }
        if let intValue = value as? Int64 {
            return Double(intValue)
        }
        if let floatValue = value as? Float {
            return floatValue.isFinite ? Double(floatValue) : nil
        }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let parsed = Double(trimmed), parsed.isFinite else { return nil }
            return parsed
        }
        return nil
    }

    static func parseBool(_ value: Any?) -> Bool? {
        guard let value, !(value is NSNull) else { return nil }
        if let boolValue = value as? Bool { return boolValue }
        if let number = value as? NSNumber {
            let objCType = String(cString: number.objCType)
            if objCType == "c" || objCType == "B" {
                return number.boolValue
            }
            if ["i", "q", "l", "I", "Q", "s", "S"].contains(objCType) {
                let integer = number.int64Value
                if integer == 0 { return false }
                if integer == 1 { return true }
                return nil
            }
            if objCType == "d" || objCType == "f" {
                let doubleValue = number.doubleValue
                if doubleValue == 0 { return false }
                if doubleValue == 1 { return true }
                return nil
            }
            return nil
        }
        if let string = value as? String {
            switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        return nil
    }
}

enum RemoteSpecialKeyCodec {
    static let maxKDEKeyCode = 32

    /// KDE Connect `specialKey` map (mousepad / remotekeyboard plugins).
    static func specialKey(forKDEKeyCode code: Int) -> RemoteSpecialKey? {
        switch code {
        case 1: return .backspace
        case 2: return .tab
        case 4: return .left
        case 5: return .up
        case 6: return .right
        case 7: return .down
        case 8: return .pageUp
        case 9: return .pageDown
        case 10: return .home
        case 11: return .end
        case 12: return .returnKey
        case 13: return .deleteForward
        case 14: return .escape
        case 21...32: return functionKey(for: code - 20)
        default: return nil
        }
    }

    /// Android `KeyEvent.KEYCODE_*` values for common remote keyboard keys.
    static func specialKey(forAndroidKeyCode code: Int) -> RemoteSpecialKey? {
        switch code {
        case 19: return .up
        case 20: return .down
        case 21: return .left
        case 22: return .right
        case 61: return .tab
        case 62: return .space
        case 66: return .returnKey
        case 67: return .backspace
        case 92: return .pageUp
        case 93: return .pageDown
        case 111: return .escape
        case 112: return .deleteForward
        case 122: return .home
        case 123: return .end
        case 131...142: return functionKey(for: code - 130)
        default: return nil
        }
    }

    static func specialKey(forName raw: String) -> RemoteSpecialKey? {
        let normalized = normalizedName(raw)
        switch normalized {
        case "backspace", "back", "deletebackward": return .backspace
        case "delete", "del", "forwarddelete", "deleteforward": return .deleteForward
        case "tab": return .tab
        case "escape", "esc": return .escape
        case "left", "arrowleft", "leftarrow", "cursorleft": return .left
        case "right", "arrowright", "rightarrow", "cursorright": return .right
        case "up", "arrowup", "uparrow", "cursorup": return .up
        case "down", "arrowdown", "downarrow", "cursordown": return .down
        case "pageup", "prior": return .pageUp
        case "pagedown", "next": return .pageDown
        case "home": return .home
        case "end": return .end
        case "enter", "return", "returnkey", "numpadenter": return .returnKey
        case "space", "spacebar": return .space
        case "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12":
            guard let index = Int(normalized.dropFirst()) else { return nil }
            return functionKey(for: index)
        default:
            return nil
        }
    }

    static func functionKey(for index: Int) -> RemoteSpecialKey? {
        switch index {
        case 1: return .f1
        case 2: return .f2
        case 3: return .f3
        case 4: return .f4
        case 5: return .f5
        case 6: return .f6
        case 7: return .f7
        case 8: return .f8
        case 9: return .f9
        case 10: return .f10
        case 11: return .f11
        case 12: return .f12
        default: return nil
        }
    }

    static func isModifierName(_ raw: String) -> Bool {
        let normalized = normalizedName(raw)
        return [
            "shift", "ctrl", "control", "alt", "option", "super", "meta",
            "command", "cmd", "cmdorctrl", "win", "windows", "fn"
        ].contains(normalized)
    }

    static func normalizedName(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("keycode_") {
            value.removeFirst("keycode_".count)
        } else if value.hasPrefix("keycode") {
            value.removeFirst("keycode".count)
        }
        if value.hasPrefix("key_") {
            value.removeFirst("key_".count)
        }
        value = value
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        return value
    }
}

/// Tracks remote-input activity per source/device for the screensaver inhibit
/// assertion. Activity stays active until the inactivity timeout expires or the
/// source stops/disconnects.
struct RemoteInputActivityState: Equatable {
    static let defaultInactivityTimeout: TimeInterval = 5.0

    let inactivityTimeout: TimeInterval
    private(set) var isActive = false
    private(set) var lastActivityAt: Date?
    private(set) var expiresAt: Date?

    init(inactivityTimeout: TimeInterval = RemoteInputActivityState.defaultInactivityTimeout) {
        if inactivityTimeout.isFinite && inactivityTimeout > 0 {
            self.inactivityTimeout = inactivityTimeout
        } else {
            self.inactivityTimeout = RemoteInputActivityState.defaultInactivityTimeout
        }
    }

    /// Records activity and extends the inactivity deadline. Returns true when
    /// transitioning from inactive to active.
    @discardableResult
    mutating func recordActivity(at now: Date) -> Bool {
        let wasActive = isActive
        isActive = true
        lastActivityAt = now
        expiresAt = now.addingTimeInterval(inactivityTimeout)
        return !wasActive
    }

    /// Expires activity once the inactivity timeout has elapsed. Returns true
    /// when transitioning from active to inactive.
    @discardableResult
    mutating func expireIfNeeded(at now: Date) -> Bool {
        guard isActive, let expiresAt, now >= expiresAt else { return false }
        isActive = false
        self.expiresAt = nil
        return true
    }

    /// Stops activity immediately. Returns true if it was active.
    @discardableResult
    mutating func stop() -> Bool {
        let wasActive = isActive
        isActive = false
        expiresAt = nil
        return wasActive
    }

    func remainingTime(at now: Date) -> TimeInterval {
        guard isActive, let expiresAt else { return 0 }
        return max(0, expiresAt.timeIntervalSince(now))
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import CoreGraphics
import AppKit
import Combine

/// Central CGEvent emitter for remote mouse, scroll and keyboard input.
/// Every posting path checks Accessibility permission first and returns false
/// with an actionable error instead of silently dropping events.
@MainActor
final class InputEventController: ObservableObject {
    static let shared = InputEventController()

    @Published private(set) var lastError: String?
    @Published private(set) var requiresAccessibilityPermission = false
    @Published private(set) var lastActivityAt: Date?

    private let permission: AccessibilityPermission
    private var heldButtons: Set<RemoteMouseButton> = []
    private let eventSource: CGEventSource?

    private struct ActivityEntry {
        var state: RemoteInputActivityState
        var device: Device
        let source: String
        var timer: Timer?
    }

    private var activityEntries: [String: ActivityEntry] = [:]
    private var activeSourcesByDevice: [String: Set<String>] = [:]

    init(permission: AccessibilityPermission? = nil) {
        self.permission = permission ?? AccessibilityPermission.shared
        self.eventSource = CGEventSource(stateID: .hidSystemState)
    }

    // MARK: - Permission state

    var permissionStatus: AccessibilityPermissionStatus {
        refreshPermissionStatus()
    }

    @discardableResult
    func refreshPermissionStatus() -> AccessibilityPermissionStatus {
        permission.refresh()
        return permission.status
    }

    private func ensurePermission() -> Bool {
        let status = refreshPermissionStatus()
        if status.canPostEvents {
            if requiresAccessibilityPermission {
                requiresAccessibilityPermission = false
                lastError = nil
            }
            return true
        }
        requiresAccessibilityPermission = true
        lastError = status.actionMessage
        return false
    }

    private func fail(_ message: String) -> Bool {
        lastError = message
        KLog.log("[Input] \(message)", level: .warn)
        return false
    }

    private func noteSuccess() {
        lastActivityAt = Date()
        lastError = nil
    }

    // MARK: - Pointer

    private func currentPointerLocationCG() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    func currentPointerLocation() -> RemotePointerPoint {
        let location = currentPointerLocationCG()
        return RemotePointerPoint(x: Double(location.x), y: Double(location.y))
    }

    private func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    /// Active screen bounds converted from AppKit's bottom-left coordinates to
    /// CoreGraphics global display coordinates (top-left origin).
    func activeScreenBounds() -> RemotePointerBounds {
        if let screen = activeScreen() {
            let frame = screen.frame
            let primaryHeight = NSScreen.screens.first?.frame.height ?? frame.height
            return RemotePointerBounds(
                x: Double(frame.origin.x),
                y: Double(primaryHeight - frame.origin.y - frame.height),
                width: Double(frame.width),
                height: Double(frame.height)
            )
        }
        let bounds = CGDisplayBounds(CGMainDisplayID())
        return RemotePointerBounds(
            x: Double(bounds.origin.x),
            y: Double(bounds.origin.y),
            width: Double(bounds.width),
            height: Double(bounds.height)
        )
    }

    @discardableResult
    func moveMouse(dx: Double, dy: Double) -> Bool {
        guard let delta = RemoteInputMath.normalizePointerDelta(dx: dx, dy: dy) else {
            return false
        }
        guard ensurePermission() else { return false }
        let bounds = activeScreenBounds()
        let target = RemoteInputMath.movedPointer(
            from: currentPointerLocation(),
            by: delta,
            in: bounds
        )
        let point = CGPoint(x: target.x, y: target.y)
        guard let event = CGEvent(
            mouseEventSource: eventSource,
            mouseType: .mouseMoved,
            mouseCursorPosition: point,
            mouseButton: .left
        ) else {
            return fail(String(localized: "Could not create mouse movement event"))
        }
        event.post(tap: .cghidEventTap)
        noteSuccess()
        return true
    }

    @discardableResult
    func scroll(horizontal: Int32, vertical: Int32) -> Bool {
        guard horizontal != 0 || vertical != 0 else { return false }
        guard ensurePermission() else { return false }
        guard let event = CGEvent(
            scrollWheelEvent2Source: eventSource,
            units: .line,
            wheelCount: 2,
            wheel1: vertical,
            wheel2: horizontal,
            wheel3: 0
        ) else {
            return fail(String(localized: "Could not create scroll event"))
        }
        event.post(tap: .cghidEventTap)
        noteSuccess()
        return true
    }

    private func mouseEventTypes(for button: RemoteMouseButton) -> (down: CGEventType, up: CGEventType, cgButton: CGMouseButton) {
        switch button {
        case .left:
            return (.leftMouseDown, .leftMouseUp, .left)
        case .right:
            return (.rightMouseDown, .rightMouseUp, .right)
        case .middle:
            return (.otherMouseDown, .otherMouseUp, .center)
        }
    }

    @discardableResult
    func click(_ button: RemoteMouseButton, count: Int = 1) -> Bool {
        guard ensurePermission() else { return false }
        let clickCount = max(1, min(count, 3))
        let types = mouseEventTypes(for: button)
        let location = currentPointerLocationCG()
        for index in 1...clickCount {
            guard let down = CGEvent(
                mouseEventSource: eventSource,
                mouseType: types.down,
                mouseCursorPosition: location,
                mouseButton: types.cgButton
            ), let up = CGEvent(
                mouseEventSource: eventSource,
                mouseType: types.up,
                mouseCursorPosition: location,
                mouseButton: types.cgButton
            ) else {
                return fail(String(localized: "Could not create mouse click event"))
            }
            down.setIntegerValueField(.mouseEventClickState, value: Int64(index))
            up.setIntegerValueField(.mouseEventClickState, value: Int64(index))
            if button == .middle {
                down.setIntegerValueField(.mouseEventButtonNumber, value: 2)
                up.setIntegerValueField(.mouseEventButtonNumber, value: 2)
            }
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
        noteSuccess()
        return true
    }

    @discardableResult
    func hold(_ button: RemoteMouseButton) -> Bool {
        if heldButtons.contains(button) {
            noteSuccess()
            return true
        }
        guard ensurePermission() else { return false }
        let types = mouseEventTypes(for: button)
        let location = currentPointerLocationCG()
        guard let down = CGEvent(
            mouseEventSource: eventSource,
            mouseType: types.down,
            mouseCursorPosition: location,
            mouseButton: types.cgButton
        ) else {
            return fail(String(localized: "Could not create mouse hold event"))
        }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        if button == .middle {
            down.setIntegerValueField(.mouseEventButtonNumber, value: 2)
        }
        down.post(tap: .cghidEventTap)
        heldButtons.insert(button)
        noteSuccess()
        return true
    }

    @discardableResult
    func release(_ button: RemoteMouseButton) -> Bool {
        guard ensurePermission() else { return false }
        let types = mouseEventTypes(for: button)
        let location = currentPointerLocationCG()
        guard let up = CGEvent(
            mouseEventSource: eventSource,
            mouseType: types.up,
            mouseCursorPosition: location,
            mouseButton: types.cgButton
        ) else {
            return fail(String(localized: "Could not create mouse release event"))
        }
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        if button == .middle {
            up.setIntegerValueField(.mouseEventButtonNumber, value: 2)
        }
        up.post(tap: .cghidEventTap)
        heldButtons.remove(button)
        noteSuccess()
        return true
    }

    /// Releases any mouse button still held by remote input so stopping or
    /// disconnecting never leaves an orphaned button-down state.
    func releaseAllHeldButtons() {
        let buttons = heldButtons
        for button in buttons where heldButtons.contains(button) {
            _ = release(button)
        }
        heldButtons.removeAll()
    }

    // MARK: - Keyboard

    private func cgFlags(for modifiers: RemoteKeyModifiers) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        return flags
    }

    @discardableResult
    func typeText(_ text: String, modifiers: RemoteKeyModifiers = []) -> Bool {
        let utf16 = Array(text.utf16)
        guard !utf16.isEmpty else { return false }
        guard ensurePermission() else { return false }
        guard let down = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: false) else {
            return fail(String(localized: "Could not create keyboard text event"))
        }
        let flags = cgFlags(for: modifiers)
        down.flags = flags
        up.flags = flags
        utf16.withUnsafeBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            down.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: baseAddress)
            up.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: baseAddress)
        }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        noteSuccess()
        return true
    }

    @discardableResult
    func pressSpecialKey(_ key: RemoteSpecialKey, modifiers: RemoteKeyModifiers = []) -> Bool {
        guard ensurePermission() else { return false }
        guard let down = CGEvent(
            keyboardEventSource: eventSource,
            virtualKey: CGKeyCode(key.virtualKeyCode),
            keyDown: true
        ), let up = CGEvent(
            keyboardEventSource: eventSource,
            virtualKey: CGKeyCode(key.virtualKeyCode),
            keyDown: false
        ) else {
            return fail(String(localized: "Could not create keyboard key event"))
        }
        let flags = cgFlags(for: modifiers)
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        noteSuccess()
        return true
    }

    // MARK: - Remote input activity / screensaver inhibit

    private func activityKey(deviceId: String, source: String) -> String {
        "\(deviceId)|\(source)"
    }

    private func scheduleActivityTimer(key: String, deviceId: String, source: String, interval: TimeInterval) {
        guard interval.isFinite, interval > 0 else { return }
        guard var entry = activityEntries[key] else { return }
        entry.timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.expireActivity(key: key, deviceId: deviceId, source: source, now: Date())
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        entry.timer = timer
        activityEntries[key] = entry
    }

    /// Records remote-input activity for a device/source and extends the
    /// inactivity deadline. The screensaver inhibit plugin is activated for the
    /// device when its first source becomes active.
    func recordActivity(for device: Device, source: String, at now: Date = Date()) {
        let key = activityKey(deviceId: device.id, source: source)
        var entry = activityEntries[key] ?? ActivityEntry(
            state: RemoteInputActivityState(),
            device: device,
            source: source,
            timer: nil
        )
        entry.device = device
        let becameActive = entry.state.recordActivity(at: now)
        entry.timer?.invalidate()
        entry.timer = nil
        activityEntries[key] = entry
        scheduleActivityTimer(
            key: key,
            deviceId: device.id,
            source: source,
            interval: entry.state.inactivityTimeout
        )
        lastActivityAt = now

        if becameActive {
            let wasDeviceActive = !(activeSourcesByDevice[device.id]?.isEmpty ?? true)
            activeSourcesByDevice[device.id, default: []].insert(source)
            if !wasDeviceActive {
                updateScreensaverInhibit(active: true, for: device)
            }
        }
    }

    private func expireActivity(key: String, deviceId: String, source: String, now: Date) {
        guard var entry = activityEntries[key] else { return }
        if entry.state.expireIfNeeded(at: now) {
            entry.timer?.invalidate()
            entry.timer = nil
            let device = entry.device
            activityEntries.removeValue(forKey: key)
            activeSourcesByDevice[deviceId]?.remove(source)
            if activeSourcesByDevice[deviceId]?.isEmpty ?? true {
                activeSourcesByDevice.removeValue(forKey: deviceId)
                updateScreensaverInhibit(active: false, for: device)
            }
            KLog.log("[Input] Remote input inactivity timeout")
        } else if let deadline = entry.state.expiresAt {
            let interval = max(0.05, deadline.timeIntervalSince(now))
            activityEntries[key] = entry
            scheduleActivityTimer(key: key, deviceId: deviceId, source: source, interval: interval)
        }
    }

    /// Stops activity for one source immediately (plugin stop, disconnect, or
    /// end session). Releases the screensaver inhibit only when no source
    /// remains active for this device.
    func stopRemoteInput(for device: Device, source: String, now: Date = Date()) {
        let key = activityKey(deviceId: device.id, source: source)
        guard var entry = activityEntries[key] else {
            activeSourcesByDevice[device.id]?.remove(source)
            if activeSourcesByDevice[device.id]?.isEmpty ?? false {
                activeSourcesByDevice.removeValue(forKey: device.id)
                updateScreensaverInhibit(active: false, for: device)
            }
            return
        }
        entry.timer?.invalidate()
        entry.timer = nil
        _ = entry.state.stop()
        activityEntries.removeValue(forKey: key)
        activeSourcesByDevice[device.id]?.remove(source)
        if activeSourcesByDevice[device.id]?.isEmpty ?? true {
            activeSourcesByDevice.removeValue(forKey: device.id)
            updateScreensaverInhibit(active: false, for: device)
        }
    }

    /// Releases every remote-input activity entry (disconnect-all / quit).
    func stopAllRemoteInput() {
        let devicesById = Dictionary(
            activityEntries.values.map { ($0.device.id, $0.device) },
            uniquingKeysWith: { first, _ in first }
        )
        for (_, entry) in activityEntries {
            entry.timer?.invalidate()
        }
        activityEntries.removeAll()
        activeSourcesByDevice.removeAll()
        for device in devicesById.values {
            updateScreensaverInhibit(active: false, for: device)
        }
    }

    private func updateScreensaverInhibit(active: Bool, for device: Device) {
        (device.plugins["screensaver-inhibit"] as? ScreensaverInhibitPlugin)?
            .setRemoteInputActive(active)
    }

    /// Safety net on quit: releases held mouse buttons and all remote-input
    /// activity/inhibit state so no orphan state survives termination.
    func shutdown() {
        releaseAllHeldButtons()
        stopAllRemoteInput()
        lastError = nil
        requiresAccessibilityPermission = false
    }
}

#endif
