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
}
