import Foundation
import Combine

@MainActor
final class LockDevicePlugin: PluginProtocol, ObservableObject {
    let device: Device

    @Published private(set) var lastResult: LockAttemptResult?
    private let controller: LockScreenController

    init(device: Device) {
        self.device = device
        self.controller = LockScreenController.shared
    }

    var lastErrorDescription: String? {
        guard case .failed(let reason) = lastResult else { return nil }
        return reason.userMessage
    }

    func canHandle(type: String) -> Bool {
        type == "kdeconnect.lock"
    }

    func handle(packet: NetworkPacket) {
        guard packet.type == "kdeconnect.lock" else { return }
        guard device.connectionState == .paired, Config.shared.isPaired(deviceId: device.id) else {
            lastResult = .ignoredUnpaired
            KLog.log("[LockDevice] Ignoring lock request from unpaired device")
            return
        }
        switch LockRequestPolicy.incoming(isPaired: true) {
        case .lockLocal:
            let result = controller.lock()
            lastResult = result
            switch result {
            case .locked(let method):
                KLog.log("[LockDevice] Lock request completed via \(method)")
            case .failed(let reason):
                KLog.log("[LockDevice] Lock request failed: \(reason)", level: .error)
            case .ignoredUnpaired:
                break
            }
        case .ignoreUnpaired:
            lastResult = .ignoredUnpaired
            KLog.log("[LockDevice] Ignoring lock request from unpaired device")
        default:
            break
        }
    }

    /// Requests the paired phone to lock itself via `kdeconnect.lock.request`.
    /// Returns false when the device is unpaired or lacks a live connection.
    @discardableResult
    func requestPhoneLock() -> Bool {
        let isPaired = device.connectionState == .paired && Config.shared.isPaired(deviceId: device.id)
        let isConnected = device.kdeConn?.running == true
        switch LockRequestPolicy.outgoing(isPaired: isPaired, isConnected: isConnected) {
        case .sendRemoteLockRequest:
            device.send(NetworkPacket(type: "kdeconnect.lock.request"))
            KLog.log("[LockDevice] Sent lock request to phone")
            return true
        case .ignoreUnpaired:
            KLog.log("[LockDevice] Not sending lock request: device is not paired")
            return false
        case .rejectNotConnected:
            KLog.log("[LockDevice] Not sending lock request: device is not connected")
            return false
        default:
            return false
        }
    }
}
