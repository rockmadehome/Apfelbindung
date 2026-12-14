import Foundation

// MARK: - Pure remote system-volume state (shared with Tools/LogicTests)

enum RemoteSystemVolumeAvailability: Equatable {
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

/// State of the paired phone's audio streams as received through
/// `kdeconnect.systemvolume` or adjusted optimistically while a control packet
/// is in flight. `available` with empty streams means the peer responded but
/// exposes nothing; `unavailable` carries a clear error and clears stale data.
struct RemoteSystemVolumeState: Equatable {
    private(set) var streams: [SystemVolumeSink] = []
    private(set) var availability: RemoteSystemVolumeAvailability = .unknown
    private(set) var lastUpdated: Date?

    var isEmpty: Bool {
        streams.isEmpty
    }

    var isUnavailable: Bool {
        if case .unavailable = availability { return true }
        return false
    }

    var errorDescription: String? {
        availability.errorDescription
    }

    @discardableResult
    mutating func apply(streams: [SystemVolumeSink], at date: Date) -> Bool {
        let normalized = streams.prefix(SystemVolumeProtocol.maxSinks).map { sink in
            SystemVolumeSink(
                name: sink.name,
                description: sink.description,
                volume: SystemVolumeMath.clampPercent(sink.volume),
                muted: sink.muted
            )
        }
        self.streams = Array(normalized)
        availability = .available
        lastUpdated = date
        return true
    }

    @discardableResult
    mutating func applyLocalChange(name: String, volume: Int?, muted: Bool?) -> Bool {
        guard let index = streams.firstIndex(where: { $0.name == name }) else {
            return false
        }
        let current = streams[index]
        let updated = SystemVolumeSink(
            name: current.name,
            description: current.description,
            volume: volume.map { SystemVolumeMath.clampPercent($0) } ?? current.volume,
            muted: muted ?? current.muted
        )
        guard updated != current else { return false }
        streams[index] = updated
        return true
    }

    mutating func markUnavailable(_ reason: String, at date: Date) {
        streams = []
        availability = .unavailable(reason)
        lastUpdated = date
    }

    mutating func clear() {
        streams = []
        availability = .unknown
        lastUpdated = nil
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import Combine

/// Reactive, capability-less facade for the macOS UI (S12). It never registers
/// a packet handler for `kdeconnect.systemvolume` or
/// `kdeconnect.systemvolume.request`; SystemVolumePlugin is the single handler
/// for both directions on this device. This plugin mirrors the phone stream
/// state from that handler and forwards requests/controls to it.
@MainActor
final class RemoteSystemVolumePlugin: PluginProtocol, ObservableObject {
    let device: Device

    @Published private(set) var remoteState = RemoteSystemVolumeState()

    init(device: Device) {
        self.device = device
    }

    // MARK: - Observable facade for S12

    var streams: [SystemVolumeSink] { remoteState.streams }
    var availability: RemoteSystemVolumeAvailability { remoteState.availability }
    var lastUpdated: Date? { remoteState.lastUpdated }
    var isEmpty: Bool { remoteState.isEmpty }
    var isUnavailable: Bool { remoteState.isUnavailable }
    var errorDescription: String? { remoteState.errorDescription }

    // MARK: - PluginProtocol (no packet handling)

    func canHandle(type: String) -> Bool { false }

    func handle(packet: NetworkPacket) {}

    func start() {
        syncFromHandler()
    }

    func stop() {
        var cleared = RemoteSystemVolumeState()
        cleared.clear()
        remoteState = cleared
    }

    func onDeviceReady() {
        syncFromHandler()
    }

    func onDisconnect() {
        var cleared = RemoteSystemVolumeState()
        cleared.clear()
        remoteState = cleared
    }

    // MARK: - Controls (delegated to the single handler)

    @discardableResult
    func requestStreams() -> Bool {
        guard let handler = handler else {
            markUnavailable(String(localized: "System volume plugin is disabled"))
            return false
        }
        return handler.requestRemoteStreams()
    }

    @discardableResult
    func setVolume(name: String, volume: Int) -> Bool {
        guard let handler = handler else {
            markUnavailable(String(localized: "System volume plugin is disabled"))
            return false
        }
        return handler.setRemoteVolume(name: name, volume: volume)
    }

    @discardableResult
    func setMuted(name: String, muted: Bool) -> Bool {
        guard let handler = handler else {
            markUnavailable(String(localized: "System volume plugin is disabled"))
            return false
        }
        return handler.setRemoteMuted(name: name, muted: muted)
    }

    /// Called by SystemVolumePlugin when remote stream state changes.
    func mirrorRemoteState(_ state: RemoteSystemVolumeState) {
        remoteState = state
    }

    // MARK: - Helpers

    private var handler: SystemVolumePlugin? {
        device.plugins["systemvolume"] as? SystemVolumePlugin
    }

    private func syncFromHandler() {
        if let handler {
            remoteState = handler.remoteState
        } else {
            markUnavailable(String(localized: "System volume plugin is disabled"))
        }
    }

    private func markUnavailable(_ reason: String) {
        var updated = remoteState
        updated.markUnavailable(reason, at: Date())
        remoteState = updated
    }
}

#endif
