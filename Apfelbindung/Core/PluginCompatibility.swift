import Foundation

// MARK: - Remote capability model and plugin compatibility (pure, shared with logic/XCTest)

/// Capabilities advertised by the remote peer in `kdeconnect.identity`.
/// `known == false` means no usable identity capability data has arrived yet;
/// callers must treat features as supported until the peer actually reports its
/// capabilities to avoid false "not supported" states before identity exchange.
struct RemoteCapabilities: Equatable {
    let incoming: Set<String>
    let outgoing: Set<String>
    let known: Bool

    static let unknown = RemoteCapabilities(incoming: [], outgoing: [], known: false)

    /// Tolerant parse of `incomingCapabilities` / `outgoingCapabilities`.
    /// Missing fields (or non-array values) produce empty sets; non-string and
    /// empty entries are ignored. If neither field is present the result is
    /// `.unknown` so older peers without capability arrays are never grayed out.
    static func parse(identityBody body: [String: Any]) -> RemoteCapabilities {
        let rawIncoming = body["incomingCapabilities"]
        let rawOutgoing = body["outgoingCapabilities"]
        let hasIncoming = rawIncoming != nil && !(rawIncoming is NSNull)
        let hasOutgoing = rawOutgoing != nil && !(rawOutgoing is NSNull)
        guard hasIncoming || hasOutgoing else { return .unknown }
        return RemoteCapabilities(
            incoming: stringSet(rawIncoming),
            outgoing: stringSet(rawOutgoing),
            known: true
        )
    }

    private static func stringSet(_ raw: Any?) -> Set<String> {
        var values: [Any] = []
        if let strings = raw as? [String] {
            values = strings
        } else if let array = raw as? [Any] {
            values = array
        }
        var result = Set<String>()
        for item in values {
            guard let string = item as? String else { continue }
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            result.insert(trimmed)
        }
        return result
    }
}

/// Computes whether a locally implemented plugin can interoperate with the
/// remote client based only on advertised capabilities.
enum PluginCompatibility {
    static let unsupportedMessageKey = "This feature is not supported by the KDE Connect client on the other machine."

    static var unsupportedMessage: String {
        String(localized: "This feature is not supported by the KDE Connect client on the other machine.")
    }

    static let inputSharingCapabilities: Set<String> = [
        "kdeconnect.shareinputdevices",
        "kdeconnect.shareinputdevices.request"
    ]

    static let sendNotificationsRequiredIncomingCapability = "kdeconnect.notification"

    /// Returns true when `manifest` is supported by `remote`. Unknown remote
    /// capabilities always report supported. Local-only reactive plugins are
    /// supported; `remotesystemvolume` delegates to `systemvolume`; input
    /// sharing and outgoing notifications have explicit contracts because their
    /// generic capability overlap would produce false positives.
    static func isSupported(manifest: PluginManifest, remote: RemoteCapabilities) -> Bool {
        guard remote.known else { return true }

        // remotesystemvolume delegates to systemvolume even though its own
        // manifest is reactive/capability-less.
        if manifest.id == "remotesystemvolume" {
            guard let systemVolume = PluginManifests.manifest(for: "systemvolume") else { return true }
            return isSupported(manifest: systemVolume, remote: remote)
        }

        // Local-only plugins depend on local system state, not remote packets.
        if manifest.id == "screensaver-inhibit" { return true }
        if manifest.reactive && manifest.incomingCapabilities.isEmpty && manifest.outgoingCapabilities.isEmpty {
            return true
        }

        if manifest.id == "inputsharing" {
            // KDE Connect Android has no shareinputdevices plugin; never infer
            // support from mousepad.request overlap in the generic heuristic.
            return !remote.incoming.isDisjoint(with: inputSharingCapabilities)
                || !remote.outgoing.isDisjoint(with: inputSharingCapabilities)
        }

        if manifest.id == "sendnotifications" {
            // We send notifications to the remote, so the remote must handle
            // incoming kdeconnect.notification (e.g. Android notification receive).
            return remote.incoming.contains(sendNotificationsRequiredIncomingCapability)
        }

        let hasIncoming = !manifest.incomingCapabilities.isEmpty
        let hasOutgoing = !manifest.outgoingCapabilities.isEmpty
        guard hasIncoming || hasOutgoing else { return true }

        let incomingMatch = !remote.outgoing.isDisjoint(with: Set(manifest.incomingCapabilities))
        let outgoingMatch = !remote.incoming.isDisjoint(with: Set(manifest.outgoingCapabilities))

        if hasIncoming && hasOutgoing {
            return incomingMatch || outgoingMatch
        }
        if hasIncoming {
            return incomingMatch
        }
        return outgoingMatch
    }

    static func isSupported(pluginId: String, remote: RemoteCapabilities) -> Bool {
        guard let manifest = PluginManifests.manifest(for: pluginId) else { return true }
        return isSupported(manifest: manifest, remote: remote)
    }
}
