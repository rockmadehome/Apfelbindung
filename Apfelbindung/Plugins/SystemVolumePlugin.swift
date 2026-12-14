import Foundation

#if !APFELBINDUNG_LOGIC_TESTS

import Combine

/// Single packet handler for the `systemvolume` plugin. It handles both
/// directions on the Mac:
/// - `kdeconnect.systemvolume.request` from the paired phone (requests the
///   Mac's sink list or changes its default output volume/mute)
/// - `kdeconnect.systemvolume` from the paired phone (the phone's own streams)
///
/// RemoteSystemVolumePlugin is a capability-less reactive facade over this
/// plugin for the macOS UI; registering both without duplication keeps the
/// manifest capabilities exact.
@MainActor
final class SystemVolumePlugin: PluginProtocol, ObservableObject {
    let device: Device
    private let audio: CoreAudioController
    private var isActive = false
    private var pollTimer: Timer?

    @Published private(set) var localSink: SystemVolumeSink?
    @Published private(set) var localAvailability: CoreAudioAvailability = .unavailable(reason: String(localized: "Not started"))
    @Published private(set) var remoteState = RemoteSystemVolumeState()
    @Published private(set) var lastError: String?

    init(device: Device, audio: CoreAudioController? = nil) {
        self.device = device
        self.audio = audio ?? CoreAudioController.shared
    }

    // MARK: - Observable facade for S12

    var localSinks: [SystemVolumeSink] {
        localSink.map { [$0] } ?? []
    }

    var remoteStreams: [SystemVolumeSink] {
        remoteState.streams
    }

    var remoteAvailability: RemoteSystemVolumeAvailability {
        remoteState.availability
    }

    // MARK: - PluginProtocol

    func canHandle(type: String) -> Bool {
        type == SystemVolumeProtocol.requestType || type == SystemVolumeProtocol.stateType
    }

    func start() {
        isActive = true
        refreshLocalState(announceToPhone: false)
        startPolling()
        notifyRemoteFacade()
    }

    func stop() {
        isActive = false
        stopPolling()
        clearStates()
    }

    func onDeviceReady() {
        isActive = true
        refreshLocalState(announceToPhone: false)
        startPolling()
        if isDevicePaired && isDeviceConnected {
            sendLocalState()
            _ = requestRemoteStreams()
        }
        notifyRemoteFacade()
    }

    func onDisconnect() {
        isActive = false
        stopPolling()
        clearStates()
    }

    func handle(packet: NetworkPacket) {
        guard packet.type == SystemVolumeProtocol.requestType
                || packet.type == SystemVolumeProtocol.stateType else { return }
        guard isDevicePaired else {
            KLog.log("[SystemVolume] Ignoring packet from unpaired device")
            return
        }

        let rawBody = packet.body.mapValues { $0.value }
        if packet.type == SystemVolumeProtocol.stateType {
            handleRemoteState(rawBody)
            return
        }
        handleLocalRequest(rawBody)
    }

    // MARK: - Local Mac volume

    @discardableResult
    func setLocalVolume(percent: Int) -> Bool {
        let result = audio.setVolume(percent: percent)
        applyLocalResult(result, announceToPhone: true)
        return result.isSuccess
    }

    @discardableResult
    func setLocalMuted(_ muted: Bool) -> Bool {
        let result = audio.setMuted(muted)
        applyLocalResult(result, announceToPhone: true)
        return result.isSuccess
    }

    func refreshLocalState(announceToPhone: Bool) {
        let previous = localSink
        let result = audio.currentSink()
        switch result {
        case .success(let sink):
            localSink = sink
            localAvailability = .available
            lastError = nil
            if announceToPhone || previous != sink {
                if isDevicePaired && isDeviceConnected {
                    sendLocalState()
                }
            }
        case .failure(let error):
            localSink = nil
            localAvailability = .unavailable(reason: error.message)
            if announceToPhone || previous != nil {
                if isDevicePaired && isDeviceConnected {
                    sendLocalState()
                }
            }
        }
    }

    private func handleLocalRequest(_ rawBody: [String: Any]) {
        guard let request = SystemVolumePacketCodec.parseRequest(rawBody) else {
            KLog.log("[SystemVolume] Ignoring malformed volume request", level: .warn)
            return
        }

        if request.isRequest {
            refreshLocalState(announceToPhone: false)
            if !request.hasChanges {
                sendLocalState()
                return
            }
        }

        guard request.hasChanges else { return }
        if let requestedName = request.name {
            let currentName = localSink?.name ?? SystemVolumeSink.defaultOutputName
            let currentDescription = localSink?.description
            let matchesCurrent = requestedName == currentName
                || (currentDescription != nil && requestedName == currentDescription)
            guard matchesCurrent else {
                KLog.log("[SystemVolume] Ignoring command for unknown sink")
                return
            }
        }

        var failure: CoreAudioControllerError?
        if let volume = request.volume {
            if case .failure(let error) = audio.setVolume(percent: volume) {
                failure = error
            }
        }
        if let muted = request.muted {
            if case .failure(let error) = audio.setMuted(muted) {
                failure = error
            }
        }

        let snapshot = audio.currentSink()
        if let failure {
            localSink = nil
            localAvailability = .unavailable(reason: failure.message)
            lastError = failure.message
            KLog.log("[SystemVolume] Local volume change failed: \(failure.message)", level: .error)
        } else {
            applyLocalResult(snapshot, announceToPhone: false)
        }
        sendLocalState()
    }

    private func applyLocalResult(
        _ result: Result<SystemVolumeSink, CoreAudioControllerError>,
        announceToPhone: Bool
    ) {
        switch result {
        case .success(let sink):
            let changed = localSink != sink
            localSink = sink
            localAvailability = .available
            lastError = nil
            if announceToPhone && changed && isDevicePaired && isDeviceConnected {
                sendLocalState()
            }
        case .failure(let error):
            localSink = nil
            localAvailability = .unavailable(reason: error.message)
            lastError = error.message
            KLog.log("[SystemVolume] Local volume operation failed: \(error.message)", level: .error)
            if announceToPhone && isDevicePaired && isDeviceConnected {
                sendLocalState()
            }
        }
    }

    private func sendLocalState() {
        guard isDevicePaired && isDeviceConnected else { return }
        let sinks = localSink.map { [$0] } ?? []
        let body = SystemVolumePacketCodec.encodeStateBody(sinks)
        device.send(NetworkPacket(
            type: SystemVolumeProtocol.stateType,
            body: body.mapValues { AnyCodable($0) }
        ))
    }

    private func startPolling() {
        stopPolling()
        guard isActive else { return }
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isActive else { return }
                self.refreshLocalState(announceToPhone: true)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    // MARK: - Remote phone streams

    private func handleRemoteState(_ rawBody: [String: Any]) {
        guard let streams = SystemVolumePacketCodec.parseSinksBody(rawBody) else {
            KLog.log("[SystemVolume] Ignoring malformed remote volume state", level: .warn)
            return
        }
        var updated = remoteState
        updated.apply(streams: streams, at: Date())
        remoteState = updated
        lastError = nil
        notifyRemoteFacade()
        KLog.log("[SystemVolume] Remote streams updated count=\(streams.count)")
    }

    @discardableResult
    func requestRemoteStreams() -> Bool {
        let body = SystemVolumePacketCodec.encodeRequestStateBody()
        return sendRemoteRequest(body: body)
    }

    @discardableResult
    func setRemoteVolume(name: String, volume: Int) -> Bool {
        guard let body = SystemVolumePacketCodec.encodeSetBody(name: name, volume: volume, muted: nil) else {
            return false
        }
        guard sendRemoteRequest(body: body) else { return false }
        applyRemoteLocalChange(name: name, volume: volume, muted: nil)
        return true
    }

    @discardableResult
    func setRemoteMuted(name: String, muted: Bool) -> Bool {
        guard let body = SystemVolumePacketCodec.encodeSetBody(name: name, volume: nil, muted: muted) else {
            return false
        }
        guard sendRemoteRequest(body: body) else { return false }
        applyRemoteLocalChange(name: name, volume: nil, muted: muted)
        return true
    }

    private func sendRemoteRequest(body: [String: Any]) -> Bool {
        guard isDevicePaired, isDeviceConnected else {
            markRemoteUnavailable(String(localized: "Device is not connected"))
            return false
        }
        device.send(NetworkPacket(
            type: SystemVolumeProtocol.requestType,
            body: body.mapValues { AnyCodable($0) }
        ))
        return true
    }

    private func applyRemoteLocalChange(name: String, volume: Int?, muted: Bool?) {
        var updated = remoteState
        guard updated.applyLocalChange(name: name, volume: volume, muted: muted) else { return }
        remoteState = updated
        notifyRemoteFacade()
    }

    private func markRemoteUnavailable(_ reason: String) {
        var updated = remoteState
        updated.markUnavailable(reason, at: Date())
        remoteState = updated
        notifyRemoteFacade()
        KLog.log("[SystemVolume] Remote volume unavailable: \(reason)", level: .warn)
    }

    private func notifyRemoteFacade() {
        if let facade = device.plugins["remotesystemvolume"] as? RemoteSystemVolumePlugin {
            facade.mirrorRemoteState(remoteState)
        }
    }

    private func clearStates() {
        localSink = nil
        localAvailability = .unavailable(reason: String(localized: "Not active"))
        lastError = nil
        var updated = remoteState
        updated.clear()
        remoteState = updated
        notifyRemoteFacade()
    }

    // MARK: - Helpers

    private var isDevicePaired: Bool {
        device.connectionState == .paired && Config.shared.isPaired(deviceId: device.id)
    }

    private var isDeviceConnected: Bool {
        device.kdeConn?.running == true
    }
}

private extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}

#endif
