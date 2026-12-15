import XCTest

@MainActor
final class PluginCapabilityTests: XCTestCase {
    private let requiredPluginIds: Set<String> = [
        "ping", "battery", "notification", "telephony", "clipboard", "findmyphone",
        "share", "sms", "contacts", "lockdevice", "connectivity-report", "runcommand",
        "mpriscontrol", "mprisremote", "systemvolume", "remotesystemvolume",
        "screensaver-inhibit", "mousepad", "remotekeyboard", "presenter",
        "digitizer", "inputsharing", "sftp", "sendnotifications"
    ]

    func testManifestInventoryInvariantsDefaultsAndReactivePlugins() {
        let manifests = PluginManifests.all
        XCTAssertEqual(manifests.count, 24)
        XCTAssertEqual(Set(manifests.map(\.id)), requiredPluginIds)
        XCTAssertEqual(manifests.map(\.id).count, Set(manifests.map(\.id)).count, "No duplicate plugin ids")
        XCTAssertTrue(PluginManifests.validate().isEmpty, "Built-in manifests must have no invariant violations")

        for manifest in manifests {
            XCTAssertFalse(manifest.id.isEmpty)
            XCTAssertFalse(manifest.displayName.isEmpty, "\(manifest.id) needs a display name")
            XCTAssertFalse(manifest.description.isEmpty, "\(manifest.id) needs a description")
            XCTAssertFalse(manifest.iconName.isEmpty, "\(manifest.id) needs an icon")
            if manifest.reactive {
                XCTAssertTrue(manifest.incomingCapabilities.isEmpty, "\(manifest.id) reactive plugin must not declare incoming capabilities")
                XCTAssertTrue(manifest.outgoingCapabilities.isEmpty, "\(manifest.id) reactive plugin must not declare outgoing capabilities")
            } else {
                XCTAssertFalse(
                    manifest.incomingCapabilities.isEmpty && manifest.outgoingCapabilities.isEmpty,
                    "\(manifest.id) must declare capabilities or be reactive"
                )
            }
            for capability in manifest.incomingCapabilities + manifest.outgoingCapabilities {
                XCTAssertTrue(capability.hasPrefix("kdeconnect."), "\(manifest.id) has invalid capability \(capability)")
            }
            XCTAssertEqual(Set(manifest.incomingCapabilities).count, manifest.incomingCapabilities.count)
            XCTAssertEqual(Set(manifest.outgoingCapabilities).count, manifest.outgoingCapabilities.count)
        }

        let reactive = manifests.filter(\.reactive)
        XCTAssertEqual(Set(reactive.map(\.id)), ["remotesystemvolume", "screensaver-inhibit"])
        XCTAssertTrue(reactive.allSatisfy { $0.incomingCapabilities.isEmpty && $0.outgoingCapabilities.isEmpty })
        XCTAssertTrue(reactive.allSatisfy(\.defaultEnabled))

        let sms = manifests.first { $0.id == "sms" }
        XCTAssertEqual(sms?.defaultEnabled, false, "SMS stays opt-in")
        let sendNotifications = manifests.first { $0.id == "sendnotifications" }
        XCTAssertEqual(sendNotifications?.defaultEnabled, false, "Outgoing notifications stay opt-in")
        XCTAssertEqual(sendNotifications?.outgoingCapabilities, ["kdeconnect.notification"])
        XCTAssertEqual(manifests.first { $0.id == "sftp" }?.defaultEnabled, true)
        XCTAssertEqual(PluginManifests.defaultEnabledPluginIds.contains("sms"), false)
        XCTAssertEqual(PluginManifests.defaultEnabledPluginIds.contains("sendnotifications"), false)
        XCTAssertEqual(PluginManifests.defaultEnabledPluginIds.contains("sftp"), true)
    }

    func testManifestValidationRejectsBrokenManifests() {
        let broken = [
            PluginManifest(
                id: "duplicate", displayName: "A", description: "A", iconName: "x",
                incomingCapabilities: ["bad.capability", "kdeconnect.a", "kdeconnect.a"]
            ),
            PluginManifest(
                id: "duplicate", displayName: "", description: "", iconName: ""
            )
        ]
        let issues = PluginManifests.validate(broken)
        XCTAssertTrue(issues.contains { $0.contains("duplicate plugin id: duplicate") })
        XCTAssertTrue(issues.contains { $0.contains("empty displayName") })
        XCTAssertTrue(issues.contains { $0.contains("empty description") })
        XCTAssertTrue(issues.contains { $0.contains("empty iconName") })
        XCTAssertTrue(issues.contains { $0.contains("no declared capabilities") })
        XCTAssertTrue(issues.contains { $0.contains("invalid incoming capability bad.capability") })
        XCTAssertTrue(issues.contains { $0.contains("duplicate incoming capability") })
    }

    func testRegistryMatchesManifestsAndCorePairCapabilities() {
        let registry = PluginRegistry.shared
        let manifests = registry.manifests
        XCTAssertEqual(manifests.count, PluginManifests.all.count)
        XCTAssertEqual(Set(manifests.map(\.id)), Set(PluginManifests.all.map(\.id)))
        XCTAssertTrue(PluginManifests.validate(manifests).isEmpty)
        for manifest in PluginManifests.all {
            let descriptor = registry.descriptor(for: manifest.id)
            XCTAssertNotNil(descriptor, "Registry must contain descriptor for \(manifest.id)")
            XCTAssertEqual(descriptor?.manifest, manifest)
        }
        XCTAssertNil(registry.descriptor(for: "does-not-exist"))

        let incoming = registry.incomingCapabilities
        let outgoing = registry.outgoingCapabilities
        XCTAssertEqual(incoming, PluginManifests.derivedIncomingCapabilities(from: manifests))
        XCTAssertEqual(outgoing, PluginManifests.derivedOutgoingCapabilities(from: manifests))
        XCTAssertEqual(Set(incoming).count, incoming.count, "Incoming capabilities must be deduplicated")
        XCTAssertEqual(Set(outgoing).count, outgoing.count, "Outgoing capabilities must be deduplicated")
        XCTAssertEqual(incoming.filter { $0 == "kdeconnect.pair" }.count, 1, "Core pair capability is advertised once")
        XCTAssertEqual(outgoing.filter { $0 == "kdeconnect.pair" }.count, 1)
        XCTAssertTrue(incoming.contains("kdeconnect.pair"))
        XCTAssertTrue(outgoing.contains("kdeconnect.pair"))
        XCTAssertTrue(incoming.allSatisfy { $0.hasPrefix("kdeconnect.") })
        XCTAssertTrue(outgoing.allSatisfy { $0.hasPrefix("kdeconnect.") })
        XCTAssertEqual(PluginManifests.coreIncomingCapabilities, ["kdeconnect.pair"])
        XCTAssertEqual(PluginManifests.coreOutgoingCapabilities, ["kdeconnect.pair"])

        let reactiveIds = Set(manifests.filter(\.reactive).map(\.id))
        XCTAssertTrue(registry.defaultEnabledPluginIds.contains("sftp"))
        XCTAssertFalse(registry.defaultEnabledPluginIds.contains("sms"))
        XCTAssertFalse(registry.defaultEnabledPluginIds.contains("sendnotifications"))
        XCTAssertTrue(reactiveIds.isSubset(of: registry.defaultEnabledPluginIds))
    }

    func testDeclaredCapabilitiesMatchActualPluginHandlers() throws {
        let allCapabilities = Set(
            PluginManifests.all.flatMap { $0.incomingCapabilities + $0.outgoingCapabilities }
                + PluginManifests.coreIncomingCapabilities
                + PluginManifests.coreOutgoingCapabilities
        )
        XCTAssertGreaterThan(allCapabilities.count, 30)

        // SharePlugin cleans stale .partial files from Config.shared.downloadDirectory
        // when constructed; point it at an isolated empty directory for the test.
        let previousDownloadDirectory = Config.shared.downloadDirectory
        let tempDirectory = try makeTestTempDirectory("plugin-capability-tests")
        Config.shared.downloadDirectory = tempDirectory.path
        defer {
            Config.shared.downloadDirectory = previousDownloadDirectory
            try? FileManager.default.removeItem(at: tempDirectory)
        }

        let device = Device(id: "capability-audit-\(UUID().uuidString)", name: "Capability Audit")
        let registry = PluginRegistry.shared

        for descriptor in registry.descriptors {
            let plugin = descriptor.makePlugin(for: device)
            let declaredIncoming = Set(descriptor.manifest.incomingCapabilities)

            for capability in declaredIncoming {
                XCTAssertTrue(
                    plugin.canHandle(type: capability),
                    "\(descriptor.manifest.id) declares \(capability) but its handler rejects it"
                )
            }
            for capability in allCapabilities.subtracting(declaredIncoming) {
                XCTAssertFalse(
                    plugin.canHandle(type: capability),
                    "\(descriptor.manifest.id) handles \(capability) but does not declare it incoming"
                )
            }
            XCTAssertFalse(plugin.canHandle(type: "kdeconnect.__unknown__"), "\(descriptor.manifest.id) must reject unknown types")
            XCTAssertEqual(plugin.device.id, device.id)

            if descriptor.manifest.reactive || descriptor.manifest.id == "sendnotifications" {
                XCTAssertTrue(declaredIncoming.isEmpty)
                XCTAssertFalse(plugin.canHandle(type: "kdeconnect.notification"))
            }
        }
    }

    func testPluginFactoryReturnsIndependentInstancesPerDevice() throws {
        let previousDownloadDirectory = Config.shared.downloadDirectory
        let tempDirectory = try makeTestTempDirectory("plugin-factory-tests")
        Config.shared.downloadDirectory = tempDirectory.path
        defer {
            Config.shared.downloadDirectory = previousDownloadDirectory
            try? FileManager.default.removeItem(at: tempDirectory)
        }

        let deviceA = Device(id: "factory-a", name: "A")
        let deviceB = Device(id: "factory-b", name: "B")
        for descriptor in PluginRegistry.shared.descriptors {
            let first = descriptor.makePlugin(for: deviceA)
            let second = descriptor.makePlugin(for: deviceB)
            XCTAssertEqual(first.device.id, deviceA.id)
            XCTAssertEqual(second.device.id, deviceB.id)
            XCTAssertFalse(
                (first as AnyObject) === (second as AnyObject),
                "\(descriptor.manifest.id) must not share plugin instances across devices"
            )
        }
    }
    // MARK: - Remote capability negotiation and compatibility gating (S18)

    func testRemoteCapabilityParsingAndCompatibilityMatrix() {
        let unknown = RemoteCapabilities.parse(identityBody: [:])
        XCTAssertFalse(unknown.known)
        XCTAssertTrue(PluginCompatibility.isSupported(pluginId: "inputsharing", remote: unknown))

        let parsed = RemoteCapabilities.parse(identityBody: [
            "incomingCapabilities": ["kdeconnect.ping", "kdeconnect.runcommand", 7, NSNull(), " "],
            "outgoingCapabilities": ["kdeconnect.ping", "kdeconnect.runcommand.request"]
        ])
        XCTAssertTrue(parsed.known)
        XCTAssertEqual(parsed.incoming, ["kdeconnect.ping", "kdeconnect.runcommand"])
        XCTAssertEqual(parsed.outgoing, ["kdeconnect.ping", "kdeconnect.runcommand.request"])

        let android = RemoteCapabilities(
            incoming: [
                "kdeconnect.pair", "kdeconnect.ping", "kdeconnect.battery.request",
                "kdeconnect.notification", "kdeconnect.notification.request",
                "kdeconnect.clipboard", "kdeconnect.clipboard.connect",
                "kdeconnect.telephony.request_mute", "kdeconnect.findmyphone.request",
                "kdeconnect.share.request",
                "kdeconnect.sms.request", "kdeconnect.sms.request_conversations",
                "kdeconnect.sms.request_conversation", "kdeconnect.sms.request_attachment",
                "kdeconnect.contacts.response_uids_timestamps", "kdeconnect.contacts.response_vcards",
                "kdeconnect.lock.request", "kdeconnect.connectivity_report.request",
                "kdeconnect.runcommand", "kdeconnect.runcommand.output",
                "kdeconnect.mpris", "kdeconnect.mpris.request",
                "kdeconnect.systemvolume", "kdeconnect.systemvolume.request",
                "kdeconnect.mousepad.request", "kdeconnect.mousepad.keyboardstate",
                "kdeconnect.digitizer", "kdeconnect.digitizer.session"
            ],
            outgoing: [
                "kdeconnect.pair", "kdeconnect.ping", "kdeconnect.battery",
                "kdeconnect.notification", "kdeconnect.notification.request",
                "kdeconnect.notification.reply", "kdeconnect.notification.action",
                "kdeconnect.clipboard", "kdeconnect.clipboard.connect",
                "kdeconnect.telephony", "kdeconnect.findmyphone.request",
                "kdeconnect.share.request",
                "kdeconnect.sms.messages", "kdeconnect.sms.attachment_file",
                "kdeconnect.contacts.request_all_uids_timestamps", "kdeconnect.contacts.request_vcards_by_uid",
                "kdeconnect.lock", "kdeconnect.connectivity_report",
                "kdeconnect.runcommand.request",
                "kdeconnect.mpris", "kdeconnect.mpris.request",
                "kdeconnect.systemvolume", "kdeconnect.systemvolume.request",
                "kdeconnect.mousepad.request", "kdeconnect.mousepad.keyboardstate",
                "kdeconnect.remotekeyboard", "kdeconnect.presenter",
                "kdeconnect.digitizer", "kdeconnect.digitizer.session"
            ],
            known: true
        )
        XCTAssertFalse(PluginCompatibility.isSupported(pluginId: "inputsharing", remote: android))
        for id in ["presenter", "mousepad", "remotekeyboard", "digitizer", "runcommand",
                   "mpriscontrol", "mprisremote", "systemvolume", "remotesystemvolume",
                   "notification", "clipboard", "sms", "contacts", "sendnotifications",
                   "ping", "findmyphone", "share", "lockdevice", "battery"] {
            XCTAssertTrue(PluginCompatibility.isSupported(pluginId: id, remote: android), id)
        }
        XCTAssertTrue(PluginCompatibility.isSupported(pluginId: "screensaver-inhibit", remote: RemoteCapabilities(incoming: [], outgoing: [], known: true)))
        XCTAssertFalse(PluginCompatibility.isSupported(pluginId: "inputsharing", remote: RemoteCapabilities(
            incoming: ["kdeconnect.mousepad.request"], outgoing: ["kdeconnect.mousepad.request"], known: true
        )), "input sharing must not be inferred from mousepad.request overlap")
        XCTAssertTrue(PluginCompatibility.isSupported(pluginId: "inputsharing", remote: RemoteCapabilities(
            incoming: [], outgoing: ["kdeconnect.shareinputdevices"], known: true
        )))
        XCTAssertFalse(PluginCompatibility.isSupported(pluginId: "sendnotifications", remote: RemoteCapabilities(
            incoming: ["kdeconnect.ping"], outgoing: ["kdeconnect.notification"], known: true
        )))
        XCTAssertTrue(PluginCompatibility.isSupported(pluginId: "sendnotifications", remote: RemoteCapabilities(
            incoming: ["kdeconnect.notification"], outgoing: [], known: true
        )))
        XCTAssertFalse(PluginCompatibility.isSupported(pluginId: "remotesystemvolume", remote: RemoteCapabilities(
            incoming: ["kdeconnect.ping"], outgoing: ["kdeconnect.ping"], known: true
        )))
        XCTAssertTrue(PluginCompatibility.isSupported(pluginId: "remotesystemvolume", remote: android))
        XCTAssertFalse(PluginCompatibility.isSupported(pluginId: "presenter", remote: RemoteCapabilities(
            incoming: ["kdeconnect.presenter"], outgoing: [], known: true
        )))
        XCTAssertFalse(PluginCompatibility.isSupported(pluginId: "mousepad", remote: RemoteCapabilities(
            incoming: ["kdeconnect.mousepad.request"], outgoing: [], known: true
        )))

        let manifest = PluginManifests.manifest(for: "inputsharing")
        XCTAssertNotNil(manifest)
        if let manifest {
            XCTAssertFalse(PluginCompatibility.isSupported(manifest: manifest, remote: android))
        }
    }

    @MainActor
    func testDeviceCapabilityGatingAndPersistenceAcrossRelaunch() {
        let id = "capability-device-\(UUID().uuidString)"
        XCTAssertNil(Config.shared.remoteCapabilities(for: id))

        let device = Device(id: id, name: "Capability Phone")
        XCTAssertFalse(device.capabilitiesKnown)
        XCTAssertTrue(device.isPluginSupported("inputsharing"), "Unknown capabilities must not gray out features")
        XCTAssertTrue(device.isPluginSupported("presenter"))

        let android = RemoteCapabilities(
            incoming: ["kdeconnect.mousepad.request", "kdeconnect.runcommand"],
            outgoing: ["kdeconnect.presenter", "kdeconnect.runcommand.request", "kdeconnect.mousepad.request"],
            known: true
        )
        XCTAssertTrue(device.applyRemoteCapabilities(android, persist: true))
        XCTAssertTrue(device.capabilitiesKnown)
        XCTAssertEqual(device.remoteCapabilities, android)
        XCTAssertFalse(device.isPluginSupported("inputsharing"))
        XCTAssertTrue(device.isPluginSupported("presenter"))
        XCTAssertTrue(device.isPluginSupported("mousepad"))
        XCTAssertTrue(device.isPluginSupported("runcommand"))
        XCTAssertFalse(device.unsupportedFeatureMessage.isEmpty)
        XCTAssertEqual(Config.shared.remoteCapabilities(for: id), android)

        // Persisted capabilities load on a paired Device after relaunch.
        XCTAssertTrue(Config.shared.savePairedDevice(id: id, certData: Data([0x30, 0x00])))
        defer { Config.shared.removePairedDevice(id: id) }
        let reloaded = Device(id: id, name: "Capability Phone")
        XCTAssertTrue(reloaded.capabilitiesKnown)
        XCTAssertEqual(reloaded.remoteCapabilities, android)
        XCTAssertFalse(reloaded.isPluginSupported("inputsharing"))

        // Unknown capabilities are ignored and typed payloads do not break gating.
        XCTAssertFalse(device.applyRemoteCapabilities(.unknown))
        XCTAssertEqual(device.remoteCapabilities, android)

        Config.shared.removePairedDevice(id: id)
        XCTAssertNil(Config.shared.remoteCapabilities(for: id))
    }

}
