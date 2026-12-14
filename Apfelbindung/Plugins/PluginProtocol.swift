import Foundation

@MainActor
protocol PluginProtocol {
    var device: Device { get }
    func canHandle(type: String) -> Bool
    func handle(packet: NetworkPacket)

    /// Called once when the plugin instance is installed for a device.
    func start()
    /// Called when the plugin is disabled, removed, or the device disconnects.
    func stop()
    /// Called when the connection is finalized and the device is paired.
    func onDeviceReady()
    /// Called when the device connection drops.
    func onDisconnect()
}

extension PluginProtocol {
    func start() {}
    func stop() {}
    func onDeviceReady() {}
    func onDisconnect() {}
}
