import Foundation

// MARK: - Pure MPRIS protocol codec (shared with Tools/LogicTests)

enum MPRISProtocol {
    static let stateType = "kdeconnect.mpris"
    static let requestType = "kdeconnect.mpris.request"
    static let macPlayerName = "apfelbindung"
    static let maxPlayerNameLength = 128
    static let maxTextLength = 512
    static let maxPlayers = 64
    /// MediaRemote has no per-player volume API; report unity volume (not
    /// muted) in the MPRIS metadata as desktop MPRIS players do.
    static let macVolumePercent = 100
}

enum MPRISActionParseResult: Equatable {
    case none
    case action(MediaRemoteCommand)
    case unknown(String)
    case malformed
}

struct MPRISRequest: Equatable {
    let requestNowPlaying: Bool
    let requestPlayerList: Bool
    let requestVolume: Bool
    let player: String?
    let actionResult: MPRISActionParseResult

    var action: MediaRemoteCommand? {
        if case .action(let command) = actionResult { return command }
        return nil
    }

    var hasActionField: Bool {
        if case .none = actionResult { return false }
        return true
    }
}

enum MPRISRequestParser {
    /// Tolerantly parses `kdeconnect.mpris.request` bodies. Boolean request
    /// flags accept booleans, 0/1 numbers and "true"/"false" strings; malformed
    /// flags are ignored. Unknown or malformed actions never crash and are
    /// reported explicitly through `actionResult`.
    static func parse(_ body: [String: Any]) -> MPRISRequest {
        let requestNowPlaying = boolValue(body["requestNowPlaying"]) ?? false
        let requestPlayerList = boolValue(body["requestPlayerList"]) ?? false
        let requestVolume = boolValue(body["requestVolume"]) ?? false

        var player: String?
        if let rawPlayer = body["player"], !(rawPlayer is NSNull) {
            player = sanitizedPlayer(rawPlayer)
        }

        let actionResult: MPRISActionParseResult
        if let rawAction = body["action"] {
            if rawAction is NSNull {
                actionResult = .none
            } else if let rawString = rawAction as? String {
                let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    actionResult = .none
                } else if let command = MediaRemoteCommand(mprisAction: trimmed) {
                    actionResult = .action(command)
                } else {
                    actionResult = .unknown(String(trimmed.prefix(64)))
                }
            } else {
                actionResult = .malformed
            }
        } else {
            actionResult = .none
        }

        return MPRISRequest(
            requestNowPlaying: requestNowPlaying,
            requestPlayerList: requestPlayerList,
            requestVolume: requestVolume,
            player: player,
            actionResult: actionResult
        )
    }

    private static func sanitizedPlayer(_ value: Any) -> String? {
        guard !(value is Bool), let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= MPRISProtocol.maxPlayerNameLength else {
            return nil
        }
        guard !trimmed.unicodeScalars.contains(where: { $0.value == 0 || $0.value < 0x20 || $0.value == 0x7F }) else {
            return nil
        }
        return trimmed
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        guard let value, !(value is NSNull) else { return nil }
        if let number = value as? NSNumber {
            let objCType = String(cString: number.objCType)
            if objCType == "c" || objCType == "B" {
                return number.boolValue
            }
            if ["i", "q", "l", "I", "Q"].contains(objCType) {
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

/// Player state as observed from a remote peer's `kdeconnect.mpris` packet.
/// Position/length are in milliseconds, matching the KDE Connect protocol.
/// Android's MprisReceiverPlugin sends additionally `nowPlaying`, capability
/// flags, `rate`, `volume` and `albumArtUrl`; desktop MPRIS players send
/// metadata/controls and `pos`. Both shapes are parsed tolerantly.
struct MPRISPlayerState: Equatable {
    let player: String?
    let title: String?
    let artist: String?
    let album: String?
    let isPlaying: Bool
    let positionMilliseconds: Int64?
    let lengthMilliseconds: Int64?
    let nowPlaying: String?
    let canPlay: Bool?
    let canPause: Bool?
    let canGoPrevious: Bool?
    let canGoNext: Bool?
    let canFastForward: Bool?
    let canRewind: Bool?
    let canSeek: Bool?
    let canStop: Bool?
    let rate: Double?
    let volume: Int?
    let albumArtUrl: String?

    init(
        player: String? = nil,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        isPlaying: Bool = false,
        positionMilliseconds: Int64? = nil,
        lengthMilliseconds: Int64? = nil,
        nowPlaying: String? = nil,
        canPlay: Bool? = nil,
        canPause: Bool? = nil,
        canGoPrevious: Bool? = nil,
        canGoNext: Bool? = nil,
        canFastForward: Bool? = nil,
        canRewind: Bool? = nil,
        canSeek: Bool? = nil,
        canStop: Bool? = nil,
        rate: Double? = nil,
        volume: Int? = nil,
        albumArtUrl: String? = nil
    ) {
        self.player = player
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.positionMilliseconds = positionMilliseconds
        self.lengthMilliseconds = lengthMilliseconds
        self.nowPlaying = nowPlaying
        self.canPlay = canPlay
        self.canPause = canPause
        self.canGoPrevious = canGoPrevious
        self.canGoNext = canGoNext
        self.canFastForward = canFastForward
        self.canRewind = canRewind
        self.canSeek = canSeek
        self.canStop = canStop
        self.rate = rate
        self.volume = volume
        self.albumArtUrl = albumArtUrl
    }

    var isEmpty: Bool {
        player == nil && title == nil && artist == nil && album == nil && nowPlaying == nil
            && positionMilliseconds == nil && lengthMilliseconds == nil
            && canPlay == nil && canPause == nil && canGoPrevious == nil && canGoNext == nil
            && canFastForward == nil && canRewind == nil && canSeek == nil && canStop == nil
            && rate == nil && volume == nil && albumArtUrl == nil
    }
}

enum MPRISStateCodec {
    /// Builds a `kdeconnect.mpris` body. `info == nil` produces a controlled
    /// empty now-playing state (empty strings, zeroes, `isPlaying: false`,
    /// capability flags false) instead of omitting required fields.
    static func encodeStateBody(
        info: MediaNowPlayingInfo?,
        players: [String],
        includeNowPlaying: Bool,
        includePlayerList: Bool,
        playerName: String = MPRISProtocol.macPlayerName,
        volume: Int? = nil
    ) -> [String: Any] {
        var body: [String: Any] = [:]
        let activePlayer = info == nil ? "" : playerName
        // Android MprisPlugin reads `playerList`; desktop players and older
        // clients used `players`. Always emit the canonical `playerList`.
        if includePlayerList || includeNowPlaying {
            body["playerList"] = players
        }
        if includeNowPlaying {
            let positionMilliseconds: Int64
            if let positionSeconds = info?.positionSeconds {
                positionMilliseconds = milliseconds(fromSeconds: positionSeconds)
            } else {
                positionMilliseconds = 0
            }
            let lengthMilliseconds: Int64
            if let durationSeconds = info?.durationSeconds {
                lengthMilliseconds = milliseconds(fromSeconds: durationSeconds)
            } else {
                lengthMilliseconds = 0
            }
            body["player"] = activePlayer
            body["title"] = info?.title ?? ""
            body["artist"] = info?.artist ?? ""
            body["album"] = info?.album ?? ""
            body["isPlaying"] = info?.isPlaying ?? false
            // KDE Connect/Android uses `pos` (milliseconds); `position` is a
            // legacy alias accepted only on parse.
            body["pos"] = positionMilliseconds
            body["length"] = lengthMilliseconds
            body["canGoNext"] = info != nil
            body["canGoPrevious"] = info != nil
            body["canPause"] = info != nil
            body["canPlay"] = info != nil
            body["canStop"] = info != nil
            body["canSeek"] = info != nil
            body["canFastForward"] = false
            body["canRewind"] = false
            body["rate"] = 1.0
            let clampedVolume = max(0, min(100, volume ?? MPRISProtocol.macVolumePercent))
            body["volume"] = clampedVolume
        }
        return body
    }

    /// Parses now-playing fields from a `kdeconnect.mpris` body. Returns nil
    /// when no recognized now-playing field is present or the body is empty.
    static func parsePlayerState(_ body: [String: Any]) -> MPRISPlayerState? {
        guard !body.isEmpty else { return nil }
        let player = stringValue(body["player"], maxLength: MPRISProtocol.maxPlayerNameLength, rejectsControls: true)
        let titleValue = stringValue(body["title"], maxLength: MPRISProtocol.maxTextLength, rejectsControls: false)
        let nowPlaying = stringValue(body["nowPlaying"], maxLength: MPRISProtocol.maxTextLength, rejectsControls: false)
        // Android sets `nowPlaying` to the title for older GSConnect clients;
        // use it as a fallback when `title` is absent.
        let title = titleValue ?? nowPlaying
        let artist = stringValue(body["artist"], maxLength: MPRISProtocol.maxTextLength, rejectsControls: false)
        let album = stringValue(body["album"], maxLength: MPRISProtocol.maxTextLength, rejectsControls: false)
        let playingValue = body["isPlaying"]
        let isPlaying = boolValue(playingValue) ?? false
        let position = millisecondValue(body["pos"]) ?? millisecondValue(body["position"])
        let length = millisecondValue(body["length"] ?? body["duration"])
        let canPlay = boolValue(body["canPlay"])
        let canPause = boolValue(body["canPause"])
        let canGoPrevious = boolValue(body["canGoPrevious"])
        let canGoNext = boolValue(body["canGoNext"])
        let canFastForward = boolValue(body["canFastForward"])
        let canRewind = boolValue(body["canRewind"])
        let canSeek = boolValue(body["canSeek"])
        let canStop = boolValue(body["canStop"])
        let rate = rateValue(body["rate"])
        let volume = volumeValue(body["volume"])
        let albumArtUrl = stringValue(
            body["albumArtUrl"],
            maxLength: MPRISProtocol.maxTextLength,
            rejectsControls: false
        )

        let hasField = player != nil || title != nil || nowPlaying != nil || artist != nil || album != nil
            || boolValue(playingValue) != nil || position != nil || length != nil
            || canPlay != nil || canPause != nil || canGoPrevious != nil || canGoNext != nil
            || canFastForward != nil || canRewind != nil || canSeek != nil || canStop != nil
            || rate != nil || volume != nil || albumArtUrl != nil
        guard hasField else { return nil }
        return MPRISPlayerState(
            player: player,
            title: title,
            artist: artist,
            album: album,
            isPlaying: isPlaying,
            positionMilliseconds: position,
            lengthMilliseconds: length,
            nowPlaying: nowPlaying,
            canPlay: canPlay,
            canPause: canPause,
            canGoPrevious: canGoPrevious,
            canGoNext: canGoNext,
            canFastForward: canFastForward,
            canRewind: canRewind,
            canSeek: canSeek,
            canStop: canStop,
            rate: rate,
            volume: volume,
            albumArtUrl: albumArtUrl
        )
    }

    /// Parses a player list (`players` or `playerList`). Returns nil when the
    /// key is missing or not an array; malformed entries are skipped and
    /// duplicates keep their first occurrence.
    static func parsePlayers(_ body: [String: Any]) -> [String]? {
        guard let raw = firstListValue(body) else { return nil }
        guard let array = raw as? [Any] else { return nil }
        var result: [String] = []
        var seen = Set<String>()
        for item in array {
            guard result.count < MPRISProtocol.maxPlayers else { break }
            guard let name = stringValue(
                item,
                maxLength: MPRISProtocol.maxPlayerNameLength,
                rejectsControls: true
            ) else { continue }
            guard seen.insert(name).inserted else { continue }
            result.append(name)
        }
        return result
    }

    private static func firstListValue(_ body: [String: Any]) -> Any? {
        for key in ["playerList", "players"] {
            if let raw = body[key], !(raw is NSNull) { return raw }
        }
        return nil
    }

    private static func rateValue(_ value: Any?) -> Double? {
        guard let number = numberValue(value), number.isFinite, number > 0 else { return nil }
        return number
    }

    private static func volumeValue(_ value: Any?) -> Int? {
        guard let number = numberValue(value), number >= 0 else { return nil }
        return Int(min(100, number.rounded()))
    }

    private static func milliseconds(fromSeconds seconds: TimeInterval) -> Int64 {
        let clamped = max(0, seconds)
        return Int64((clamped * 1000.0).rounded())
    }

    private static func stringValue(
        _ value: Any?,
        maxLength: Int,
        rejectsControls: Bool
    ) -> String? {
        guard let value, !(value is NSNull), !(value is Bool) else { return nil }
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maxLength else { return nil }
        let hasBadScalar = trimmed.unicodeScalars.contains { scalar in
            if scalar.value == 0 { return true }
            if rejectsControls && (scalar.value < 0x20 || scalar.value == 0x7F) { return true }
            return false
        }
        guard !hasBadScalar else { return nil }
        return trimmed
    }

    private static func millisecondValue(_ value: Any?) -> Int64? {
        guard let number = numberValue(value), number >= 0 else { return nil }
        guard number <= Double(Int64.max) else { return nil }
        return Int64(number.rounded())
    }

    private static func numberValue(_ value: Any?) -> Double? {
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
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsed = Double(trimmed), parsed.isFinite else { return nil }
            return parsed
        }
        return nil
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        guard let value, !(value is NSNull) else { return nil }
        if let number = value as? NSNumber {
            let objCType = String(cString: number.objCType)
            if objCType == "c" || objCType == "B" {
                return number.boolValue
            }
            if ["i", "q", "l", "I", "Q"].contains(objCType) {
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

#if !APFELBINDUNG_LOGIC_TESTS

import Combine

/// Mac MPRIS host plugin: the paired phone requests player lists/now-playing
/// info and sends actions. Uses `MediaRemoteController` (private framework
/// isolated with graceful `.unavailable`) and exposes now-playing state for the
/// macOS UI (S12).
@MainActor
final class MediaControlPlugin: PluginProtocol, ObservableObject {
    let device: Device
    private let mediaRemote: MediaRemoteController
    private var isActive = false

    @Published private(set) var nowPlaying: MediaNowPlayingInfo?
    @Published private(set) var players: [String] = []
    @Published private(set) var availability: MediaRemoteAvailability
    @Published private(set) var lastUpdated: Date?

    init(device: Device, mediaRemote: MediaRemoteController? = nil) {
        self.device = device
        let controller = mediaRemote ?? MediaRemoteController.live()
        self.mediaRemote = controller
        self.availability = controller.availability
    }

    // MARK: - PluginProtocol

    func canHandle(type: String) -> Bool {
        type == MPRISProtocol.requestType
    }

    func start() {
        isActive = true
        availability = mediaRemote.availability
        beginPeriodicRefresh()
    }

    func stop() {
        isActive = false
        mediaRemote.stopPeriodicRefresh()
        clearState()
    }

    func onDeviceReady() {
        isActive = true
        availability = mediaRemote.availability
        beginPeriodicRefresh()
        refreshNowPlaying(announceToPhone: false)
    }

    func onDisconnect() {
        isActive = false
        mediaRemote.stopPeriodicRefresh()
        clearState()
    }

    func handle(packet: NetworkPacket) {
        guard packet.type == MPRISProtocol.requestType else { return }
        guard isDevicePaired else {
            KLog.log("[MPRIS] Ignoring request from unpaired device")
            return
        }

        let rawBody = packet.body.mapValues { $0.value }
        let request = MPRISRequestParser.parse(rawBody)

        switch request.actionResult {
        case .unknown:
            KLog.log("[MPRIS] Ignoring unknown action")
        case .malformed:
            KLog.log("[MPRIS] Ignoring malformed action", level: .warn)
        case .none, .action:
            break
        }

        if let action = request.action {
            if mediaRemote.send(action) {
                KLog.log("[MPRIS] Applied action \(action.mprisAction)")
            } else {
                KLog.log("[MPRIS] Action \(action.mprisAction) could not be applied", level: .warn)
            }
        }

        let wantsNowPlaying = request.requestNowPlaying
            || request.requestVolume
            || (request.hasActionField && request.action != nil)
        if wantsNowPlaying {
            let includePlayerList = request.requestPlayerList
            refreshNowPlaying(announceToPhone: false) { [weak self] info in
                self?.sendState(
                    info: info,
                    includeNowPlaying: true,
                    includePlayerList: includePlayerList
                )
            }
        } else if request.requestPlayerList {
            sendState(info: nowPlaying, includeNowPlaying: false, includePlayerList: true)
        }
    }

    // MARK: - Local UI support (S12)

    var title: String? { nowPlaying?.title }
    var artist: String? { nowPlaying?.artist }
    var album: String? { nowPlaying?.album }
    var isPlaying: Bool { nowPlaying?.isPlaying ?? false }
    var isAvailable: Bool { availability.isAvailable }

    // MARK: - Refresh

    private var isDevicePaired: Bool {
        device.connectionState == .paired && Config.shared.isPaired(deviceId: device.id)
    }

    private var isDeviceConnected: Bool {
        device.kdeConn?.running == true
    }

    private func clearState() {
        nowPlaying = nil
        players = []
        lastUpdated = nil
    }

    private func beginPeriodicRefresh() {
        mediaRemote.startPeriodicRefresh(interval: 2.0) { [weak self] info in
            guard let self else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isActive else { return }
                self.applyNowPlaying(info, announceToPhone: true)
            }
        }
    }

    private func refreshNowPlaying(
        announceToPhone: Bool,
        completion: ((MediaNowPlayingInfo?) -> Void)? = nil
    ) {
        guard mediaRemote.availability.isAvailable else {
            applyNowPlaying(nil, announceToPhone: announceToPhone)
            completion?(nil)
            return
        }
        mediaRemote.fetchNowPlaying { [weak self] info in
            DispatchQueue.main.async {
                guard let self else { completion?(info); return }
                guard self.isActive else { completion?(info); return }
                self.applyNowPlaying(info, announceToPhone: announceToPhone)
                completion?(info)
            }
        }
    }

    private func applyNowPlaying(_ info: MediaNowPlayingInfo?, announceToPhone: Bool) {
        let previous = nowPlaying
        nowPlaying = info
        players = info == nil ? [] : [MPRISProtocol.macPlayerName]
        availability = mediaRemote.availability
        lastUpdated = Date()

        if announceToPhone, info != previous, isDevicePaired, isDeviceConnected {
            sendState(info: info, includeNowPlaying: true, includePlayerList: false)
        }
    }

    private func sendState(
        info: MediaNowPlayingInfo?,
        includeNowPlaying: Bool,
        includePlayerList: Bool
    ) {
        guard isActive, isDevicePaired, isDeviceConnected else { return }
        let players = info == nil ? [] : [MPRISProtocol.macPlayerName]
        let body = MPRISStateCodec.encodeStateBody(
            info: info,
            players: players,
            includeNowPlaying: includeNowPlaying,
            includePlayerList: includePlayerList
        )
        device.send(NetworkPacket(
            type: MPRISProtocol.stateType,
            body: body.mapValues { AnyCodable($0) }
        ))
    }
}

#endif
