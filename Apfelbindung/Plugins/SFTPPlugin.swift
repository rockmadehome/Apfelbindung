import Foundation

#if !APFELBINDUNG_LOGIC_TESTS
import Combine

/// Paired-only SFTP integration. The Mac can ask a paired device to start
/// browsing (`kdeconnect.sftp.request`); incoming session details are stored as
/// pending and are mounted only after an explicit local Mount action, using
/// `sshfs` (macFUSE) into a directory confined under
/// Application Support/Apfelbindung/SFTP/<safe-id>.
/// Incoming server requests are surfaced as unsupported because Apfelbindung
/// does not run an SFTP server. Credentials stay in memory only, are redacted
/// from logs/descriptions and are cleared on unmount, disconnect, unpair and stop.
@MainActor
final class SFTPPlugin: PluginProtocol, ObservableObject {
    let device: Device
    private let service: SFTPService

    @Published private(set) var state: SFTPState
    @Published private(set) var lastError: String?
    @Published private(set) var sessionSummary: String?
    @Published private(set) var lastIncomingRequestAt: Date?

    init(device: Device, service: SFTPService? = nil) {
        self.device = device
        let resolved = service ?? SFTPService(deviceId: device.id)
        self.service = resolved
        self.state = resolved.state
        self.lastError = resolved.lastError
        self.sessionSummary = resolved.sessionSummary
        resolved.onStateChange = { [weak self] newState, error, summary in
            guard let self else { return }
            self.state = newState
            self.lastError = error
            self.sessionSummary = summary
        }
    }

    // MARK: - PluginProtocol

    func canHandle(type: String) -> Bool {
        SFTPProtocol.handledTypes.contains(type)
    }

    func start() {
        service.refreshAvailability()
        KLog.log("[SFTP] Plugin started for device")
    }

    func onDeviceReady() {
        service.refreshAvailability()
    }

    func stop() {
        service.unmount()
        KLog.log("[SFTP] Stopped; session cleared for device")
    }

    func onDisconnect() {
        service.unmount()
        KLog.log("[SFTP] Disconnected; session cleared for device")
    }

    func handle(packet: NetworkPacket) {
        guard SFTPProtocol.handledTypes.contains(packet.type) else { return }
        guard isDevicePaired else {
            KLog.log("[SFTP] Ignoring packet from unpaired device")
            return
        }
        guard isPluginEnabled else {
            KLog.log("[SFTP] Ignoring packet: plugin disabled for this device")
            return
        }

        let incoming = SFTPPacketParser.parse(
            type: packet.type,
            body: packet.body.mapValues { $0.value }
        )
        switch SFTPPolicy.incomingDecision(
            for: incoming,
            isPaired: isDevicePaired,
            isPluginEnabled: isPluginEnabled
        ) {
        case .ignoreUnpaired:
            KLog.log("[SFTP] Ignoring packet from unpaired device")
        case .ignoreDisabled:
            KLog.log("[SFTP] Ignoring packet: plugin disabled for this device")
        case .ignoreUnsupportedType:
            break
        case .rejectMalformed(let reason):
            let message = "\(SFTPMessages.invalidSession) (\(reason))"
            service.rejectInvalidSession(reason: message)
            KLog.log("[SFTP] Rejected malformed SFTP packet (\(reason))", level: .warn)
        case .unsupportedServerRequest:
            lastIncomingRequestAt = Date()
            service.reportUnsupportedServerRequest()
            KLog.log("[SFTP] Incoming SFTP server request is unsupported on macOS; nothing sent", level: .warn)
        case .storeSession:
            guard case .session(let info) = incoming else { return }
            lastIncomingRequestAt = Date()
            // Store the validated session only; mounting always requires an explicit
            // local user action (Mount button / mountSession call).
            service.acceptSession(info)
            KLog.log("[SFTP] Stored pending session \(info.redactedSummary); waiting for local mount confirmation")
        }
    }

    // MARK: - Public API for S12

    var sshfsPath: String? { service.sshfsPath }
    var hasSession: Bool { service.hasSession }
    var isMounted: Bool { state.isMounted }

    /// Sends `kdeconnect.sftp.request` to a paired connected device only when
    /// the plugin is enabled and sshfs is available. Unpaired/disabled/missing
    /// sshfs requests send nothing and publish a clear state/error.
    func requestBrowsing() {
        let decision = SFTPPolicy.requestBrowsingDecision(
            isPaired: isDevicePaired,
            isPluginEnabled: isPluginEnabled,
            sshfsPath: service.sshfsPath
        )
        switch decision {
        case .ignoreUnpaired:
            service.reportUnavailable(SFTPMessages.unpaired)
            KLog.log("[SFTP] Browse request ignored: device not paired", level: .warn)
        case .ignoreDisabled:
            service.reportUnavailable(SFTPMessages.disabled)
            KLog.log("[SFTP] Browse request ignored: plugin disabled", level: .warn)
        case .unavailable(let reason):
            service.reportUnavailable(reason)
            KLog.log("[SFTP] Browse request unavailable: sshfs missing", level: .warn)
        case .mount:
            break
        case .sendBrowseRequest:
            let body = SFTPProtocol.browseRequestBody().mapValues { AnyCodable($0) }
            device.send(NetworkPacket(type: SFTPProtocol.requestType, body: body))
            KLog.log("[SFTP] Requested browsing from paired device")
        }
    }

    /// Mounts the last validated session into the confined per-device directory.
    func mountSession() {
        let decision = SFTPPolicy.mountDecision(
            isPaired: isDevicePaired,
            isPluginEnabled: isPluginEnabled,
            sshfsPath: service.sshfsPath,
            hasSession: service.hasSession
        )
        switch decision {
        case .ignoreUnpaired:
            service.reportUnavailable(SFTPMessages.unpaired)
            KLog.log("[SFTP] Mount ignored: device not paired", level: .warn)
        case .ignoreDisabled:
            service.reportUnavailable(SFTPMessages.disabled)
            KLog.log("[SFTP] Mount ignored: plugin disabled", level: .warn)
        case .unavailable(let reason):
            service.reportUnavailable(reason)
            KLog.log("[SFTP] Mount unavailable", level: .warn)
        case .sendBrowseRequest:
            break
        case .mount:
            service.mountSession()
        }
    }

    /// Unmounts the active session, removes credentials from memory and clears
    /// published session state.
    func unmount() {
        service.unmount()
        KLog.log("[SFTP] Unmount requested")
    }

    /// Refreshes sshfs detection and observable state for the UI.
    func refreshState() {
        service.refreshAvailability()
    }

    private var isDevicePaired: Bool {
        device.connectionState == .paired && Config.shared.isPaired(deviceId: device.id)
    }

    private var isPluginEnabled: Bool {
        Config.shared.enabledPlugins(for: device.id).contains("sftp")
    }
}

#endif
