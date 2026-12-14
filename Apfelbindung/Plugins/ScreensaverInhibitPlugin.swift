import Foundation
import Combine

/// Reactive plugin (no packet capabilities) that keeps the display awake while
/// remote input is active for this device. Remote input plugins call
/// `setRemoteInputActive(_:)`; stopping the plugin or disconnecting releases
/// this device's reference so the shared assertion is released when no active
/// remote input remains.
@MainActor
final class ScreensaverInhibitPlugin: PluginProtocol, ObservableObject {
    let device: Device
    @Published private(set) var isRemoteInputActive = false

    private let controller: ScreensaverInhibitController

    init(device: Device) {
        self.device = device
        self.controller = ScreensaverInhibitController.shared
    }

    private var token: String { "device:\(device.id)" }

    func canHandle(type: String) -> Bool { false }

    func handle(packet: NetworkPacket) {}

    func setRemoteInputActive(_ active: Bool) {
        if active {
            guard !isRemoteInputActive else { return }
            isRemoteInputActive = true
            controller.beginRemoteInput(token: token)
        } else {
            guard isRemoteInputActive else { return }
            isRemoteInputActive = false
            controller.endRemoteInput(token: token)
        }
    }

    func stop() {
        releaseRemoteInput()
    }

    func onDisconnect() {
        releaseRemoteInput()
    }

    private func releaseRemoteInput() {
        isRemoteInputActive = false
        controller.endRemoteInput(token: token)
    }
}
