import Foundation

// MARK: - Pure MediaRemote command, now-playing model and parser (shared with Tools/LogicTests)

/// MediaRemote command identifiers (`MRMediaRemoteCommand` raw values).
/// KDE Connect MPRIS action names map onto this small, explicit set.
enum MediaRemoteCommand: UInt32, CaseIterable, Equatable {
    case play = 0
    case pause = 1
    case togglePlayPause = 2
    case stop = 3
    case nextTrack = 4
    case previousTrack = 5

    /// Parses a KDE Connect MPRIS action string (canonical names plus common
    /// aliases, case-insensitive). Unknown or malformed values return nil.
    init?(mprisAction raw: String) {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "play":
            self = .play
        case "pause":
            self = .pause
        case "playpause", "toggle", "toggleplaypause", "play/pause":
            self = .togglePlayPause
        case "stop":
            self = .stop
        case "next", "nexttrack", "next_track":
            self = .nextTrack
        case "previous", "prev", "previoustrack", "previous_track":
            self = .previousTrack
        default:
            return nil
        }
    }

    /// Canonical KDE Connect MPRIS action name.
    var mprisAction: String {
        switch self {
        case .play: return "Play"
        case .pause: return "Pause"
        case .togglePlayPause: return "PlayPause"
        case .stop: return "Stop"
        case .nextTrack: return "Next"
        case .previousTrack: return "Previous"
        }
    }
}

/// Explicit availability of the private MediaRemote framework. The controller
/// never calls a missing framework or symbol; it reports this state instead.
enum MediaRemoteAvailability: Equatable {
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

/// Normalized now-playing metadata. Position/duration are kept in seconds
/// (MediaRemote's native unit) and converted to milliseconds by the MPRIS codec.
struct MediaNowPlayingInfo: Equatable {
    let title: String?
    let artist: String?
    let album: String?
    let positionSeconds: TimeInterval?
    let durationSeconds: TimeInterval?
    let isPlaying: Bool

    var hasMetadata: Bool {
        title != nil || artist != nil || album != nil
    }

    var isEmpty: Bool {
        !hasMetadata && positionSeconds == nil && durationSeconds == nil
    }
}

enum MediaRemoteNowPlayingParser {
    static let maxTextLength = 512
    private static let titleKeys = [
        "kMRMediaRemoteNowPlayingInfoTitle", "title", "Title"
    ]
    private static let artistKeys = [
        "kMRMediaRemoteNowPlayingInfoArtist", "artist", "Artist"
    ]
    private static let albumKeys = [
        "kMRMediaRemoteNowPlayingInfoAlbum", "album", "Album"
    ]
    private static let durationKeys = [
        "kMRMediaRemoteNowPlayingInfoDuration", "duration", "length"
    ]
    private static let positionKeys = [
        "kMRMediaRemoteNowPlayingInfoElapsedTime",
        "kMRMediaRemoteNowPlayingInfoPosition",
        "position",
        "elapsedTime"
    ]
    private static let playbackRateKeys = [
        "kMRMediaRemoteNowPlayingInfoPlaybackRate", "playbackRate"
    ]
    private static let isPlayingKeys = [
        "kMRMediaRemoteNowPlayingInfoIsPlaying", "isPlaying", "playing"
    ]

    /// Parses the raw dictionary returned by `MRMediaRemoteGetNowPlayingInfo`.
    /// Empty dictionaries mean "no registered player" and return nil. Unknown
    /// keys and malformed field values are ignored rather than guessed.
    static func parse(_ raw: [String: Any]) -> MediaNowPlayingInfo? {
        guard !raw.isEmpty else { return nil }

        let title = firstString(in: raw, keys: titleKeys)
        let artist = firstString(in: raw, keys: artistKeys)
        let album = firstString(in: raw, keys: albumKeys)
        let duration = firstNonNegativeNumber(in: raw, keys: durationKeys)
        let position = firstNonNegativeNumber(in: raw, keys: positionKeys)
        let isPlaying = parseIsPlaying(raw)

        let hasRecognizedField =
            title != nil || artist != nil || album != nil
            || duration != nil || position != nil
            || firstValue(in: raw, keys: playbackRateKeys) != nil
            || firstValue(in: raw, keys: isPlayingKeys) != nil

        guard hasRecognizedField else { return nil }
        return MediaNowPlayingInfo(
            title: title,
            artist: artist,
            album: album,
            positionSeconds: position,
            durationSeconds: duration,
            isPlaying: isPlaying
        )
    }

    private static func parseIsPlaying(_ raw: [String: Any]) -> Bool {
        if let rate = firstNumber(in: raw, keys: playbackRateKeys) {
            return rate > 0
        }
        if let value = firstValue(in: raw, keys: isPlayingKeys) {
            if let bool = boolValue(value) { return bool }
            if let number = numberValue(value) { return number != 0 }
        }
        return false
    }

    private static func firstValue(in raw: [String: Any], keys: [String]) -> Any? {
        for key in keys {
            if let value = raw[key], !(value is NSNull) { return value }
        }
        return nil
    }

    private static func firstString(in raw: [String: Any], keys: [String]) -> String? {
        for key in keys {
            guard let value = raw[key], !(value is NSNull), !(value is Bool) else { continue }
            guard let string = value as? String else { continue }
            if let sanitized = sanitizedText(string) { return sanitized }
        }
        return nil
    }

    private static func sanitizedText(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maxTextLength else { return nil }
        guard !trimmed.unicodeScalars.contains(where: { $0.value == 0 }) else { return nil }
        return trimmed
    }

    private static func firstNumber(in raw: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            if let number = numberValue(raw[key]) { return number }
        }
        return nil
    }

    private static func firstNonNegativeNumber(in raw: [String: Any], keys: [String]) -> TimeInterval? {
        for key in keys {
            guard let number = numberValue(raw[key]) else { continue }
            if number >= 0 { return number }
        }
        return nil
    }

    private static func numberValue(_ value: Any?) -> Double? {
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

    private static func boolValue(_ value: Any) -> Bool? {
        if let number = value as? NSNumber {
            let objCType = String(cString: number.objCType)
            if objCType == "c" || objCType == "B" {
                return number.boolValue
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

// MARK: - Controller

/// Isolates the private MediaRemote framework behind guarded `dlopen`/`dlsym`
/// lookups. All framework access goes through injected closures so behaviour is
/// testable and every missing framework/symbol produces `.unavailable` instead
/// of a crash.
final class MediaRemoteController {
    let availability: MediaRemoteAvailability

    private let sendHandler: ((MediaRemoteCommand) -> Bool)?
    private let fetchHandler: ((@escaping (MediaNowPlayingInfo?) -> Void) -> Void)?
    private var refreshTimer: Timer?
    private var refreshHandler: ((MediaNowPlayingInfo?) -> Void)?

    init(
        availability: MediaRemoteAvailability = .unavailable(reason: String(localized: "MediaRemote framework is unavailable")),
        send: ((MediaRemoteCommand) -> Bool)? = nil,
        fetch: ((@escaping (MediaNowPlayingInfo?) -> Void) -> Void)? = nil
    ) {
        self.availability = availability
        self.sendHandler = send
        self.fetchHandler = fetch
    }

    @discardableResult
    func send(_ command: MediaRemoteCommand) -> Bool {
        guard availability.isAvailable, let sendHandler else { return false }
        return sendHandler(command)
    }

    /// Fetches current now-playing info. When MediaRemote is unavailable (or the
    /// backend fails) the completion receives nil, never an invented player.
    func fetchNowPlaying(completion: @escaping (MediaNowPlayingInfo?) -> Void) {
        guard availability.isAvailable, let fetchHandler else {
            completion(nil)
            return
        }
        fetchHandler(completion)
    }

    /// Periodically refreshes now-playing state while the plugin is active.
    /// Uses a 2-second run-loop timer (no busy loop); when unavailable the
    /// handler receives nil once and no timer is scheduled.
    func startPeriodicRefresh(
        interval: TimeInterval = 2.0,
        handler: @escaping (MediaNowPlayingInfo?) -> Void
    ) {
        stopPeriodicRefresh()
        refreshHandler = handler
        guard availability.isAvailable else {
            refreshHandler = nil
            handler(nil)
            return
        }
        refreshNow()
        let safeInterval = max(0.5, interval.isFinite ? interval : 2.0)
        let timer = Timer(timeInterval: safeInterval, repeats: true) { [weak self] _ in
            self?.refreshNow()
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    func refreshNow() {
        fetchNowPlaying { [weak self] info in
            guard let self else { return }
            let handler = self.refreshHandler
            DispatchQueue.main.async {
                handler?(info)
            }
        }
    }

    func stopPeriodicRefresh() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        refreshHandler = nil
    }

    deinit {
        refreshTimer?.invalidate()
    }
}

#if APFELBINDUNG_LOGIC_TESTS
extension MediaRemoteController {
    static func live() -> MediaRemoteController {
        MediaRemoteController(availability: .unavailable(reason: "MediaRemote is not loaded in logic-test builds"))
    }
}
#else
import Darwin

extension MediaRemoteController {
    private typealias SendCommandFunction = @convention(c) (UInt32, AnyObject?) -> Bool
    private typealias GetNowPlayingInfoFunction = @convention(c) (DispatchQueue, @escaping ([String: Any]) -> Void) -> Void

    private struct Bridge {
        let send: SendCommandFunction
        let getInfo: GetNowPlayingInfoFunction
    }

    private enum LoadedBridge {
        case success(Bridge)
        case failure(String)
    }

    private static let loadedBridge: LoadedBridge = {
        let paths = [
            "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote",
            "/System/Library/PrivateFrameworks/MediaRemote.framework/Versions/Current/MediaRemote"
        ]
        var openedFramework = false
        var missingSymbols: [String] = []

        for path in paths {
            guard let handle = dlopen(path, RTLD_LAZY) else { continue }
            openedFramework = true
            let sendSymbol = dlsym(handle, "MRMediaRemoteSendCommand")
            let infoSymbol = dlsym(handle, "MRMediaRemoteGetNowPlayingInfo")
            if sendSymbol == nil { missingSymbols.append("MRMediaRemoteSendCommand") }
            if infoSymbol == nil { missingSymbols.append("MRMediaRemoteGetNowPlayingInfo") }
            guard let sendSymbol, let infoSymbol else { continue }
            let send = unsafeBitCast(sendSymbol, to: SendCommandFunction.self)
            let getInfo = unsafeBitCast(infoSymbol, to: GetNowPlayingInfoFunction.self)
            return .success(Bridge(send: send, getInfo: getInfo))
        }

        if !openedFramework {
            return .failure(String(localized: "MediaRemote framework not found"))
        }
        if !missingSymbols.isEmpty {
            let unique = Array(Set(missingSymbols)).sorted().joined(separator: ", ")
            return .failure(String(format: String(localized: "MediaRemote symbols unavailable: %@"), unique))
        }
        return .failure(String(localized: "MediaRemote framework unavailable"))
    }()

    static func live() -> MediaRemoteController {
        switch loadedBridge {
        case .success(let bridge):
            return MediaRemoteController(
                availability: .available,
                send: { command in
                    bridge.send(command.rawValue, nil)
                },
                fetch: { completion in
                    bridge.getInfo(DispatchQueue.global(qos: .userInitiated)) { raw in
                        let info = MediaRemoteNowPlayingParser.parse(raw)
                        DispatchQueue.main.async {
                            completion(info)
                        }
                    }
                }
            )
        case .failure(let reason):
            return MediaRemoteController(availability: .unavailable(reason: reason))
        }
    }
}
#endif
