import Foundation

// MARK: - Pure volume math, sink model and systemvolume codec (shared with Tools/LogicTests)

struct SystemVolumeSink: Equatable {
    static let defaultOutputName = "default"

    let name: String
    let description: String?
    let volume: Int
    let muted: Bool
}

/// Maps between KDE Connect's 0...100 volume scale and CoreAudio's 0.0...1.0
/// scalar. Every conversion clamps invalid/out-of-range values.
enum SystemVolumeMath {
    static let minPercent = 0
    static let maxPercent = 100

    static func clampPercent(_ value: Int) -> Int {
        min(max(value, minPercent), maxPercent)
    }

    static func clampedScalar(_ scalar: Float) -> Float {
        guard !scalar.isNaN else { return 0 }
        return min(max(scalar, 0), 1)
    }

    static func scalar(fromPercent percent: Int) -> Float {
        Float(clampPercent(percent)) / 100.0
    }

    static func percent(fromScalar scalar: Float) -> Int {
        Int((clampedScalar(scalar) * 100.0).rounded())
    }
}

enum SystemVolumeProtocol {
    static let stateType = "kdeconnect.systemvolume"
    static let requestType = "kdeconnect.systemvolume.request"
    static let maxSinks = 64
    static let maxNameLength = 256
    static let maxDescriptionLength = 512
}

struct SystemVolumeRequest: Equatable {
    let isRequest: Bool
    let name: String?
    let volume: Int?
    let muted: Bool?

    var hasChanges: Bool {
        volume != nil || muted != nil
    }

    var isEmpty: Bool {
        !isRequest && !hasChanges
    }
}

enum SystemVolumePacketCodec {
    /// Canonical `kdeconnect.systemvolume` body with a `sinkList` array matching
    /// Android's SystemVolumePlugin/Sink and KDE desktop's macOS systemvolume
    /// plugin: every entry includes name, a non-empty description, volume,
    /// muted, maxVolume and enabled. Volumes are clamped to 0...100.
    static func encodeStateBody(_ sinks: [SystemVolumeSink]) -> [String: Any] {
        let entries: [[String: Any]] = sinks.prefix(SystemVolumeProtocol.maxSinks).map { sink in
            let trimmedDescription = sink.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let description = trimmedDescription.isEmpty ? sink.name : trimmedDescription
            return [
                "name": sink.name,
                "description": description,
                "volume": SystemVolumeMath.clampPercent(sink.volume),
                "muted": sink.muted,
                "maxVolume": 100,
                "enabled": true
            ]
        }
        return ["sinkList": entries]
    }

    /// Parses a peer state packet. Accepts canonical `sinkList` plus legacy
    /// desktop `sinks` and Android `streams` aliases. Returns nil when the body
    /// has no usable array at all (malformed); an empty array is a valid "no
    /// sinks" state. Malformed entries are skipped and duplicate names keep the
    /// first entry.
    static func parseSinksBody(_ body: [String: Any]) -> [SystemVolumeSink]? {
        guard let raw = firstSinkListValue(body) else { return nil }
        guard let array = raw as? [Any] else {
            return nil
        }

        var sinks: [SystemVolumeSink] = []
        var seen = Set<String>()
        for item in array {
            guard sinks.count < SystemVolumeProtocol.maxSinks else { break }
            guard let object = item as? [String: Any] else { continue }
            guard let name = parseName(object["name"] ?? object["id"]) else { continue }
            guard let volumeValue = parseNumber(object["volume"]) else { continue }
            guard seen.insert(name).inserted else { continue }
            let volume = SystemVolumeMath.clampPercent(Int(volumeValue.rounded()))
            let muted = parseBool(object["muted"]) ?? false
            let description = parseDescription(
                object["description"] ?? object["title"] ?? object["label"]
            )
            sinks.append(SystemVolumeSink(
                name: name,
                description: description,
                volume: volume,
                muted: muted
            ))
        }
        return sinks
    }

    /// Parses `kdeconnect.systemvolume.request`. Supports canonical
    /// `requestSinks: true` plus the legacy `request: true` alias and
    /// volume/mute changes identified by `name`. Invalid values reject the
    /// request instead of guessing; numeric volumes are clamped to 0...100.
    static func parseRequest(_ body: [String: Any]) -> SystemVolumeRequest? {
        let isRequest = (parseBool(body["requestSinks"]) ?? false)
            || (parseBool(body["request"]) ?? false)

        var name: String?
        if let rawName = body["name"], !(rawName is NSNull) {
            guard let parsed = parseName(rawName) else { return nil }
            name = parsed
        }

        var volume: Int?
        if let rawVolume = body["volume"], !(rawVolume is NSNull) {
            guard let parsed = parseNumber(rawVolume) else { return nil }
            volume = SystemVolumeMath.clampPercent(Int(parsed.rounded()))
        }

        var muted: Bool?
        if let rawMuted = body["muted"], !(rawMuted is NSNull) {
            guard let parsed = parseBool(rawMuted) else { return nil }
            muted = parsed
        }

        let request = SystemVolumeRequest(
            isRequest: isRequest,
            name: name,
            volume: volume,
            muted: muted
        )
        return request.isEmpty ? nil : request
    }

    static func encodeRequestStateBody() -> [String: Any] {
        ["requestSinks": true]
    }

    /// Encodes a request packet to change a phone stream's volume/mute.
    /// Returns nil for an invalid name or when there is nothing to change.
    static func encodeSetBody(
        name: String,
        volume: Int? = nil,
        muted: Bool? = nil
    ) -> [String: Any]? {
        guard volume != nil || muted != nil else { return nil }
        guard let safeName = parseName(name) else { return nil }
        var body: [String: Any] = ["name": safeName]
        if let volume {
            body["volume"] = SystemVolumeMath.clampPercent(volume)
        }
        if let muted {
            body["muted"] = muted
        }
        return body
    }

    private static func firstSinkListValue(_ body: [String: Any]) -> Any? {
        for key in ["sinkList", "sinks", "streams"] {
            if let raw = body[key], !(raw is NSNull) { return raw }
        }
        return nil
    }

    private static func parseName(_ value: Any?) -> String? {
        guard let value, !(value is NSNull), !(value is Bool) else { return nil }
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= SystemVolumeProtocol.maxNameLength else { return nil }
        guard !trimmed.unicodeScalars.contains(where: { $0.value == 0 || $0.value < 0x20 || $0.value == 0x7F }) else {
            return nil
        }
        return trimmed
    }

    private static func parseDescription(_ value: Any?) -> String? {
        guard let value, !(value is NSNull), !(value is Bool) else { return nil }
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= SystemVolumeProtocol.maxDescriptionLength else { return nil }
        guard !trimmed.unicodeScalars.contains(where: { $0.value == 0 }) else { return nil }
        return trimmed
    }

    private static func parseNumber(_ value: Any?) -> Double? {
        guard let value, !(value is NSNull) else { return nil }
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
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsed = Double(trimmed), parsed.isFinite else { return nil }
            return parsed
        }
        return nil
    }

    private static func parseBool(_ value: Any?) -> Bool? {
        guard let value, !(value is NSNull) else { return nil }
        if let number = value as? NSNumber {
            let objCType = String(cString: number.objCType)
            if objCType == "c" || objCType == "B" {
                return number.boolValue
            }
            if objCType == "i" || objCType == "q" || objCType == "l" || objCType == "I" || objCType == "Q" {
                let integer = number.int64Value
                if integer == 0 { return false }
                if integer == 1 { return true }
                return nil
            }
            return nil
        }
        if let boolValue = value as? Bool {
            return boolValue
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

enum CoreAudioAvailability: Equatable {
    case available
    case unavailable(reason: String)

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    var reason: String? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import CoreAudio

enum CoreAudioControllerError: Error, Equatable {
    case noOutputDevice
    case propertyUnavailable(String)
    case writeFailed(String)

    var message: String {
        switch self {
        case .noOutputDevice:
            return String(localized: "No audio output device is available")
        case .propertyUnavailable(let detail):
            return detail
        case .writeFailed(let detail):
            return detail
        }
    }
}

/// Public CoreAudio (`AudioObjectGetPropertyData`/`AudioObjectSetPropertyData`)
/// controller for the default output device's volume and mute state. Never
/// touches private APIs and returns explicit errors when no writable control is
/// available.
@MainActor
final class CoreAudioController {
    static let shared = CoreAudioController()

    private let volumeElements: [AudioObjectPropertyElement] = [
        kAudioObjectPropertyElementMain,
        1,
        2
    ]
    private var defaultOutputDescription: String { String(localized: "Mac Audio Output") }

    init() {}

    func defaultOutputDeviceID() -> AudioDeviceID? {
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

    func currentSink() -> Result<SystemVolumeSink, CoreAudioControllerError> {
        guard let device = defaultOutputDeviceID() else {
            return .failure(.noOutputDevice)
        }
        let volume = readVolume(device: device)
        let muted = readMute(device: device)
        guard volume != nil || muted != nil else {
            return .failure(.propertyUnavailable(String(localized: "Default output has no volume control")))
        }
        let sink = SystemVolumeSink(
            name: SystemVolumeSink.defaultOutputName,
            description: defaultOutputDescription,
            volume: volume.map { SystemVolumeMath.percent(fromScalar: $0) } ?? 0,
            muted: muted ?? false
        )
        return .success(sink)
    }

    @discardableResult
    func setVolume(percent: Int) -> Result<SystemVolumeSink, CoreAudioControllerError> {
        guard let device = defaultOutputDeviceID() else {
            return .failure(.noOutputDevice)
        }
        let scalar = SystemVolumeMath.scalar(fromPercent: percent)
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
                value: scalar
            ) {
                wrote = true
            }
        }
        guard wrote else {
            return .failure(.propertyUnavailable(String(localized: "Volume control is not writable")))
        }
        return currentSink()
    }

    @discardableResult
    func setMuted(_ muted: Bool) -> Result<SystemVolumeSink, CoreAudioControllerError> {
        guard let device = defaultOutputDeviceID() else {
            return .failure(.noOutputDevice)
        }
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
                value: muted ? 1 : 0
            ) {
                wrote = true
            }
        }
        guard wrote else {
            return .failure(.propertyUnavailable(String(localized: "Mute control is not writable")))
        }
        return currentSink()
    }

    // MARK: - CoreAudio properties

    private func outputAddress(
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
    }

    private func readFloat(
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

    private func writeFloat(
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

    private func readUInt32(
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

    private func writeUInt32(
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

    private func readVolume(device: AudioDeviceID) -> Float? {
        for element in volumeElements {
            if let value = readFloat(
                device: device,
                selector: kAudioDevicePropertyVolumeScalar,
                element: element
            ) {
                return SystemVolumeMath.clampedScalar(value)
            }
        }
        return nil
    }

    private func readMute(device: AudioDeviceID) -> Bool? {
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
}

#endif
