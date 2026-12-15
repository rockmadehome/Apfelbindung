import Foundation

/// Static description of a plugin: identity, display metadata, declared packet
/// directions and default enablement. Pure data so it can be shared by the
/// runtime registry, the UI and the logic tests without loading plugin code.
struct PluginManifest: Equatable {
    let id: String
    let displayName: String
    let description: String
    let iconName: String
    let incomingCapabilities: [String]
    let outgoingCapabilities: [String]
    /// Reactive plugins respond to local system state instead of packet types
    /// and are allowed to declare no capabilities.
    let reactive: Bool
    let defaultEnabled: Bool

    init(
        id: String,
        displayName: String,
        description: String,
        iconName: String,
        incomingCapabilities: [String] = [],
        outgoingCapabilities: [String] = [],
        reactive: Bool = false,
        defaultEnabled: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.description = description
        self.iconName = iconName
        self.incomingCapabilities = incomingCapabilities
        self.outgoingCapabilities = outgoingCapabilities
        self.reactive = reactive
        self.defaultEnabled = defaultEnabled
    }
}

/// Single source of truth for plugin manifests and the capability lists
/// advertised in `kdeconnect.identity`.
enum PluginManifests {
    /// Capabilities implemented by core (not a plugin).
    static let coreIncomingCapabilities: [String] = ["kdeconnect.pair"]
    static let coreOutgoingCapabilities: [String] = ["kdeconnect.pair"]

    /// Rebuilt on access so localized display names and descriptions always
    /// resolve through the current runtime language.
    static var all: [PluginManifest] { [
        PluginManifest(
            id: "ping",
            displayName: String(localized: "Ping"),
            description: String(localized: "Send and receive pings"),
            iconName: "bell.fill",
            incomingCapabilities: ["kdeconnect.ping"],
            outgoingCapabilities: ["kdeconnect.ping"],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "battery",
            displayName: String(localized: "Battery"),
            description: String(localized: "Show phone battery level"),
            iconName: "battery.100",
            incomingCapabilities: ["kdeconnect.battery"],
            outgoingCapabilities: ["kdeconnect.battery.request"],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "notification",
            displayName: String(localized: "Notifications"),
            description: String(localized: "Mirror phone notifications"),
            iconName: "app.badge.fill",
            incomingCapabilities: ["kdeconnect.notification"],
            outgoingCapabilities: [
                "kdeconnect.notification.request",
                "kdeconnect.notification.reply",
                "kdeconnect.notification.action"
            ],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "telephony",
            displayName: String(localized: "Telephony"),
            description: String(localized: "Call alerts, media pause"),
            iconName: "phone.fill",
            incomingCapabilities: ["kdeconnect.telephony"],
            outgoingCapabilities: ["kdeconnect.telephony.request_mute"],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "clipboard",
            displayName: String(localized: "Clipboard Sync"),
            description: String(localized: "Share clipboard content"),
            iconName: "doc.on.clipboard.fill",
            incomingCapabilities: [
                "kdeconnect.clipboard",
                "kdeconnect.clipboard.connect",
                "kdeconnect.clipboard.file"
            ],
            outgoingCapabilities: [
                "kdeconnect.clipboard",
                "kdeconnect.clipboard.connect",
                "kdeconnect.clipboard.file"
            ],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "findmyphone",
            displayName: String(localized: "Find My Phone"),
            description: String(localized: "Ring your phone or find this Mac"),
            iconName: "location.fill",
            incomingCapabilities: ["kdeconnect.findmyphone.request"],
            outgoingCapabilities: ["kdeconnect.findmyphone.request"],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "share",
            displayName: String(localized: "File Transfer"),
            description: String(localized: "Send and receive files"),
            iconName: "paperplane.fill",
            incomingCapabilities: ["kdeconnect.share.request"],
            outgoingCapabilities: ["kdeconnect.share.request"],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "sms",
            displayName: String(localized: "SMS Messages"),
            description: String(localized: "Read and send messages"),
            iconName: "message.fill",
            incomingCapabilities: [
                "kdeconnect.sms.messages",
                "kdeconnect.sms.attachment_file"
            ],
            outgoingCapabilities: [
                "kdeconnect.sms.request",
                "kdeconnect.sms.request_conversations",
                "kdeconnect.sms.request_conversation",
                "kdeconnect.sms.request_attachment"
            ],
            // Preserve the pre-4.0 default: SMS is opt-in per device.
            defaultEnabled: false
        ),
        PluginManifest(
            id: "contacts",
            displayName: String(localized: "Contacts"),
            description: String(localized: "Share contacts with paired devices"),
            iconName: "person.crop.circle.fill",
            incomingCapabilities: [
                "kdeconnect.contacts.request_all_uids_timestamps",
                "kdeconnect.contacts.request_vcards_by_uid"
            ],
            outgoingCapabilities: [
                "kdeconnect.contacts.response_uids_timestamps",
                "kdeconnect.contacts.response_vcards"
            ],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "lockdevice",
            displayName: String(localized: "Lock Device"),
            description: String(localized: "Lock this Mac and your phone"),
            iconName: "lock.fill",
            incomingCapabilities: ["kdeconnect.lock"],
            outgoingCapabilities: ["kdeconnect.lock.request"],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "connectivity-report",
            displayName: String(localized: "Connectivity Report"),
            description: String(localized: "Show phone network type and signal strength"),
            iconName: "wifi",
            incomingCapabilities: ["kdeconnect.connectivity_report"],
            outgoingCapabilities: ["kdeconnect.connectivity_report.request"],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "runcommand",
            displayName: String(localized: "Run Commands"),
            description: String(localized: "Run configured commands from paired devices"),
            iconName: "terminal.fill",
            incomingCapabilities: ["kdeconnect.runcommand.request"],
            outgoingCapabilities: [
                "kdeconnect.runcommand",
                "kdeconnect.runcommand.output"
            ],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "mpriscontrol",
            displayName: String(localized: "Media Control"),
            description: String(localized: "Control Mac media playback from paired devices"),
            iconName: "play.circle.fill",
            incomingCapabilities: ["kdeconnect.mpris.request"],
            outgoingCapabilities: ["kdeconnect.mpris"],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "mprisremote",
            displayName: String(localized: "Media Remote"),
            description: String(localized: "Show and control your phone's media player"),
            iconName: "music.note.list",
            incomingCapabilities: ["kdeconnect.mpris"],
            outgoingCapabilities: ["kdeconnect.mpris.request"],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "systemvolume",
            displayName: String(localized: "System Volume"),
            description: String(localized: "Control Mac system volume and phone streams"),
            iconName: "speaker.wave.2.fill",
            incomingCapabilities: [
                "kdeconnect.systemvolume.request",
                "kdeconnect.systemvolume"
            ],
            outgoingCapabilities: [
                "kdeconnect.systemvolume",
                "kdeconnect.systemvolume.request"
            ],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "remotesystemvolume",
            displayName: String(localized: "Remote System Volume"),
            description: String(localized: "Show and adjust phone volume from the Mac"),
            iconName: "slider.horizontal.3",
            incomingCapabilities: [],
            outgoingCapabilities: [],
            reactive: true,
            defaultEnabled: true
        ),
        PluginManifest(
            id: "screensaver-inhibit",
            displayName: String(localized: "Screensaver Inhibit"),
            description: String(localized: "Keep the display awake during remote input"),
            iconName: "display",
            incomingCapabilities: [],
            outgoingCapabilities: [],
            reactive: true,
            defaultEnabled: true
        ),
        PluginManifest(
            id: "mousepad",
            displayName: String(localized: "Mousepad"),
            description: String(localized: "Use a paired phone as a trackpad"),
            iconName: "cursorarrow.rays",
            incomingCapabilities: ["kdeconnect.mousepad.request"],
            outgoingCapabilities: [],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "remotekeyboard",
            displayName: String(localized: "Remote Keyboard"),
            description: String(localized: "Type on this Mac from a paired phone"),
            iconName: "keyboard.fill",
            incomingCapabilities: [
                "kdeconnect.remotekeyboard",
                "kdeconnect.keyboardstate",
                "kdeconnect.mousepad.keyboardstate"
            ],
            outgoingCapabilities: [],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "presenter",
            displayName: String(localized: "Presenter"),
            description: String(localized: "Control presentations from a paired phone"),
            iconName: "play.rectangle.fill",
            incomingCapabilities: ["kdeconnect.presenter"],
            outgoingCapabilities: [],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "digitizer",
            displayName: String(localized: "Digitizer"),
            description: String(localized: "Use a paired phone as a drawing tablet"),
            iconName: "pencil.tip.crop.circle",
            incomingCapabilities: [
                "kdeconnect.digitizer",
                "kdeconnect.digitizer.session"
            ],
            outgoingCapabilities: [],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "inputsharing",
            displayName: String(localized: "Input Sharing"),
            description: String(localized: "Share keyboard and mouse with a paired device"),
            iconName: "arrow.left.arrow.right",
            incomingCapabilities: [
                "kdeconnect.shareinputdevices",
                "kdeconnect.shareinputdevices.request"
            ],
            outgoingCapabilities: [
                "kdeconnect.mousepad.request",
                "kdeconnect.shareinputdevices.request"
            ],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "sftp",
            displayName: String(localized: "SFTP"),
            description: String(localized: "Browse files over SFTP with optional sshfs"),
            iconName: "folder.fill",
            incomingCapabilities: [
                "kdeconnect.sftp.request",
                "kdeconnect.sftp"
            ],
            outgoingCapabilities: [
                "kdeconnect.sftp.request"
            ],
            defaultEnabled: true
        ),
        PluginManifest(
            id: "sendnotifications",
            displayName: String(localized: "Send Notifications"),
            description: String(localized: "Experimental: send Apfelbindung notifications to a paired device"),
            iconName: "paperplane.fill",
            incomingCapabilities: [],
            outgoingCapabilities: [
                "kdeconnect.notification"
            ],
            defaultEnabled: false
        )
    ] }

    static var defaultEnabledPluginIds: Set<String> {
        Set(all.filter { $0.defaultEnabled }.map { $0.id })
    }

    /// Returns a freshly localized manifest for the given id.
    static func manifest(for id: String) -> PluginManifest? {
        all.first(where: { $0.id == id })
    }

    static func derivedIncomingCapabilities(from manifests: [PluginManifest]? = nil) -> [String] {
        let list = manifests ?? all
        return deduplicated(list.flatMap { $0.incomingCapabilities } + coreIncomingCapabilities)
    }

    static func derivedOutgoingCapabilities(from manifests: [PluginManifest]? = nil) -> [String] {
        let list = manifests ?? all
        return deduplicated(list.flatMap { $0.outgoingCapabilities } + coreOutgoingCapabilities)
    }

    /// Returns invariant violations for a manifest list. Empty means valid.
    static func validate(_ manifests: [PluginManifest]? = nil) -> [String] {
        let list = manifests ?? all
        var issues: [String] = []
        var seenIds = Set<String>()

        for manifest in list {
            if manifest.id.isEmpty {
                issues.append("empty plugin id")
            } else if !seenIds.insert(manifest.id).inserted {
                issues.append("duplicate plugin id: \(manifest.id)")
            }
            if manifest.displayName.isEmpty {
                issues.append("\(manifest.id): empty displayName")
            }
            if manifest.description.isEmpty {
                issues.append("\(manifest.id): empty description")
            }
            if manifest.iconName.isEmpty {
                issues.append("\(manifest.id): empty iconName")
            }
            if !manifest.reactive && manifest.incomingCapabilities.isEmpty && manifest.outgoingCapabilities.isEmpty {
                issues.append("\(manifest.id): no declared capabilities")
            }
            for capability in manifest.incomingCapabilities {
                if !capability.hasPrefix("kdeconnect.") {
                    issues.append("\(manifest.id): invalid incoming capability \(capability)")
                }
            }
            for capability in manifest.outgoingCapabilities {
                if !capability.hasPrefix("kdeconnect.") {
                    issues.append("\(manifest.id): invalid outgoing capability \(capability)")
                }
            }
            if Set(manifest.incomingCapabilities).count != manifest.incomingCapabilities.count {
                issues.append("\(manifest.id): duplicate incoming capability")
            }
            if Set(manifest.outgoingCapabilities).count != manifest.outgoingCapabilities.count {
                issues.append("\(manifest.id): duplicate outgoing capability")
            }
        }

        return issues
    }

    private static func deduplicated(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values where seen.insert(value).inserted {
            result.append(value)
        }
        return result
    }
}
