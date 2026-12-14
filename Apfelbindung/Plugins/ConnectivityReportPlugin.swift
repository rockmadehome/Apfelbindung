import Foundation

// MARK: - Pure connectivity parsing/state shared with Tools/LogicTests

struct ConnectivityReport: Equatable {
    let networkType: String?
    let signalStrength: Int?

    var isEmpty: Bool {
        networkType == nil && signalStrength == nil
    }
}

/// Per-device connectivity state. Missing or malformed fields are never
/// invented: only valid parsed fields update the stored values, and an empty
/// report leaves everything untouched.
struct ConnectivityDeviceState: Equatable {
    private(set) var networkType: String?
    private(set) var signalStrength: Int?
    private(set) var lastUpdated: Date?

    init(networkType: String? = nil, signalStrength: Int? = nil, lastUpdated: Date? = nil) {
        self.networkType = networkType
        self.signalStrength = signalStrength
        self.lastUpdated = lastUpdated
    }

    @discardableResult
    mutating func apply(_ report: ConnectivityReport, at date: Date) -> Bool {
        guard !report.isEmpty else { return false }
        if let networkType = report.networkType {
            self.networkType = networkType
        }
        if let signalStrength = report.signalStrength {
            self.signalStrength = signalStrength
        }
        lastUpdated = date
        return true
    }
}

enum ConnectivityReportParser {
    static let maxNetworkTypeLength = 64
    static let minSignalStrength = 0
    static let maxSignalStrength = 5

    /// Tolerantly parses `kdeconnect.connectivity_report` bodies in flat form
    /// (`networkType` / `signalStrength` at top level) and nested form
    /// (`signalStrength: { networkType, signalStrength }`). Invalid values are
    /// ignored rather than guessed; callers should ignore reports where
    /// `isEmpty` is true.
    static func parse(_ body: [String: Any]) -> ConnectivityReport {
        let nestedDictionary =
            (body["signalStrength"] as? [String: Any])
            ?? (body["signal_strength"] as? [String: Any])
            ?? (body["connectivity_report"] as? [String: Any])

        let networkType =
            parseNetworkType(body["networkType"])
            ?? parseNetworkType(nestedDictionary?["networkType"])
            ?? parseNetworkType(body["network_type"])
            ?? parseNetworkType(nestedDictionary?["network_type"])

        let rawStrength: Any? =
            nestedDictionary?["signalStrength"]
            ?? nestedDictionary?["strength"]
            ?? body["signalStrength"]
            ?? body["signal_strength"]
            ?? body["strength"]
        let signalStrength = parseSignalStrength(rawStrength)

        return ConnectivityReport(networkType: networkType, signalStrength: signalStrength)
    }

    private static func parseNetworkType(_ value: Any?) -> String? {
        guard let value, !(value is NSNull), !(value is Bool) else { return nil }
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxNetworkTypeLength else { return nil }
        return trimmed
    }

    private static func parseSignalStrength(_ value: Any?) -> Int? {
        guard let value, !(value is NSNull), !(value is Bool) else { return nil }

        if let number = value as? NSNumber {
            let objCType = String(cString: number.objCType)
            if objCType == "c" || objCType == "B" { return nil }
            let doubleValue = number.doubleValue
            guard doubleValue.isFinite, doubleValue == doubleValue.rounded() else { return nil }
            return validStrength(Int64(doubleValue))
        }
        if let number = value as? Int64 {
            return validStrength(number)
        }
        if let number = value as? Int {
            return validStrength(Int64(number))
        }
        if let number = value as? Int32 {
            return validStrength(Int64(number))
        }
        if let number = value as? Double {
            guard number.isFinite, number == number.rounded() else { return nil }
            return validStrength(Int64(number))
        }
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let parsed = Int64(trimmed) else { return nil }
            return validStrength(parsed)
        }
        return nil
    }

    private static func validStrength(_ value: Int64) -> Int? {
        guard value >= Int64(minSignalStrength), value <= Int64(maxSignalStrength) else { return nil }
        return Int(value)
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import Combine

@MainActor
final class ConnectivityReportPlugin: PluginProtocol, ObservableObject {
    let device: Device

    @Published private(set) var state = ConnectivityDeviceState()

    init(device: Device) {
        self.device = device
    }

    var networkType: String? { state.networkType }
    var signalStrength: Int? { state.signalStrength }
    var lastUpdated: Date? { state.lastUpdated }

    func canHandle(type: String) -> Bool {
        type == "kdeconnect.connectivity_report"
    }

    func handle(packet: NetworkPacket) {
        guard packet.type == "kdeconnect.connectivity_report" else { return }
        guard device.connectionState == .paired, Config.shared.isPaired(deviceId: device.id) else {
            KLog.log("[Connectivity] Ignoring report from unpaired device")
            return
        }
        let rawBody = packet.body.mapValues { $0.value }
        let parsed = ConnectivityReportParser.parse(rawBody)
        guard !parsed.isEmpty else {
            KLog.log("[Connectivity] Ignoring malformed or empty report")
            return
        }
        if state.apply(parsed, at: Date()) {
            state = state
            KLog.log("[Connectivity] Report updated")
        }
    }

    func onDeviceReady() {
        requestConnectivityReport()
    }

    /// Asks the paired phone for its current connectivity report.
    @discardableResult
    func requestConnectivityReport() -> Bool {
        guard device.connectionState == .paired,
              Config.shared.isPaired(deviceId: device.id),
              device.kdeConn?.running == true else { return false }
        device.send(NetworkPacket(type: "kdeconnect.connectivity_report.request"))
        return true
    }
}

#endif
