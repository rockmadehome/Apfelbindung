import CoreFoundation
import Foundation

/// Pure helpers for the protocol-v8 pre-TLS connection packet.
///
/// The packet carries the peer identity it targets and the protocol version the
/// dialing device expects. KDE Connect v8 desktop validates these fields in the
/// pre-TLS identity line; older Android peers may omit them and must still be
/// tolerated by the receiver.
struct ConnectionPacket: Equatable {
    static let supportedProtocolVersion = 8
    static let maxLineBytes = 8192

    let targetDeviceId: String
    let targetProtocolVersion: Int

    init(
        targetDeviceId: String,
        targetProtocolVersion: Int = ConnectionPacket.supportedProtocolVersion
    ) {
        self.targetDeviceId = targetDeviceId
        self.targetProtocolVersion = targetProtocolVersion
    }

    /// Encodes the connection packet as a newline-terminated JSON line:
    /// `{"targetDeviceId":"<peer device id>","targetProtocolVersion":8}\n`
    func encode() -> Data {
        let object: [String: Any] = [
            "targetDeviceId": targetDeviceId,
            "targetProtocolVersion": targetProtocolVersion
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return Data([0x0A])
        }
        return data + Data([0x0A])
    }

    enum ParseResult: Equatable {
        /// A complete connection packet with valid field types.
        case connection(ConnectionPacket)
        /// Valid JSON without target fields (legacy pre-TLS identity packet).
        case omitted
        /// Malformed JSON or invalid field types.
        case malformed
        /// The line exceeds `maxLineBytes`.
        case oversized
    }

    /// Parses a pre-TLS line. Target fields may be at the top level (minimal
    /// connection packet) or inside the `body` object of a full identity packet.
    static func parse(line: Data, maxBytes: Int = maxLineBytes) -> ParseResult {
        guard line.count <= maxBytes else { return .oversized }
        guard !line.isEmpty else { return .malformed }
        guard let object = try? JSONSerialization.jsonObject(with: line, options: []),
              let root = object as? [String: Any] else {
            return .malformed
        }

        let body = root["body"] as? [String: Any]
        let targetIdValue = root["targetDeviceId"] ?? body?["targetDeviceId"]
        let targetVersionValue = root["targetProtocolVersion"] ?? body?["targetProtocolVersion"]

        if targetIdValue == nil && targetVersionValue == nil {
            return .omitted
        }
        guard let targetDeviceId = targetIdValue as? String,
              !targetDeviceId.isEmpty,
              targetDeviceId.utf8.count <= 256,
              let targetProtocolVersion = integerValue(targetVersionValue) else {
            return .malformed
        }
        return .connection(ConnectionPacket(
            targetDeviceId: targetDeviceId,
            targetProtocolVersion: targetProtocolVersion
        ))
    }

    enum ValidationResult: Equatable {
        case valid
        case wrongTarget
        case unsupportedVersion(Int)
    }

    func validate(
        expectedTargetDeviceId: String,
        supportedProtocolVersion: Int = ConnectionPacket.supportedProtocolVersion
    ) -> ValidationResult {
        guard targetDeviceId == expectedTargetDeviceId else { return .wrongTarget }
        guard targetProtocolVersion == supportedProtocolVersion else {
            return .unsupportedVersion(targetProtocolVersion)
        }
        return .valid
    }

    /// Adds `targetDeviceId` and `targetProtocolVersion` to the `body` of an
    /// existing serialized identity packet, producing the v8 pre-TLS line that
    /// KDE Connect desktop expects. Returns `nil` if the input is not an object
    /// with a `body` object or the target is empty.
    static func attaching(
        to identityLine: Data,
        targetDeviceId: String,
        targetProtocolVersion: Int = ConnectionPacket.supportedProtocolVersion
    ) -> Data? {
        guard !targetDeviceId.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: identityLine, options: []),
              let root = object as? [String: Any],
              let body = root["body"] as? [String: Any] else {
            return nil
        }
        var updatedRoot = root
        var updatedBody = body
        updatedBody["targetDeviceId"] = targetDeviceId
        updatedBody["targetProtocolVersion"] = targetProtocolVersion
        updatedRoot["body"] = updatedBody
        guard let data = try? JSONSerialization.data(withJSONObject: updatedRoot, options: [.sortedKeys]) else {
            return nil
        }
        return data + Data([0x0A])
    }

    private static func integerValue(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber else { return nil }
        guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let doubleValue = number.doubleValue
        let intValue = number.intValue
        guard Double(intValue) == doubleValue else { return nil }
        return intValue
    }
}
