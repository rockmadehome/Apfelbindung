import Foundation

/// UI-side access to the same MediaRemote bridge used by MediaControlPlugin for
/// local Mac transport controls. MediaControlPlugin exposes now-playing state
/// for the UI; the private framework controller is used directly for commands
/// because the plugin does not yet expose public local control methods.
@MainActor
final class SystemMediaControl {
    static let shared = SystemMediaControl()

    private let controller = MediaRemoteController.live()

    var isAvailable: Bool { controller.availability.isAvailable }
    var unavailableReason: String? { controller.availability.reason }

    @discardableResult
    func send(_ command: MediaRemoteCommand) -> Bool {
        controller.send(command)
    }
}
