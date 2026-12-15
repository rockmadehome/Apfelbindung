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
    private(set) var selectedPlayer: String?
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

        let previousNowPlaying = nowPlaying
        self.players = sanitized
        availability = .available
        lastUpdated = date
        if sanitized.isEmpty {
            selectedPlayer = nil
            nowPlaying = nil
            return true
        }
        if let current = selectedPlayer, sanitized.contains(current) {
            // Keep the current selection when it is still advertised.
        } else if let active = previousNowPlaying?.player, sanitized.contains(active) {
            selectedPlayer = active
        } else {
            selectedPlayer = sanitized.first
        }
        if let active = nowPlaying?.player,
           !sanitized.contains(active) || active != selectedPlayer {
            nowPlaying = nil
        }
        return true
    }

    @discardableResult
    mutating func applyNowPlaying(_ state: MPRISPlayerState, at date: Date) -> Bool {
        let previous = nowPlaying
        nowPlaying = state
        if let player = state.player, !player.isEmpty {
            if !players.contains(player) {
                if players.count >= MPRISProtocol.maxPlayers {
                    players.removeFirst()
                }
                players.append(player)
            }
            let selectedIsKnown = selectedPlayer.map { players.contains($0) } ?? false
            if selectedPlayer == nil || !selectedIsKnown {
                selectedPlayer = player
            } else if selectedPlayer != player {
                // Adopt the active metadata when it reports playback starting or
                // there was no current player metadata for the selection.
                if state.isPlaying && !(previous?.isPlaying ?? false) {
                    selectedPlayer = player
                } else if previous == nil || previous?.player == nil {
                    selectedPlayer = player
                }
            }
        }
        availability = .available
        lastUpdated = date
        return true
    }

    /// Selects a player that is present in the latest player list. Selecting a
    /// different player clears stale now-playing metadata until its status is
    /// requested from the phone.
    @discardableResult
    mutating func selectPlayer(_ player: String) -> Bool {
        let trimmed = player.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, players.contains(trimmed) else { return false }
        selectedPlayer = trimmed
        if let active = nowPlaying?.player, active != trimmed {
            nowPlaying = nil
        }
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
        selectedPlayer = nil
        nowPlaying = nil
        availability = .unavailable(reason)
        lastUpdated = date
    }

    mutating func clear() {
        players = []
        selectedPlayer = nil
        nowPlaying = nil
        availability = .unknown
        lastUpdated = nil
    }
}

enum MPRISRequestCodec {
    /// Android's MprisReceiverPlugin returns immediately after handling
    /// `requestPlayerList`, so requests must be separate packets.
    static func encodePlayerListRequestBody() -> [String: Any] {
        ["requestPlayerList": true]
    }

    /// Separate status request for one selected player
    /// (`{"player": ..., "requestNowPlaying": true}`).
    static func encodeNowPlayingRequestBody(player: String) -> [String: Any] {
        [
            "player": player,
            "requestNowPlaying": true
        ]
    }

    /// Android's MprisReceiverPlugin returns early when `requestNowPlaying`
    /// is present, before handling `action`. Actions must therefore be sent as
    /// their own packet containing only `player` and `action`; no
    /// `requestNowPlaying` / `requestPlayerList` is attached.
    static func encodeActionBody(action: MediaRemoteCommand, player: String) -> [String: Any] {
        [
            "player": player,
            "action": action.mprisAction
        ]
    }

    /// Refresh sends the player-list request first and, when a player is
    /// already selected, a second separate status request for that player.
    static func encodeRefreshBodies(player: String? = nil) -> [[String: Any]] {
        var bodies = [encodePlayerListRequestBody()]
        if let player, !player.isEmpty {
            bodies.append(encodeNowPlayingRequestBody(player: player))
        }
        return bodies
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
    var selectedPlayer: String? { state.selectedPlayer }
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
        requestPlayerList()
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
        let now = Date()
        var updated = state
        var applied = false
        var listApplied = false
        var parsedPlayerState: MPRISPlayerState?

        if let players = MPRISStateCodec.parsePlayers(rawBody) {
            updated.applyPlayerList(players, at: now)
            applied = true
            listApplied = true
        }
        if let playerState = MPRISStateCodec.parsePlayerState(rawBody) {
            updated.applyNowPlaying(playerState, at: now)
            applied = true
            parsedPlayerState = playerState
        }

        guard applied else {
            if !rawBody.isEmpty {
                KLog.log("[MediaRemote] Ignoring malformed media state", level: .warn)
            }
            return
        }
        state = updated
        if listApplied, parsedPlayerState == nil,
           let selected = updated.selectedPlayer, !selected.isEmpty {
            // Auto-select the first/active player and request its metadata in a
            // separate status packet (Android ignores combined requests).
            sendNowPlayingRequest(player: selected)
        }
        KLog.log("[MediaRemote] State updated players=\(state.players.count) hasNowPlaying=\(state.nowPlaying != nil)")
    }

    // MARK: - Local controls (S12)

    /// Sends only `requestPlayerList`. Used when a device becomes ready; the
    /// player-list response triggers the separate status request for the
    /// auto-selected player.
    @discardableResult
    func requestPlayerList() -> Bool {
        guard requireConnected() else { return false }
        send(MPRISRequestCodec.encodePlayerListRequestBody())
        var updated = state
        updated.markRequested(at: Date())
        state = updated
        return true
    }

    /// Refresh: requests the player list and, when one is already selected,
    /// sends a separate status request for that player.
    @discardableResult
    func requestState() -> Bool {
        guard requireConnected() else { return false }
        let bodies = MPRISRequestCodec.encodeRefreshBodies(player: state.selectedPlayer)
        for body in bodies {
            send(body)
        }
        var updated = state
        updated.markRequested(at: Date())
        state = updated
        return true
    }

    @discardableResult
    private func sendNowPlayingRequest(player: String) -> Bool {
        guard isDevicePaired, device.kdeConn?.running == true, !player.isEmpty else { return false }
        let body = MPRISRequestCodec.encodeNowPlayingRequestBody(player: player)
        send(body)
        return true
    }

    private func send(_ body: [String: Any]) {
        device.send(NetworkPacket(
            type: MPRISProtocol.requestType,
            body: body.mapValues { AnyCodable($0) }
        ))
    }

    @discardableResult
    func sendAction(_ action: MediaRemoteCommand) -> Bool {
        guard requireConnected() else { return false }
        guard let player = state.selectedPlayer ?? state.nowPlaying?.player, !player.isEmpty else {
            KLog.log("[MediaRemote] No selected phone player for action \(action.mprisAction)", level: .warn)
            return false
        }
        let body = MPRISRequestCodec.encodeActionBody(action: action, player: player)
        send(body)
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
