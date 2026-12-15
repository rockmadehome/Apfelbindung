import Foundation

enum ConnectionState {
    case disconnected, discovered, paired
}

@MainActor
class Device: ObservableObject, Identifiable {
    let id: String
    @Published var name: String
    @Published var type: String
    @Published var connectionState: ConnectionState = .disconnected
    @Published var batteryLevel: Int = -1
    @Published var batteryCharging: Bool = false
    @Published var remoteIncomingCapabilities: Set<String> = []
    @Published var remoteOutgoingCapabilities: Set<String> = []
    @Published var capabilitiesKnown: Bool = false
    var tcpPort: UInt16 = 0
    var plugins: [String: any PluginProtocol] = [:]
    var kdeConn: KDEConnection?

    init(id: String, name: String, type: String = "phone") {
        self.id = id
        self.name = name
        self.type = type
        if Config.shared.isPaired(deviceId: id) {
            self.connectionState = .paired
            if let capabilities = Config.shared.remoteCapabilities(for: id) {
                self.remoteIncomingCapabilities = capabilities.incoming
                self.remoteOutgoingCapabilities = capabilities.outgoing
                self.capabilitiesKnown = capabilities.known
            }
        }
    }

    var remoteCapabilities: RemoteCapabilities {
        RemoteCapabilities(
            incoming: remoteIncomingCapabilities,
            outgoing: remoteOutgoingCapabilities,
            known: capabilitiesKnown
        )
    }

    /// Applies capabilities parsed from an identity packet. Unknown/partial
    /// payloads are ignored; persistence is reserved for authenticated paired
    /// identities so UDP discovery cannot poison paired behavior.
    @discardableResult
    func applyRemoteCapabilities(_ capabilities: RemoteCapabilities, persist: Bool = false) -> Bool {
        guard capabilities.known else { return false }
        let changed = remoteIncomingCapabilities != capabilities.incoming
            || remoteOutgoingCapabilities != capabilities.outgoing
            || !capabilitiesKnown
        remoteIncomingCapabilities = capabilities.incoming
        remoteOutgoingCapabilities = capabilities.outgoing
        capabilitiesKnown = capabilities.known
        if persist {
            Config.shared.saveRemoteCapabilities(capabilities, for: id)
        }
        return changed
    }

    func isPluginSupported(_ id: String) -> Bool {
        PluginCompatibility.isSupported(pluginId: id, remote: remoteCapabilities)
    }

    func isPluginSupported(_ manifest: PluginManifest) -> Bool {
        PluginCompatibility.isSupported(manifest: manifest, remote: remoteCapabilities)
    }

    var unsupportedFeatureMessage: String {
        PluginCompatibility.unsupportedMessage
    }

    func send(_ packet: NetworkPacket) {
        guard let conn = kdeConn else {
            KLog.log("[Device] Send failed for \(name): no connection (\(packet.type))")
            return
        }
        conn.send(packet)
    }

    func handlePacket(_ packet: NetworkPacket) {
        // Defense in depth: only an active, paired device with a current,
        // certificate-pinned connection may dispatch packets to plugins.
        guard connectionState == .paired, Config.shared.isPaired(deviceId: id) else { return }
        guard let conn = kdeConn,
              conn.running,
              conn.tlsEstablished,
              conn.peerAuthorizationState.authorizesPairedSession(deviceId: id),
              conn.remoteDeviceId == id else { return }
        for (_, plugin) in plugins {
            if plugin.canHandle(type: packet.type) {
                plugin.handle(packet: packet)
            }
        }
    }
}
