import Foundation

// MARK: - Pure state shared with Tools/LogicTests

/// Original output volume/mute values captured before temporarily raising the
/// volume for a find-this-device alert.
struct OutputVolumeSnapshot: Equatable {
    let deviceID: UInt32
    let volume: Float?
    let muted: Bool?
}

enum FindDeviceRingTransition: Equatable {
    case started
    case stopped(restoreVolume: OutputVolumeSnapshot?)
    case unchanged
}

/// Safe ring state for find-this-device. A second request (or an explicit
/// cancel/disconnect) stops the alert and hands back the volume snapshot that
/// must be restored.
struct FindDeviceRingState: Equatable {
    private(set) var isRinging = false
    private(set) var savedVolume: OutputVolumeSnapshot?

    mutating func start(restoreVolume: OutputVolumeSnapshot?) -> Bool {
        guard !isRinging else { return false }
        isRinging = true
        savedVolume = restoreVolume
        return true
    }

    mutating func stop() -> FindDeviceRingTransition {
        guard isRinging else { return .unchanged }
        isRinging = false
        let snapshot = savedVolume
        savedVolume = nil
        return .stopped(restoreVolume: snapshot)
    }

    mutating func toggle(restoreVolume: OutputVolumeSnapshot?) -> FindDeviceRingTransition {
        if isRinging { return stop() }
        _ = start(restoreVolume: restoreVolume)
        return .started
    }
}

enum ScreensaverAssertionChange: Equatable {
    case create
    case release
    case none
}

/// Ref-counted ledger for screensaver/sleep assertions. Assertions are created
/// on the first active token and released when the last token ends.
struct ScreensaverAssertionLedger: Equatable {
    private(set) var activeTokens: [String] = []

    var activeCount: Int { activeTokens.count }
    var isActive: Bool { !activeTokens.isEmpty }

    mutating func begin(token: String) -> ScreensaverAssertionChange {
        guard !token.isEmpty, !activeTokens.contains(token) else { return .none }
        activeTokens.append(token)
        return activeTokens.count == 1 ? .create : .none
    }

    mutating func end(token: String) -> ScreensaverAssertionChange {
        guard let index = activeTokens.firstIndex(of: token) else { return .none }
        activeTokens.remove(at: index)
        return activeTokens.isEmpty ? .release : .none
    }

    mutating func endAll() -> ScreensaverAssertionChange {
        guard !activeTokens.isEmpty else { return .none }
        activeTokens.removeAll()
        return .release
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import CoreAudio
import Combine
import IOKit.pwr_mgt

/// System integration helpers: default output volume control (CoreAudio, no
/// shell) for find-this-device alerts, plus the shared screensaver assertion
/// controller for remote input.
@MainActor
enum SystemState {
    private static let volumeElements: [AudioObjectPropertyElement] = [
        kAudioObjectPropertyElementMain,
        1,
        2
    ]

    static func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    static func hasAudioOutput() -> Bool {
        guard let device = defaultOutputDeviceID() else { return false }
        var isAlive: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &isAlive)
        if status == noErr { return isAlive != 0 }
        return true
    }

    static func captureOutputSnapshot() -> OutputVolumeSnapshot? {
        guard hasAudioOutput(), let device = defaultOutputDeviceID() else { return nil }
        let volume = readVolume(device: device)
        let muted = readMute(device: device)
        guard volume != nil || muted != nil else { return nil }
        return OutputVolumeSnapshot(deviceID: UInt32(device), volume: volume, muted: muted)
    }

    /// Raises the output volume to at least `targetVolume` and unmutes when
    /// needed. Returns the original snapshot only when something changed, so
    /// callers know whether a restore is required.
    @discardableResult
    static func prepareLoudOutput(targetVolume: Float = 0.85) -> OutputVolumeSnapshot? {
        guard let snapshot = captureOutputSnapshot() else { return nil }
        let target = max(0, min(1, targetVolume))
        let device = AudioDeviceID(snapshot.deviceID)
        var changed = false

        if let currentVolume = snapshot.volume, currentVolume < target {
            if writeVolume(device: device, value: target) { changed = true }
        }
        if snapshot.muted == true {
            if writeMute(device: device, muted: false) { changed = true }
        }
        return changed ? snapshot : nil
    }

    static func restoreOutput(_ snapshot: OutputVolumeSnapshot) {
        let device = AudioDeviceID(snapshot.deviceID)
        if let volume = snapshot.volume {
            if !writeVolume(device: device, value: volume) {
                KLog.log("[SystemState] Could not restore output volume", level: .warn)
            }
        }
        if let muted = snapshot.muted {
            if !writeMute(device: device, muted: muted) {
                KLog.log("[SystemState] Could not restore output mute state", level: .warn)
            }
        }
    }

    // MARK: - CoreAudio properties

    private static func outputAddress(
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
    }

    private static func readFloat(
        device: AudioDeviceID,
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement
    ) -> Float? {
        var address = outputAddress(selector: selector, element: element)
        var size = UInt32(MemoryLayout<Float32>.size)
        var value: Float32 = 0
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        guard status == noErr, size == UInt32(MemoryLayout<Float32>.size), value.isFinite else { return nil }
        return value
    }

    private static func writeFloat(
        device: AudioDeviceID,
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement,
        value: Float
    ) -> Bool {
        var address = outputAddress(selector: selector, element: element)
        var scalar = Float32(value)
        let size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectSetPropertyData(device, &address, 0, nil, size, &scalar)
        return status == noErr
    }

    private static func readUInt32(
        device: AudioDeviceID,
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement
    ) -> UInt32? {
        var address = outputAddress(selector: selector, element: element)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var value: UInt32 = 0
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        guard status == noErr, size == UInt32(MemoryLayout<UInt32>.size) else { return nil }
        return value
    }

    private static func writeUInt32(
        device: AudioDeviceID,
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement,
        value: UInt32
    ) -> Bool {
        var address = outputAddress(selector: selector, element: element)
        var raw = value
        let size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectSetPropertyData(device, &address, 0, nil, size, &raw)
        return status == noErr
    }

    private static func readVolume(device: AudioDeviceID) -> Float? {
        for element in volumeElements {
            if let value = readFloat(
                device: device,
                selector: kAudioDevicePropertyVolumeScalar,
                element: element
            ) {
                return max(0, min(1, value))
            }
        }
        return nil
    }

    private static func writeVolume(device: AudioDeviceID, value: Float) -> Bool {
        let clamped = max(0, min(1, value))
        var wrote = false
        for element in volumeElements where readFloat(
            device: device,
            selector: kAudioDevicePropertyVolumeScalar,
            element: element
        ) != nil {
            if writeFloat(
                device: device,
                selector: kAudioDevicePropertyVolumeScalar,
                element: element,
                value: clamped
            ) {
                wrote = true
            }
        }
        return wrote
    }

    private static func readMute(device: AudioDeviceID) -> Bool? {
        for element in volumeElements {
            if let value = readUInt32(
                device: device,
                selector: kAudioDevicePropertyMute,
                element: element
            ) {
                return value != 0
            }
        }
        return nil
    }

    private static func writeMute(device: AudioDeviceID, muted: Bool) -> Bool {
        let raw: UInt32 = muted ? 1 : 0
        var wrote = false
        for element in volumeElements where readUInt32(
            device: device,
            selector: kAudioDevicePropertyMute,
            element: element
        ) != nil {
            if writeUInt32(
                device: device,
                selector: kAudioDevicePropertyMute,
                element: element,
                value: raw
            ) {
                wrote = true
            }
        }
        return wrote
    }
}

/// Shared controller for the screensaver/display-sleep assertion used while
/// remote input is active. The assertion is ref-counted by token; assertion
/// failures are logged without blocking remote input, and `releaseAll()` is
/// called on app termination so no orphan assertion survives quit.
@MainActor
final class ScreensaverInhibitController: ObservableObject {
    static let shared = ScreensaverInhibitController()

    @Published private(set) var isRemoteInputActive = false
    @Published private(set) var isAssertionActive = false
    @Published private(set) var lastAssertionError: String?

    private var ledger = ScreensaverAssertionLedger()
    private var assertionID: IOPMAssertionID = 0

    var activeRemoteInputCount: Int { ledger.activeCount }

    private init() {}

    @discardableResult
    func beginRemoteInput(token: String = "remote-input") -> Bool {
        switch ledger.begin(token: token) {
        case .create:
            createAssertion()
        case .release, .none:
            break
        }
        if isRemoteInputActive != ledger.isActive {
            isRemoteInputActive = ledger.isActive
        }
        return isAssertionActive
    }

    func endRemoteInput(token: String = "remote-input") {
        switch ledger.end(token: token) {
        case .release:
            releaseAssertion()
        case .create, .none:
            break
        }
        if isRemoteInputActive != ledger.isActive {
            isRemoteInputActive = ledger.isActive
        }
    }

    /// Releases every active token/assertion. Used on disconnect/plugin stop
    /// and on app termination.
    func releaseAll() {
        switch ledger.endAll() {
        case .release:
            releaseAssertion()
        case .create, .none:
            break
        }
        if assertionID != 0 {
            releaseAssertion()
        }
        isAssertionActive = false
        isRemoteInputActive = false
    }

    private func createAssertion() {
        guard assertionID == 0 else {
            isAssertionActive = true
            return
        }
        var newID: IOPMAssertionID = 0
        let reason = "Apfelbindung remote input active" as CFString
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypeNoDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &newID
        )
        if result == kIOReturnSuccess {
            assertionID = newID
            isAssertionActive = true
            lastAssertionError = nil
            KLog.log("[Screensaver] Display sleep assertion acquired")
        } else {
            assertionID = 0
            isAssertionActive = false
            let message = String(format: String(localized: "IOPMAssertionCreateWithName failed (%d)"), Int(result))
            lastAssertionError = message
            KLog.log("[Screensaver] \(message) — continuing without assertion", level: .error)
        }
    }

    private func releaseAssertion() {
        let id = assertionID
        assertionID = 0
        isAssertionActive = false
        guard id != 0 else { return }
        let result = IOPMAssertionRelease(id)
        if result != kIOReturnSuccess {
            KLog.log("[Screensaver] IOPMAssertionRelease failed (\(result))", level: .warn)
        } else {
            KLog.log("[Screensaver] Display sleep assertion released")
        }
    }
}

#endif
