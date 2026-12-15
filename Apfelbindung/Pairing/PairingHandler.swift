import Foundation
import AppKit
import Security

@MainActor
class PairingHandler {
    /// Captures the exact peer certificate shown to the user (via its verification
    /// key) so acceptance can require the active connection to present the same DER.
    static func showPairingRequest(from device: Device, peerCertificate: SecCertificate, pairTimestamp: Int? = nil, completion: @escaping (Bool) -> Void) {
        let verificationKey: String
        if let identity = CertificateManager.shared.getOrCreateIdentity() {
            verificationKey = VerificationKeyHelper.computeVerificationKey(
                localIdentity: identity,
                peerCertificate: peerCertificate,
                pairTimestamp: pairTimestamp
            )
        } else {
            verificationKey = "Unknown"
        }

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
