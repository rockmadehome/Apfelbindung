import Foundation

// MARK: - Pure phone media remote state and request codec (shared with Tools/LogicTests)

enum RemoteMediaAvailability: Equatable {
    case unknown
    case available
    case unavailable(String)

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    var errorDescription: String? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }
}

/// Per-device state for the phone's media player as reported through
/// `kdeconnect.mpris`. Empty means "no player/unsupported"; unavailable carries
/// a clear error for failed local requests.
struct MPRISRemoteState: Equatable {
    private(set) var players: [String] = []
    private(set) var nowPlaying: MPRISPlayerState?
    private(set) var availability: RemoteMediaAvailability = .unknown
    private(set) var lastUpdated: Date?

    var isEmpty: Bool {
        players.isEmpty && nowPlaying == nil
    }

    var isUnavailable: Bool {
        if case .unavailable = availability { return true }
        return false
    }

    var errorDescription: String? {
        availability.errorDescription
    }

    @discardableResult
    mutating func applyPlayerList(_ players: [String], at date: Date) -> Bool {
        var sanitized: [String] = []
        var seen = Set<String>()
        for name in players {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.utf8.count <= MPRISProtocol.maxPlayerNameLength else {
                continue
            }
            guard seen.insert(trimmed).inserted else { continue }
            sanitized.append(trimmed)
            if sanitized.count >= MPRISProtocol.maxPlayers { break }
        }

        self.players = sanitized
        availability = .available
        lastUpdated = date
        if sanitized.isEmpty {
            nowPlaying = nil
        } else if let active = nowPlaying?.player,
                  !active.isEmpty,
                  !sanitized.contains(active) {
            nowPlaying = nil
        }
        return true
    }

    @discardableResult
    mutating func applyNowPlaying(_ state: MPRISPlayerState, at date: Date) -> Bool {
        nowPlaying = state
        if let player = state.player, !player.isEmpty, !players.contains(player) {
            if players.count >= MPRISProtocol.maxPlayers {
                players.removeFirst()
            }
            players.append(player)
        }
        availability = .available
        lastUpdated = date
        return true
    }

    mutating func markRequested(at date: Date) {
        if case .unavailable = availability {
            availability = .unknown
        }
        lastUpdated = date
    }

    /// Clears stale player state and exposes an explicit error for a failed
    /// local request (for example while disconnected).
    mutating func markUnavailable(_ reason: String, at date: Date) {
        players = []
        nowPlaying = nil
        availability = .unavailable(reason)
        lastUpdated = date
    }

    mutating func clear() {
        players = []
        nowPlaying = nil
        availability = .unknown
        lastUpdated = nil
    }
}

enum MPRISRequestCodec {
    static func encodeStateRequestBody(player: String? = nil) -> [String: Any] {
        var body: [String: Any] = [
            "requestNowPlaying": true,
            "requestPlayerList": true
        ]
        if let player, !player.isEmpty {
            body["player"] = player
        }
        return body
    }

    static func encodeActionBody(
        action: MediaRemoteCommand,
        player: String? = nil,
        requestState: Bool = true
    ) -> [String: Any] {
        var body: [String: Any] = ["action": action.mprisAction]
        if let player, !player.isEmpty {
            body["player"] = player
        }
        if requestState {
            body["requestNowPlaying"] = true
        }
        return body
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import Combine

/// Mac-side remote media plugin (mprisremote). Sends
/// `kdeconnect.mpris.request` to the paired phone and receives
/// `kdeconnect.mpris` state updates. Exposes observable now-playing state and
/// playback controls for the UI (S12). It never handles
/// `kdeconnect.mpris.request`, so it cannot collide with MediaControlPlugin.
@MainActor
final class MediaRemotePlugin: PluginProtocol, ObservableObject {
    let device: Device
    private var isActive = false

    @Published private(set) var state = MPRISRemoteState()

    init(device: Device) {
        self.device = device
    }

    // MARK: - Observable facade for S12

    var players: [String] { state.players }
    var nowPlaying: MPRISPlayerState? { state.nowPlaying }
    var availability: RemoteMediaAvailability { state.availability }
    var lastUpdated: Date? { state.lastUpdated }
    var isEmpty: Bool { state.isEmpty }
    var errorDescription: String? { state.availability.errorDescription }
    var title: String? { state.nowPlaying?.title }
    var artist: String? { state.nowPlaying?.artist }
    var album: String? { state.nowPlaying?.album }
    var isPlaying: Bool { state.nowPlaying?.isPlaying ?? false }

    // MARK: - PluginProtocol

    func canHandle(type: String) -> Bool {
        type == MPRISProtocol.stateType
    }

    func start() {
        isActive = true
    }

    func stop() {
        isActive = false
        clearState()
    }

    func onDeviceReady() {
        isActive = true
        requestState()
    }

    func onDisconnect() {
        isActive = false
        clearState()
    }

    func handle(packet: NetworkPacket) {
        guard packet.type == MPRISProtocol.stateType else { return }
        guard isDevicePaired else {
            KLog.log("[MediaRemote] Ignoring media state from unpaired device")
            return
        }

        let rawBody = packet.body.mapValues { $0.value }
        var updated = state
        var applied = false

        if let players = MPRISStateCodec.parsePlayers(rawBody) {
            updated.applyPlayerList(players, at: Date())
            applied = true
        }
        if let playerState = MPRISStateCodec.parsePlayerState(rawBody) {
            updated.applyNowPlaying(playerState, at: Date())
            applied = true
        }

        guard applied else {
            if !rawBody.isEmpty {
                KLog.log("[MediaRemote] Ignoring malformed media state", level: .warn)
            }
            return
        }
        state = updated
        KLog.log("[MediaRemote] State updated players=\(state.players.count) hasNowPlaying=\(state.nowPlaying != nil)")
    }

    // MARK: - Local controls (S12)

    @discardableResult
    func requestState() -> Bool {
        guard requireConnected() else { return false }
        let body = MPRISRequestCodec.encodeStateRequestBody(player: state.nowPlaying?.player)
        device.send(NetworkPacket(
            type: MPRISProtocol.requestType,
            body: body.mapValues { AnyCodable($0) }
        ))
        var updated = state
        updated.markRequested(at: Date())
        state = updated
        return true
    }

    @discardableResult
    func sendAction(_ action: MediaRemoteCommand) -> Bool {
        guard requireConnected() else { return false }
        let body = MPRISRequestCodec.encodeActionBody(
            action: action,
            player: state.nowPlaying?.player
        )
        device.send(NetworkPacket(
            type: MPRISProtocol.requestType,
            body: body.mapValues { AnyCodable($0) }
        ))
        KLog.log("[MediaRemote] Sent action \(action.mprisAction)")
        return true
    }

    @discardableResult
    func play() -> Bool { sendAction(.play) }

    @discardableResult
    func pause() -> Bool { sendAction(.pause) }

    @discardableResult
    func togglePlayPause() -> Bool { sendAction(.togglePlayPause) }

    @discardableResult
    func next() -> Bool { sendAction(.nextTrack) }

    @discardableResult
    func previous() -> Bool { sendAction(.previousTrack) }

    @discardableResult
    func stopPlayback() -> Bool { sendAction(.stop) }

    // MARK: - Helpers

    private var isDevicePaired: Bool {
        device.connectionState == .paired && Config.shared.isPaired(deviceId: device.id)
    }

    private func requireConnected() -> Bool {
        guard isDevicePaired else {
            markUnavailable(String(localized: "Device is not paired"))
            return false
        }
        guard device.kdeConn?.running == true else {
            markUnavailable(String(localized: "Device is not connected"))
            return false
        }
        return true
    }

    private func markUnavailable(_ reason: String) {
        var updated = state
        updated.markUnavailable(reason, at: Date())
        state = updated
    }

    private func clearState() {
        var updated = state
        updated.clear()
        state = updated
    }
}

#endif
