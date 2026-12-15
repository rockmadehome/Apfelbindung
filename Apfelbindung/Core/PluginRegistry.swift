import Foundation

/// Optional descriptor-level lifecycle hooks. They run in addition to the
/// instance hooks declared by `PluginProtocol`, so future plugins can perform
/// setup/teardown that is not tied to a single plugin method.
struct PluginLifecycleHooks {
    var onStart: (@MainActor (Device, any PluginProtocol) -> Void)?
    var onStop: (@MainActor (Device, any PluginProtocol) -> Void)?
    var onDisconnect: (@MainActor (Device, any PluginProtocol) -> Void)?
    var onDeviceReady: (@MainActor (Device, any PluginProtocol) -> Void)?

    @MainActor func start(device: Device, plugin: any PluginProtocol) {
        onStart?(device, plugin)
    }

    @MainActor func stop(device: Device, plugin: any PluginProtocol) {
        onStop?(device, plugin)
    }

    @MainActor func disconnect(device: Device, plugin: any PluginProtocol) {
        onDisconnect?(device, plugin)
    }

    @MainActor func deviceReady(device: Device, plugin: any PluginProtocol) {
        onDeviceReady?(device, plugin)
    }
}

/// Runtime descriptor for an implemented plugin. The manifest holds pure data;
/// the factory creates a fresh instance bound to a single device.
struct PluginDescriptor {
    private let storedManifest: PluginManifest
    let lifecycleHooks: PluginLifecycleHooks?
    let factory: @MainActor (Device) -> any PluginProtocol

    /// Resolves the manifest through the current localization runtime so
    /// display names/descriptions never stay frozen in a previous language.
    var manifest: PluginManifest {
        PluginManifests.manifest(for: storedManifest.id) ?? storedManifest
    }

    init(
        manifest: PluginManifest,
        lifecycleHooks: PluginLifecycleHooks? = nil,
        factory: @escaping @MainActor (Device) -> any PluginProtocol
    ) {
        self.storedManifest = manifest
        self.lifecycleHooks = lifecycleHooks
        self.factory = factory
    }

    @MainActor func makePlugin(for device: Device) -> any PluginProtocol {
        factory(device)
    }
}

/// Registry of implemented plugins. DeviceManager instantiates plugins and
/// derives identity capabilities from this registry instead of hard-coding
/// plugins or packet type lists.
@MainActor
final class PluginRegistry {
    static let shared = PluginRegistry(descriptors: PluginRegistry.builtInDescriptors)

    static let builtInDescriptors: [PluginDescriptor] = [
        PluginDescriptor(manifest: manifest(for: "ping")) { device in
            PingPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "battery")) { device in
            BatteryPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "notification")) { device in
            NotificationPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "telephony")) { device in
            TelephonyPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "clipboard")) { device in
            ClipboardPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "findmyphone")) { device in
            // Single handler for kdeconnect.findmyphone.request: the subclass
            // replaces the basic plugin while preserving the FindMyPhonePlugin
            // cast and ringPhone() API used by the UI/registry.
            FindThisDevicePlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "share")) { device in
            SharePlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "sms")) { device in
            SMSPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "contacts")) { device in
            ContactsPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "lockdevice")) { device in
            LockDevicePlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "connectivity-report")) { device in
            ConnectivityReportPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "runcommand")) { device in
            RunCommandPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "mpriscontrol")) { device in
            MediaControlPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "mprisremote")) { device in
            MediaRemotePlugin(device: device)
        },
        // Order matters: systemvolume is the single packet handler and must be
        // constructed before the capability-less remotesystemvolume facade.
        PluginDescriptor(manifest: manifest(for: "systemvolume")) { device in
            SystemVolumePlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "remotesystemvolume")) { device in
            RemoteSystemVolumePlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "screensaver-inhibit")) { device in
            ScreensaverInhibitPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "mousepad")) { device in
            MousepadPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "remotekeyboard")) { device in
            RemoteKeyboardPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "presenter")) { device in
            PresenterPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "digitizer")) { device in
            DigitizerPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "inputsharing")) { device in
            InputSharingPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "sftp")) { device in
            SFTPPlugin(device: device)
        },
        PluginDescriptor(manifest: manifest(for: "sendnotifications")) { device in
            SendNotificationsPlugin(device: device)
        }
    ]

    let descriptors: [PluginDescriptor]
    private let descriptorsById: [String: PluginDescriptor]

    init(descriptors: [PluginDescriptor]) {
        self.descriptors = descriptors
        var map: [String: PluginDescriptor] = [:]
        for descriptor in descriptors {
            map[descriptor.manifest.id] = descriptor
        }
        self.descriptorsById = map
    }

    func descriptor(for id: String) -> PluginDescriptor? {
        descriptorsById[id]
    }

    var manifests: [PluginManifest] {
        descriptors.map { $0.manifest }
    }

    var defaultEnabledPluginIds: Set<String> {
        Set(manifests.filter { $0.defaultEnabled }.map { $0.id })
    }

    var incomingCapabilities: [String] {
        PluginManifests.derivedIncomingCapabilities(from: manifests)
    }

    var outgoingCapabilities: [String] {
        PluginManifests.derivedOutgoingCapabilities(from: manifests)
    }

    private static func manifest(for id: String) -> PluginManifest {
        guard let manifest = PluginManifests.manifest(for: id) else {
            preconditionFailure("Missing plugin manifest for id: \(id)")
        }
        return manifest
    }
}
