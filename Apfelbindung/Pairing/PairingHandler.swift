import Foundation
import AppKit

@MainActor
class PairingHandler {
    static func showPairingRequest(from device: Device, connection: KDEConnection, pairTimestamp: Int? = nil, completion: @escaping (Bool) -> Void) {
        let verificationKey = VerificationKeyHelper.computeFromConnection(conn: connection, pairTimestamp: pairTimestamp)

        let alert = NSAlert()
        alert.messageText = String(localized: "Pairing Request")
        alert.informativeText = String(format: String(localized: "%1$@ wants to pair.\n\nVerification key: %2$@\n\nMake sure this matches the key shown on %1$@."), device.name, verificationKey)
        alert.alertStyle = .informational
        alert.addButton(withTitle: String(localized: "Accept"))
        alert.addButton(withTitle: String(localized: "Reject"))
        alert.icon = NSImage(systemSymbolName: "link.badge.plus", accessibilityDescription: String(localized: "Pairing"))

        // Bring app to front so the alert is visible
        NSApp.activate()

        // runModal is acceptable here — pairing is a rare, user-initiated event.
        // The brief main thread block (until user clicks) is preferable to an invisible dialog.
        let response = alert.runModal()
        completion(response == .alertFirstButtonReturn)
    }
}
