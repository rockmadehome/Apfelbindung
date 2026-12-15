import Foundation

// Logic regression harness for the Tailscale recovery bug slice.
// Compiled with swiftc alongside the pure logic types — no XCTest target needed.
//
//   Tools/LogicTests/run.sh
// or manually:
//   swiftc -o /tmp/apfelbindung-logic-tests \
//     Apfelbindung/Core/DirectConnectTracker.swift \
//     Apfelbindung/Core/ReconnectPolicy.swift \
//     Apfelbindung/Core/KeepAliveProfile.swift \
//     Apfelbindung/Core/ConnectionPacket.swift \
//     -D APFELBINDUNG_LOGIC_TESTS \
//     Apfelbindung/Core/PluginManifest.swift \
//     Apfelbindung/Core/PairingPolicy.swift \
//     Apfelbindung/Core/PayloadTransfer.swift \
//     Apfelbindung/Core/SMSStore.swift \
//     Tools/LogicTests/main.swift
//   /tmp/apfelbindung-logic-tests

private var failures = 0
private var checks = 0

private func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
    checks += 1
    if condition {
        print("PASS  \(name)")
    } else {
        failures += 1
        let extra = detail()
        print("FAIL  \(name)\(extra.isEmpty ? "" : " — \(extra)")")
    }
}

private func checkEqual<T: Equatable>(_ name: String, _ actual: T, _ expected: T) {
    check(name, actual == expected, "expected \(expected), got \(actual)")
}

// MARK: - T1 (A1): a stale identity timeout must not touch the new attempt

private func testStaleAttemptTimeout() {
    print("\nT1 — stale direct-connect timeout (A1)")
    let tracker = DirectConnectTracker()
    let attemptA = tracker.begin(host: "100.104.247.78", port: 1716)
    checkEqual("T1 begin A → connecting", tracker.status, .connecting(host: "100.104.247.78"))

    // A times out at TCP level and is reported failed; a new attempt B starts.
    _ = tracker.markFailed(attemptA)
    let attemptB = tracker.begin(host: "100.104.247.78", port: 1716)
    checkEqual("T1 begin B → connecting", tracker.status, .connecting(host: "100.104.247.78"))

    // A's 15s identity timeout now fires in the middle of B's handshake.
    let cleanup = tracker.cleanupTimeout(attemptA)
    checkEqual("T1 stale timeout is ignored", cleanup, .ignore)
    check("T1 attempt B is still current", tracker.isCurrent(attemptB))
    check("T1 attempt B is still connecting", tracker.isConnecting(host: "100.104.247.78"))
    checkEqual("T1 status still reports B connecting", tracker.status, .connecting(host: "100.104.247.78"))

    // A newer attempt supersedes A while A is still handshaking; A's identity timeout
    // must not remove B's slot nor change the published state either.
    let superseded = DirectConnectTracker()
    let first = superseded.begin(host: "100.104.247.80", port: 1716)
    let second = superseded.begin(host: "100.104.247.80", port: 1716)
    checkEqual("T1 timeout of a superseded in-flight attempt is ignored", superseded.cleanupTimeout(first), .ignore)
    check("T1 the newer in-flight attempt is still current", superseded.isCurrent(second))
    checkEqual("T1 status still reports the newer attempt", superseded.status, .connecting(host: "100.104.247.80"))
}

// MARK: - T2 (A2): only real TLS failures escalate the reconnect backoff

private func testReconnectBackoff() {
    print("\nT2 — reconnect backoff (A2)")
    var policy = ReconnectPolicy()
    checkEqual("T2 fresh interval is 20s", policy.interval, 20)

    // Tailscale/TCP timeouts are transport failures, not handshake failures.
    policy.recordTransportFailure()
    checkEqual("T2 one transport failure → 20s", policy.interval, 20)
    policy.recordTransportFailure()
    checkEqual("T2 two transport failures → 20s", policy.interval, 20)
    policy.recordTransportFailure()
    checkEqual("T2 three transport failures → 20s", policy.interval, 20)

    // Real TLS failures escalate with the existing schedule (20s, 40s, 80s, …).
    // The first failure keeps the 20s base because the deployed formula is
    // `20 * 2^(failures-1)`; the plan's "40, 80, …" is the sequence from the second.
    policy.recordTLSFailure()
    checkEqual("T2 first TLS failure → 20s (existing schedule)", policy.interval, 20)
    policy.recordTLSFailure()
    checkEqual("T2 second TLS failure → 40s", policy.interval, 40)
    policy.recordTLSFailure()
    checkEqual("T2 third TLS failure → 80s", policy.interval, 80)
    policy.recordTLSFailure()
    checkEqual("T2 fourth TLS failure → 160s", policy.interval, 160)
    policy.recordTLSFailure()
    checkEqual("T2 fifth TLS failure → 300s", policy.interval, 300)
    policy.recordTLSFailure()
    checkEqual("T2 interval stays capped at 300s", policy.interval, 300)

    // A transport failure must not lower or raise an accumulated TLS backoff.
    policy.recordTransportFailure()
    checkEqual("T2 transport failure keeps the TLS backoff", policy.interval, 300)

    policy.reset()
    checkEqual("T2 reset → 20s", policy.interval, 20)
    checkEqual("T2 reset clears TLS failures", policy.tlsFailures, 0)
    checkEqual("T2 reset clears transport failures", policy.transportFailures, 0)
}

// MARK: - T3 (A4): direct dial uses the TCP port learned from discovery

private func testDirectConnectPort() {
    print("\nT3 — direct-connect port resolution (A4)")
    checkEqual("T3 learned 1717 is used", DirectConnectPort.resolve(learnedPort: UInt16(1717)), 1717)
    checkEqual("T3 learned 1764 (max) is used", DirectConnectPort.resolve(learnedPort: UInt16(1764)), 1764)
    checkEqual("T3 learned 0 falls back to 1716", DirectConnectPort.resolve(learnedPort: UInt16(0)), 1716)
    checkEqual("T3 learned 1715 falls back to 1716", DirectConnectPort.resolve(learnedPort: UInt16(1715)), 1716)
    checkEqual("T3 learned 1765 falls back to 1716", DirectConnectPort.resolve(learnedPort: UInt16(1765)), 1716)
    checkEqual("T3 negative learned port falls back to 1716", DirectConnectPort.resolve(learnedPort: -1), 1716)
    checkEqual("T3 out-of-range Int falls back to 1716", DirectConnectPort.resolve(learnedPort: 70_000), 1716)
}

// MARK: - T4 (A7): keepalive profile depends on the route

private func testKeepAliveProfile() {
    print("\nT4 — keepalive profile (A7)")
    let tailscale = KeepAliveProfile.forHost("100.104.247.78")
    checkEqual("T4 tailnet idle is 60s", tailscale.idle, 60)
    checkEqual("T4 tailnet interval is 15s", tailscale.interval, 15)
    checkEqual("T4 tailnet probe count is 4", tailscale.count, 4)

    let lan = KeepAliveProfile.forHost("192.168.8.244")
    checkEqual("T4 LAN idle is 30s", lan.idle, 30)
    checkEqual("T4 LAN interval is 10s", lan.interval, 10)
    checkEqual("T4 LAN probe count is 3", lan.count, 3)

    check("T4 100.x is detected as tailnet", KeepAliveProfile.isTailscaleHost("100.64.0.1"))
    check("T4 192.168.x is not tailnet", !KeepAliveProfile.isTailscaleHost("192.168.8.244"))
}

// MARK: - T5 (A6): published state transitions

private func testDirectConnectStatus() {
    print("\nT5 — direct-connect status (A6)")
    let tracker = DirectConnectTracker()
    checkEqual("T5 initial state is idle", tracker.status, .idle)

    let attemptA = tracker.begin(host: "100.64.0.2", port: 1716)
    checkEqual("T5 begin → connecting", tracker.status, .connecting(host: "100.64.0.2"))
    _ = tracker.markConnected(attemptA, deviceName: "Pixel")
    checkEqual("T5 connected carries the device name", tracker.status, .connected(host: "100.64.0.2", deviceName: "Pixel"))

    let attemptB = tracker.begin(host: "100.64.0.2", port: 1716)
    checkEqual("T5 new attempt → connecting", tracker.status, .connecting(host: "100.64.0.2"))
    _ = tracker.markFailed(attemptA)
    checkEqual("T5 stale failure does not overwrite the current state", tracker.status, .connecting(host: "100.64.0.2"))
    _ = tracker.markFailed(attemptB)
    checkEqual("T5 current failure → failed", tracker.status, .failed(host: "100.64.0.2"))

    let attemptC = tracker.begin(host: "192.168.1.9", port: 1716)
    checkEqual("T5 timeout cleanup → disconnect", tracker.cleanupTimeout(attemptC), .disconnect)
    checkEqual("T5 timeout cleanup → failed", tracker.status, .failed(host: "192.168.1.9"))
    checkEqual("T5 a second timeout on the same attempt is ignored", tracker.cleanupTimeout(attemptC), .ignore)

    // A background tailnet probe the user never triggered must not publish Connecting,
    // must not paint the manual panel red, and must not erase a previous state.
    let silent = DirectConnectTracker()
    let probe = silent.begin(host: "100.64.0.9", port: 1716, announcesFailure: false)
    checkEqual("T5 silent probe does not publish connecting", silent.status, .idle)
    _ = silent.markFailed(probe)
    checkEqual("T5 failed silent probe keeps idle", silent.status, .idle)

    // A probe that actually connects may publish Connected...
    let silentConnected = DirectConnectTracker()
    let connectProbe = silentConnected.begin(host: "100.64.0.10", port: 1716, announcesFailure: false)
    checkEqual("T5 silent probe begin keeps idle", silentConnected.status, .idle)
    _ = silentConnected.markConnected(connectProbe, deviceName: "Pixel")
    checkEqual("T5 silent probe that connects → connected", silentConnected.status, .connected(host: "100.64.0.10", deviceName: "Pixel"))
    // ...and its later drop is a real failure.
    _ = silentConnected.markFailed(connectProbe)
    checkEqual("T5 a dropped live probe still reports failure", silentConnected.status, .failed(host: "100.64.0.10"))

    // A silent probe must never erase an existing Failed state.
    let preserveFailed = DirectConnectTracker()
    let manualFailure = preserveFailed.begin(host: "100.64.0.11", port: 1716)
    _ = preserveFailed.markFailed(manualFailure)
    checkEqual("T5 manual failure → failed", preserveFailed.status, .failed(host: "100.64.0.11"))
    let lateProbe = preserveFailed.begin(host: "100.64.0.11", port: 1716, announcesFailure: false)
    checkEqual("T5 silent probe keeps the previous failure", preserveFailed.status, .failed(host: "100.64.0.11"))
    _ = preserveFailed.markFailed(lateProbe)
    checkEqual("T5 silent probe failure does not erase failed", preserveFailed.status, .failed(host: "100.64.0.11"))

    // A silent probe must never erase an existing Connected state.
    let preserveConnected = DirectConnectTracker()
    let liveAttempt = preserveConnected.begin(host: "100.64.0.12", port: 1716)
    _ = preserveConnected.markConnected(liveAttempt, deviceName: "Pixel")
    let overlappingProbe = preserveConnected.begin(host: "100.64.0.12", port: 1716, announcesFailure: false)
    checkEqual("T5 silent probe keeps the previous connection", preserveConnected.status, .connected(host: "100.64.0.12", deviceName: "Pixel"))
    _ = preserveConnected.markFailed(overlappingProbe)
    checkEqual("T5 silent probe failure keeps connected", preserveConnected.status, .connected(host: "100.64.0.12", deviceName: "Pixel"))

    // Promotion: a click while a probe is in flight must never be silenced.
    let promotion = DirectConnectTracker()
    let promotedProbe = promotion.begin(host: "100.64.0.13", port: 1716, announcesFailure: false)
    checkEqual("T5 probe in flight keeps idle", promotion.status, .idle)
    check("T5 promotion succeeds", promotion.promoteCurrent(host: "100.64.0.13"))
    checkEqual("T5 promoted probe → connecting", promotion.status, .connecting(host: "100.64.0.13"))
    // The closure still holds the pre-promotion copy (announcesFailure == false);
    // the tracker must read the stored, promoted flag.
    _ = promotion.markFailed(promotedProbe)
    checkEqual("T5 promoted probe failure → failed", promotion.status, .failed(host: "100.64.0.13"))

    // Promotion + identity timeout must also report failure.
    let promotedTimeout = DirectConnectTracker()
    let timeoutProbe = promotedTimeout.begin(host: "100.64.0.14", port: 1716, announcesFailure: false)
    _ = promotedTimeout.promoteCurrent(host: "100.64.0.14")
    checkEqual("T5 promoted timeout → disconnect", promotedTimeout.cleanupTimeout(timeoutProbe), .disconnect)
    checkEqual("T5 promoted timeout → failed", promotedTimeout.status, .failed(host: "100.64.0.14"))

    // Promotion with nothing in flight is a no-op and must not fake a Connecting state.
    let empty = DirectConnectTracker()
    check("T5 promotion without an attempt fails", !empty.promoteCurrent(host: "100.64.0.15"))
    checkEqual("T5 promotion without an attempt keeps idle", empty.status, .idle)

    // A live link finalized through discovery/outgoing must clear a previous Failed for
    // the configured host without erasing a direct attempt's failure bookkeeping.
    let recovered = DirectConnectTracker()
    let failedProbe = recovered.begin(host: "100.64.0.17", port: 1716)
    _ = recovered.markFailed(failedProbe)
    checkEqual("T5 failure before the live link", recovered.status, .failed(host: "100.64.0.17"))
    recovered.noteConnected(host: "100.64.0.17", deviceName: "Pixel")
    checkEqual("T5 noteConnected clears Failed", recovered.status, .connected(host: "100.64.0.17", deviceName: "Pixel"))

    let liveLink = DirectConnectTracker()
    let failedTailnet = liveLink.begin(host: "100.64.0.18", port: 1716)
    _ = liveLink.markFailed(failedTailnet)
    liveLink.publishConnected(host: "192.168.8.1", deviceName: "Pixel")
    checkEqual("T5 a live link on another route replaces Failed", liveLink.status, .connected(host: "192.168.8.1", deviceName: "Pixel"))

    let tracked = DirectConnectTracker()
    let trackedAttempt = tracked.begin(host: "100.64.0.19", port: 1716)
    tracked.publishConnected(host: "100.64.0.19", deviceName: "Pixel")
    _ = tracked.markFailed(trackedAttempt)
    checkEqual("T5 publishConnected keeps the attempt failure reporting", tracked.status, .failed(host: "100.64.0.19"))

    let cleared = DirectConnectTracker()
    let lastLink = cleared.begin(host: "100.64.0.20", port: 1716)
    cleared.publishConnected(host: "100.64.0.20", deviceName: "Pixel")
    _ = lastLink
    cleared.clearStatus(host: "100.64.0.20")
    checkEqual("T5 last connection drop clears to idle", cleared.status, .idle)

    // A connected attempt is not "in flight": a click must not demote it to Connecting.
    let alreadyConnected = DirectConnectTracker()
    let connectedAttempt = alreadyConnected.begin(host: "100.64.0.16", port: 1716)
    _ = alreadyConnected.markConnected(connectedAttempt, deviceName: "Pixel")
    check("T5 connected attempt cannot be promoted", !alreadyConnected.promoteCurrent(host: "100.64.0.16"))
    checkEqual("T5 connected state survives a click", alreadyConnected.status, .connected(host: "100.64.0.16", deviceName: "Pixel"))
}

// MARK: - T6 (US-24): v8 pre-TLS connection packet

private func testConnectionPacket() {
    print("\nT6 — v8 pre-TLS connection packet (US-24)")
    let packet = ConnectionPacket(targetDeviceId: "peer-device-id")
    let encoded = packet.encode()
    let encodedString = String(data: encoded, encoding: .utf8)
    checkEqual(
        "T6 encode produces the newline-terminated connection packet",
        encodedString,
        "{\"targetDeviceId\":\"peer-device-id\",\"targetProtocolVersion\":8}\n"
    )
    checkEqual("T6 encode/parse round-trip", ConnectionPacket.parse(line: encoded), .connection(packet))
    checkEqual(
        "T6 parse accepts a line without trailing newline",
        ConnectionPacket.parse(line: Data(encoded.dropLast())),
        .connection(packet)
    )

    let identityWithTargets = #"{"id":0,"type":"kdeconnect.identity","body":{"deviceId":"local","protocolVersion":8,"targetDeviceId":"peer-device-id","targetProtocolVersion":8}}"#
    checkEqual(
        "T6 parse reads target fields from an identity body",
        ConnectionPacket.parse(line: Data(identityWithTargets.utf8)),
        .connection(packet)
    )

    checkEqual("T6 matching target and version validates", packet.validate(expectedTargetDeviceId: "peer-device-id"), .valid)
    checkEqual("T6 wrong target is rejected", packet.validate(expectedTargetDeviceId: "other-device"), .wrongTarget)
    let oldVersion = ConnectionPacket(targetDeviceId: "peer-device-id", targetProtocolVersion: 7)
    checkEqual(
        "T6 unsupported protocol version is rejected",
        oldVersion.validate(expectedTargetDeviceId: "peer-device-id"),
        .unsupportedVersion(7)
    )

    checkEqual("T6 malformed JSON is rejected", ConnectionPacket.parse(line: Data("{not-json".utf8)), .malformed)
    checkEqual(
        "T6 malformed target field type is rejected",
        ConnectionPacket.parse(line: Data(#"{"targetDeviceId":123,"targetProtocolVersion":8}"#.utf8)),
        .malformed
    )
    checkEqual(
        "T6 boolean version is rejected",
        ConnectionPacket.parse(line: Data(#"{"targetDeviceId":"peer-device-id","targetProtocolVersion":true}"#.utf8)),
        .malformed
    )
    checkEqual("T6 empty line is rejected", ConnectionPacket.parse(line: Data()), .malformed)

    let legacyIdentity = #"{"id":0,"type":"kdeconnect.identity","body":{"deviceId":"legacy"}}"#
    checkEqual(
        "T6 legacy identity omitting target fields is tolerated",
        ConnectionPacket.parse(line: Data(legacyIdentity.utf8)),
        .omitted
    )

    let oversized = Data(repeating: 0x20, count: ConnectionPacket.maxLineBytes + 1)
    checkEqual("T6 oversized line is rejected", ConnectionPacket.parse(line: oversized), .oversized)
    checkEqual(
        "T6 line at the size limit is not rejected as oversized",
        ConnectionPacket.parse(line: Data(repeating: 0x20, count: ConnectionPacket.maxLineBytes)),
        .malformed
    )

    let identityLine = #"{"id":1,"type":"kdeconnect.identity","body":{"deviceId":"local","deviceName":"Mac"}}"#
    let attached = ConnectionPacket.attaching(to: Data(identityLine.utf8), targetDeviceId: "peer-device-id")
    check("T6 attaching target fields produces a line", attached != nil)
    if let attached {
        checkEqual(
            "T6 attached identity line parses as a connection packet",
            ConnectionPacket.parse(line: attached),
            .connection(packet)
        )
        let attachedText = String(data: attached, encoding: .utf8) ?? ""
        check("T6 attached line keeps identity fields", attachedText.contains("\"deviceName\":\"Mac\""))
        check("T6 attached line is newline-terminated", attached.last == 0x0A)
    }
    check(
        "T6 attaching target fields rejects input without a body",
        ConnectionPacket.attaching(to: Data("{}".utf8), targetDeviceId: "peer-device-id") == nil
    )
    check(
        "T6 attaching target fields rejects an empty target",
        ConnectionPacket.attaching(to: Data(identityLine.utf8), targetDeviceId: "") == nil
    )
}

// MARK: - T7 (US-25): plugin manifest invariants

private func testPluginManifests() {
    print("\nT7 — plugin manifests and capability derivation (US-25)")
    let manifests = PluginManifests.all
    let expectedIds: Set<String> = [
        "ping", "battery", "notification", "telephony",
        "clipboard", "findmyphone", "share", "sms", "contacts",
        "lockdevice", "connectivity-report", "runcommand",
        "mpriscontrol", "mprisremote", "systemvolume", "remotesystemvolume",
        "screensaver-inhibit", "mousepad", "remotekeyboard", "presenter",
        "digitizer", "inputsharing", "sftp", "sendnotifications"
    ]
    checkEqual("T7 all implemented plugins are declared", Set(manifests.map { $0.id }), expectedIds)
    checkEqual("T7 plugin ids are unique", manifests.count, Set(manifests.map { $0.id }).count)
    check(
        "T7 manifest invariants pass",
        PluginManifests.validate().isEmpty,
        "issues: \(PluginManifests.validate())"
    )

    let expectedIncoming = [
        "kdeconnect.ping",
        "kdeconnect.battery",
        "kdeconnect.notification",
        "kdeconnect.telephony",
        "kdeconnect.clipboard",
        "kdeconnect.clipboard.connect",
        "kdeconnect.clipboard.file",
        "kdeconnect.findmyphone.request",
        "kdeconnect.share.request",
        "kdeconnect.sms.messages",
        "kdeconnect.sms.attachment_file",
        "kdeconnect.contacts.request_all_uids_timestamps",
        "kdeconnect.contacts.request_vcards_by_uid",
        "kdeconnect.lock",
        "kdeconnect.connectivity_report",
        "kdeconnect.runcommand.request",
        "kdeconnect.mpris.request",
        "kdeconnect.mpris",
        "kdeconnect.systemvolume.request",
        "kdeconnect.systemvolume",
        "kdeconnect.mousepad.request",
        "kdeconnect.remotekeyboard",
        "kdeconnect.keyboardstate",
        "kdeconnect.mousepad.keyboardstate",
        "kdeconnect.presenter",
        "kdeconnect.digitizer",
        "kdeconnect.digitizer.session",
        "kdeconnect.shareinputdevices",
        "kdeconnect.shareinputdevices.request",
        "kdeconnect.sftp.request",
        "kdeconnect.sftp",
        "kdeconnect.pair"
    ]
    let expectedOutgoing = [
        "kdeconnect.ping",
        "kdeconnect.battery.request",
        "kdeconnect.notification.request",
        "kdeconnect.notification.reply",
        "kdeconnect.notification.action",
        "kdeconnect.telephony.request_mute",
        "kdeconnect.clipboard",
        "kdeconnect.clipboard.connect",
        "kdeconnect.clipboard.file",
        "kdeconnect.findmyphone.request",
        "kdeconnect.share.request",
        "kdeconnect.sms.request",
        "kdeconnect.sms.request_conversations",
        "kdeconnect.sms.request_conversation",
        "kdeconnect.sms.request_attachment",
        "kdeconnect.contacts.response_uids_timestamps",
        "kdeconnect.contacts.response_vcards",
        "kdeconnect.lock.request",
        "kdeconnect.connectivity_report.request",
        "kdeconnect.runcommand",
        "kdeconnect.runcommand.output",
        "kdeconnect.mpris",
        "kdeconnect.mpris.request",
        "kdeconnect.systemvolume",
        "kdeconnect.systemvolume.request",
        "kdeconnect.mousepad.request",
        "kdeconnect.shareinputdevices.request",
        "kdeconnect.sftp.request",
        "kdeconnect.notification",
        "kdeconnect.pair"
    ]
    let derivedIncoming = PluginManifests.derivedIncomingCapabilities()
    let derivedOutgoing = PluginManifests.derivedOutgoingCapabilities()
    checkEqual("T7 derived incoming capabilities preserve implemented packets", derivedIncoming, expectedIncoming)
    checkEqual("T7 derived outgoing capabilities preserve implemented packets", derivedOutgoing, expectedOutgoing)
    checkEqual(
        "T7 incoming capabilities are derived from manifests plus core",
        derivedIncoming,
        uniqueInOrder(manifests.flatMap { $0.incomingCapabilities } + PluginManifests.coreIncomingCapabilities)
    )
    checkEqual(
        "T7 outgoing capabilities are derived from manifests plus core",
        derivedOutgoing,
        uniqueInOrder(manifests.flatMap { $0.outgoingCapabilities } + PluginManifests.coreOutgoingCapabilities)
    )
    checkEqual(
        "T7 core pair capability is declared once for incoming",
        derivedIncoming.filter { $0 == "kdeconnect.pair" }.count,
        1
    )
    checkEqual(
        "T7 core pair capability is declared once for outgoing",
        derivedOutgoing.filter { $0 == "kdeconnect.pair" }.count,
        1
    )
    check(
        "T7 plugins do not redeclare the core pair capability",
        !manifests.contains {
            $0.incomingCapabilities.contains("kdeconnect.pair")
                || $0.outgoingCapabilities.contains("kdeconnect.pair")
        }
    )

    let clipboardManifest = manifests.first { $0.id == "clipboard" }
    check(
        "T7 clipboard declares clipboard.file in both directions",
        clipboardManifest?.incomingCapabilities.contains("kdeconnect.clipboard.file") == true
            && clipboardManifest?.outgoingCapabilities.contains("kdeconnect.clipboard.file") == true
    )
    let smsManifest = manifests.first { $0.id == "sms" }
    check(
        "T7 sms declares attachment file and request capabilities",
        smsManifest?.incomingCapabilities.contains("kdeconnect.sms.attachment_file") == true
            && smsManifest?.outgoingCapabilities.contains("kdeconnect.sms.request_attachment") == true
    )

    let expectedDefaults: Set<String> = [
        "ping", "battery", "notification", "telephony", "clipboard", "findmyphone", "share",
        "contacts", "lockdevice", "connectivity-report", "runcommand",
        "mpriscontrol", "mprisremote", "systemvolume", "remotesystemvolume",
        "screensaver-inhibit", "mousepad", "remotekeyboard", "presenter",
        "digitizer", "inputsharing", "sftp"
    ]
    checkEqual("T7 default enabled plugins preserve existing defaults", PluginManifests.defaultEnabledPluginIds, expectedDefaults)
    checkEqual("T7 SMS remains opt-in by default", manifests.first { $0.id == "sms" }?.defaultEnabled, false)
    let contactsManifest = manifests.first { $0.id == "contacts" }
    checkEqual("T7 contacts is default enabled", contactsManifest?.defaultEnabled, true)
    checkEqual(
        "T7 contacts declares only request capabilities incoming",
        contactsManifest?.incomingCapabilities,
        [
            "kdeconnect.contacts.request_all_uids_timestamps",
            "kdeconnect.contacts.request_vcards_by_uid"
        ]
    )
    checkEqual(
        "T7 contacts declares only response capabilities outgoing",
        contactsManifest?.outgoingCapabilities,
        [
            "kdeconnect.contacts.response_uids_timestamps",
            "kdeconnect.contacts.response_vcards"
        ]
    )

    let findManifest = manifests.first { $0.id == "findmyphone" }
    checkEqual(
        "T7 findmyphone keeps a single combined request capability pair",
        findManifest?.incomingCapabilities,
        ["kdeconnect.findmyphone.request"]
    )
    checkEqual(
        "T7 findmyphone outgoing request capability preserved",
        findManifest?.outgoingCapabilities,
        ["kdeconnect.findmyphone.request"]
    )
    checkEqual("T7 findmyphone stays default enabled", findManifest?.defaultEnabled, true)

    let lockManifest = manifests.first { $0.id == "lockdevice" }
    checkEqual("T7 lockdevice is default enabled", lockManifest?.defaultEnabled, true)
    checkEqual("T7 lockdevice incoming capability is exact", lockManifest?.incomingCapabilities, ["kdeconnect.lock"])
    checkEqual(
        "T7 lockdevice outgoing capability is exact",
        lockManifest?.outgoingCapabilities,
        ["kdeconnect.lock.request"]
    )
    let connectivityManifest = manifests.first { $0.id == "connectivity-report" }
    checkEqual("T7 connectivity-report is default enabled", connectivityManifest?.defaultEnabled, true)
    checkEqual(
        "T7 connectivity-report incoming capability is exact",
        connectivityManifest?.incomingCapabilities,
        ["kdeconnect.connectivity_report"]
    )
    checkEqual(
        "T7 connectivity-report outgoing request capability is exact",
        connectivityManifest?.outgoingCapabilities,
        ["kdeconnect.connectivity_report.request"]
    )

    let runCommandManifest = manifests.first { $0.id == "runcommand" }
    checkEqual("T7 runcommand is default enabled", runCommandManifest?.defaultEnabled, true)
    checkEqual(
        "T7 runcommand incoming capability is exact request",
        runCommandManifest?.incomingCapabilities,
        ["kdeconnect.runcommand.request"]
    )
    checkEqual(
        "T7 runcommand outgoing capabilities are exact list and output",
        runCommandManifest?.outgoingCapabilities,
        ["kdeconnect.runcommand", "kdeconnect.runcommand.output"]
    )
    check(
        "T7 runcommand manifest declares no extra capabilities",
        (runCommandManifest?.incomingCapabilities.count ?? 0) == 1
            && (runCommandManifest?.outgoingCapabilities.count ?? 0) == 2
    )

    let mprisControlManifest = manifests.first { $0.id == "mpriscontrol" }
    checkEqual("T7 mpriscontrol is default enabled", mprisControlManifest?.defaultEnabled, true)
    checkEqual(
        "T7 mpriscontrol incoming capability is exact request",
        mprisControlManifest?.incomingCapabilities,
        ["kdeconnect.mpris.request"]
    )
    checkEqual(
        "T7 mpriscontrol outgoing capability is exact state",
        mprisControlManifest?.outgoingCapabilities,
        ["kdeconnect.mpris"]
    )
    let mprisRemoteManifest = manifests.first { $0.id == "mprisremote" }
    checkEqual("T7 mprisremote is default enabled", mprisRemoteManifest?.defaultEnabled, true)
    checkEqual(
        "T7 mprisremote incoming capability is exact state",
        mprisRemoteManifest?.incomingCapabilities,
        ["kdeconnect.mpris"]
    )
    checkEqual(
        "T7 mprisremote outgoing capability is exact request",
        mprisRemoteManifest?.outgoingCapabilities,
        ["kdeconnect.mpris.request"]
    )
    let systemVolumeManifest = manifests.first { $0.id == "systemvolume" }
    checkEqual("T7 systemvolume is default enabled", systemVolumeManifest?.defaultEnabled, true)
    checkEqual(
        "T7 systemvolume incoming capabilities are exact handlers",
        systemVolumeManifest?.incomingCapabilities,
        ["kdeconnect.systemvolume.request", "kdeconnect.systemvolume"]
    )
    checkEqual(
        "T7 systemvolume outgoing capabilities are exact senders",
        systemVolumeManifest?.outgoingCapabilities,
        ["kdeconnect.systemvolume", "kdeconnect.systemvolume.request"]
    )
    let remoteSystemVolumeManifest = manifests.first { $0.id == "remotesystemvolume" }
    checkEqual("T7 remotesystemvolume is default enabled", remoteSystemVolumeManifest?.defaultEnabled, true)
    checkEqual("T7 remotesystemvolume is reactive", remoteSystemVolumeManifest?.reactive, true)
    check(
        "T7 reactive remotesystemvolume declares no packet capabilities",
        remoteSystemVolumeManifest?.incomingCapabilities.isEmpty == true
            && remoteSystemVolumeManifest?.outgoingCapabilities.isEmpty == true
    )

    let screensaverManifest = manifests.first { $0.id == "screensaver-inhibit" }
    checkEqual("T7 screensaver-inhibit is default enabled", screensaverManifest?.defaultEnabled, true)
    checkEqual("T7 screensaver-inhibit is reactive", screensaverManifest?.reactive, true)
    check(
        "T7 reactive screensaver-inhibit declares no packet capabilities",
        screensaverManifest?.incomingCapabilities.isEmpty == true
            && screensaverManifest?.outgoingCapabilities.isEmpty == true
    )

    let mousepadManifest = manifests.first { $0.id == "mousepad" }
    checkEqual("T7 mousepad is default enabled", mousepadManifest?.defaultEnabled, true)
    checkEqual(
        "T7 mousepad incoming capability is exact",
        mousepadManifest?.incomingCapabilities,
        ["kdeconnect.mousepad.request"]
    )
    checkEqual("T7 mousepad has no outgoing capabilities", mousepadManifest?.outgoingCapabilities, [])
    checkEqual(
        "T7 mousepad handled types match its manifest",
        MousepadRequestParser.handledTypes,
        mousepadManifest?.incomingCapabilities
    )
    let remoteKeyboardManifest = manifests.first { $0.id == "remotekeyboard" }
    checkEqual("T7 remotekeyboard is default enabled", remoteKeyboardManifest?.defaultEnabled, true)
    checkEqual(
        "T7 remotekeyboard incoming capabilities are exact handlers",
        remoteKeyboardManifest?.incomingCapabilities,
        [
            "kdeconnect.remotekeyboard",
            "kdeconnect.keyboardstate",
            "kdeconnect.mousepad.keyboardstate"
        ]
    )
    checkEqual("T7 remotekeyboard has no outgoing capabilities", remoteKeyboardManifest?.outgoingCapabilities, [])
    checkEqual(
        "T7 remotekeyboard handled types match its manifest",
        RemoteKeyboardProtocol.handledTypes,
        remoteKeyboardManifest?.incomingCapabilities
    )
    let presenterManifest = manifests.first { $0.id == "presenter" }
    checkEqual("T7 presenter is default enabled", presenterManifest?.defaultEnabled, true)
    checkEqual(
        "T7 presenter incoming capability is exact",
        presenterManifest?.incomingCapabilities,
        ["kdeconnect.presenter"]
    )
    checkEqual("T7 presenter has no outgoing capabilities", presenterManifest?.outgoingCapabilities, [])
    checkEqual(
        "T7 presenter handled types match its manifest",
        PresenterProtocol.handledTypes,
        presenterManifest?.incomingCapabilities
    )
    let digitizerManifest = manifests.first { $0.id == "digitizer" }
    checkEqual("T7 digitizer is default enabled", digitizerManifest?.defaultEnabled, true)
    checkEqual(
        "T7 digitizer incoming capabilities are exact handlers",
        digitizerManifest?.incomingCapabilities,
        ["kdeconnect.digitizer", "kdeconnect.digitizer.session"]
    )
    checkEqual("T7 digitizer has no outgoing capabilities", digitizerManifest?.outgoingCapabilities, [])
    checkEqual(
        "T7 digitizer handled types match its manifest",
        DigitizerProtocol.handledTypes,
        digitizerManifest?.incomingCapabilities
    )
    let inputSharingManifest = manifests.first { $0.id == "inputsharing" }
    checkEqual("T7 inputsharing is default enabled", inputSharingManifest?.defaultEnabled, true)
    checkEqual(
        "T7 inputsharing incoming capabilities are exact handlers",
        inputSharingManifest?.incomingCapabilities,
        ["kdeconnect.shareinputdevices", "kdeconnect.shareinputdevices.request"]
    )
    checkEqual(
        "T7 inputsharing outgoing capabilities are exact senders",
        inputSharingManifest?.outgoingCapabilities,
        ["kdeconnect.mousepad.request", "kdeconnect.shareinputdevices.request"]
    )
    checkEqual(
        "T7 inputsharing handled types match its manifest",
        InputSharingProtocol.handledTypes,
        inputSharingManifest?.incomingCapabilities
    )
    checkEqual(
        "T7 inputsharing outgoing types match its manifest",
        InputSharingProtocol.outgoingTypes,
        inputSharingManifest?.outgoingCapabilities
    )
    let sftpManifest = manifests.first { $0.id == "sftp" }
    checkEqual("T7 sftp is default enabled", sftpManifest?.defaultEnabled, true)
    checkEqual(
        "T7 sftp incoming capabilities are exact handlers",
        sftpManifest?.incomingCapabilities,
        SFTPProtocol.handledTypes
    )
    checkEqual(
        "T7 sftp outgoing capabilities are exact senders",
        sftpManifest?.outgoingCapabilities,
        SFTPProtocol.outgoingTypes
    )
    checkEqual(
        "T7 sftp handled types match its manifest",
        SFTPProtocol.handledTypes,
        sftpManifest?.incomingCapabilities
    )
    checkEqual(
        "T7 sftp outgoing types match its manifest",
        SFTPProtocol.outgoingTypes,
        sftpManifest?.outgoingCapabilities
    )
    let sendNotificationsManifest = manifests.first { $0.id == "sendnotifications" }
    checkEqual("T7 sendnotifications is opt-in by default", sendNotificationsManifest?.defaultEnabled, false)
    checkEqual(
        "T7 sendnotifications declares no incoming capabilities",
        sendNotificationsManifest?.incomingCapabilities,
        []
    )
    checkEqual(
        "T7 sendnotifications outgoing capability is exact",
        sendNotificationsManifest?.outgoingCapabilities,
        ["kdeconnect.notification"]
    )
    checkEqual(
        "T7 sendnotifications outgoing types match its manifest",
        SendNotificationsProtocol.outgoingTypes,
        sendNotificationsManifest?.outgoingCapabilities
    )
    let outgoingTypesAcrossManifests = Set(manifests.flatMap { $0.outgoingCapabilities })
    check(
        "T7 inputsharing outgoing types are declared",
        outgoingTypesAcrossManifests.isSuperset(of: InputSharingProtocol.outgoingTypes)
    )
    let remoteInputHandledTypes = MousepadRequestParser.handledTypes
        + RemoteKeyboardProtocol.handledTypes
        + PresenterProtocol.handledTypes
        + DigitizerProtocol.handledTypes
        + InputSharingProtocol.handledTypes
    checkEqual(
        "T7 new remote-input handlers do not overlap",
        remoteInputHandledTypes.count,
        Set(remoteInputHandledTypes).count
    )

    let nonReactiveEmpty = PluginManifest(
        id: "capability-less",
        displayName: "Capability-less",
        description: "Should fail validation",
        iconName: "xmark"
    )
    check(
        "T7 non-reactive capability-less manifest fails validation",
        !PluginManifests.validate([nonReactiveEmpty]).isEmpty
    )
    let reactiveEmpty = PluginManifest(
        id: "reactive-only",
        displayName: "Reactive",
        description: "Reactive plugin without packets",
        iconName: "display",
        reactive: true
    )
    check(
        "T7 reactive capability-less manifest passes validation",
        PluginManifests.validate([reactiveEmpty]).isEmpty,
        "issues: \(PluginManifests.validate([reactiveEmpty]))"
    )

    for manifest in manifests {
        check(
            "T7 \(manifest.id) has display metadata",
            !manifest.displayName.isEmpty && !manifest.description.isEmpty && !manifest.iconName.isEmpty
        )
        if manifest.reactive {
            check(
                "T7 \(manifest.id) reactive plugin declares no packet capabilities",
                manifest.incomingCapabilities.isEmpty && manifest.outgoingCapabilities.isEmpty
            )
        } else {
            check(
                "T7 \(manifest.id) declares at least one capability",
                !manifest.incomingCapabilities.isEmpty || !manifest.outgoingCapabilities.isEmpty
            )
        }
        check(
            "T7 \(manifest.id) capabilities use the kdeconnect prefix",
            (manifest.incomingCapabilities + manifest.outgoingCapabilities).allSatisfy { $0.hasPrefix("kdeconnect.") }
        )
    }
}

private func uniqueInOrder(_ values: [String]) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for value in values where seen.insert(value).inserted {
        result.append(value)
    }
    return result
}

// MARK: - T8 (US-26/US-27): pairing timestamps, dialogs and re-confirmation

private func testPairingTimestampsAndDialogs() {
    print("\nT8 — pairing timestamp and dialog policy (US-26/US-27)")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let nowSec = Int(now.timeIntervalSince1970)

    var state = PairingState()
    checkEqual(
        "T8 fresh incoming request presents dialog",
        state.evaluateIncomingRequest(deviceId: "phone", isPaired: false, remoteTimestamp: nowSec - 10, now: now),
        .presentDialog(timestamp: nowSec - 10)
    )
    check("T8 incoming dialog is recorded as pending", state.isShowingIncomingDialog("phone"))
    checkEqual(
        "T8 cached verification timestamp is the peer request timestamp",
        state.cachedPairTimestamp(for: "phone"),
        nowSec - 10
    )
    checkEqual(
        "T8 duplicate incoming request is suppressed",
        state.evaluateIncomingRequest(deviceId: "phone", isPaired: false, remoteTimestamp: nowSec - 5, now: now),
        .ignoreDuplicateDialog
    )
    state.finishIncomingDialog(deviceId: "phone")
    check("T8 finishing dialog clears pending dialog", !state.isShowingIncomingDialog("phone"))
    check("T8 finishing dialog clears cached timestamp", state.cachedPairTimestamp(for: "phone") == nil)

    checkEqual(
        "T8 timestamp at -30min boundary is fresh",
        state.evaluateIncomingRequest(deviceId: "edge-past", isPaired: false, remoteTimestamp: nowSec - 1800, now: now),
        .presentDialog(timestamp: nowSec - 1800)
    )
    state.finishIncomingDialog(deviceId: "edge-past")
    checkEqual(
        "T8 timestamp at +30min boundary is fresh",
        state.evaluateIncomingRequest(deviceId: "edge-future", isPaired: false, remoteTimestamp: nowSec + 1800, now: now),
        .presentDialog(timestamp: nowSec + 1800)
    )
    state.finishIncomingDialog(deviceId: "edge-future")
    checkEqual(
        "T8 timestamp older than 30min is rejected as stale",
        state.evaluateIncomingRequest(deviceId: "stale", isPaired: false, remoteTimestamp: nowSec - 1801, now: now),
        .rejectStaleTimestamp(timestamp: nowSec - 1801)
    )
    check(
        "T8 stale request does not open a dialog",
        !state.isShowingIncomingDialog("stale")
    )
    checkEqual(
        "T8 timestamp more than 30min in the future is rejected as stale",
        state.evaluateIncomingRequest(deviceId: "future", isPaired: false, remoteTimestamp: nowSec + 1801, now: now),
        .rejectStaleTimestamp(timestamp: nowSec + 1801)
    )
    checkEqual(
        "T8 missing timestamp is rejected",
        state.evaluateIncomingRequest(deviceId: "missing", isPaired: false, remoteTimestamp: nil, now: now),
        .rejectMissingTimestamp
    )

    // Replayed timestamp after unpair must not re-open pairing.
    state.markPaired(deviceId: "replayed", timestamp: nowSec - 20, now: now)
    check("T8 completed pairing consumes its timestamp", state.isTimestampConsumed(deviceId: "replayed", timestamp: nowSec - 20))
    state.clearForUnpair(deviceId: "replayed")
    checkEqual(
        "T8 replayed pairing timestamp is rejected after unpair",
        state.evaluateIncomingRequest(
            deviceId: "replayed",
            isPaired: false,
            remoteTimestamp: nowSec - 20,
            now: now.addingTimeInterval(5)
        ),
        .rejectReplayedTimestamp(timestamp: nowSec - 20)
    )
    check("T8 replayed request shows no dialog", !state.isShowingIncomingDialog("replayed"))
    checkEqual(
        "T8 fresh timestamp after unpair presents dialog",
        state.evaluateIncomingRequest(
            deviceId: "replayed",
            isPaired: false,
            remoteTimestamp: nowSec - 5,
            now: now.addingTimeInterval(5)
        ),
        .presentDialog(timestamp: nowSec - 5)
    )

    // Already-paired silent re-confirmation: no dialog, no timestamp rejection.
    checkEqual(
        "T8 already-paired pair=true confirms silently without dialog",
        state.evaluateIncomingRequest(
            deviceId: "paired",
            isPaired: true,
            remoteTimestamp: nowSec - 20,
            now: now
        ),
        .confirmAlreadyPaired
    )
    check("T8 already-paired confirmation does not open a dialog", !state.isShowingIncomingDialog("paired"))

    // Outbound pending request validation.
    let pendingCert = Data([0x30, 0x82, 0x01, 0x02])
    let request = state.beginOutgoingRequest(
        deviceId: "pending",
        now: now,
        confirmedCertificate: pendingCert
    )
    checkEqual(
        "T8 pending outgoing timestamp is cached for verification key",
        state.cachedPairTimestamp(for: "pending"),
        request.timestamp
    )
    checkEqual(
        "T8 pending outgoing blocks incoming dialog",
        state.evaluateIncomingRequest(deviceId: "pending", isPaired: false, remoteTimestamp: nowSec, now: now),
        .ignorePendingOutgoing
    )
    checkEqual(
        "T8 pending acceptance with matching timestamp and cert is allowed",
        state.evaluateOutgoingAcceptance(
            deviceId: "pending",
            remoteTimestamp: request.timestamp,
            activeCertificate: pendingCert
        ),
        .accept(timestamp: request.timestamp)
    )
    checkEqual(
        "T8 pending acceptance with changed cert is rejected",
        state.evaluateOutgoingAcceptance(
            deviceId: "pending",
            remoteTimestamp: request.timestamp,
            activeCertificate: Data([0x30, 0x82, 0x09, 0x09])
        ),
        .rejectCertificateMismatch
    )
    checkEqual(
        "T8 pending acceptance with mismatched timestamp is rejected",
        state.evaluateOutgoingAcceptance(deviceId: "pending", remoteTimestamp: request.timestamp - 1),
        .rejectTimestampMismatch(expected: request.timestamp, received: request.timestamp - 1)
    )
    checkEqual(
        "T8 pending acceptance without timestamp is rejected",
        state.evaluateOutgoingAcceptance(deviceId: "pending", remoteTimestamp: nil),
        .rejectMissingTimestamp(expected: request.timestamp)
    )
    check(
        "T8 acceptance without pending request is ignored",
        state.evaluateOutgoingAcceptance(deviceId: "unknown", remoteTimestamp: nowSec) == nil
    )
    state.cancelPairing(deviceId: "pending")
    check("T8 cancel clears pending outgoing request", !state.hasPendingOutgoing("pending"))
    check("T8 cancel clears cached pending timestamp", state.cachedPairTimestamp(for: "pending") == nil)

    // Consumed timestamps can be re-hydrated (persistence across app restarts).
    var hydrated = PairingState()
    hydrated.importConsumedTimestamps(deviceId: "phone", timestamps: [nowSec - 20])
    checkEqual(
        "T8 hydrated consumed timestamp still rejects replay",
        hydrated.evaluateIncomingRequest(
            deviceId: "phone",
            isPaired: false,
            remoteTimestamp: nowSec - 20,
            now: now.addingTimeInterval(5)
        ),
        .rejectReplayedTimestamp(timestamp: nowSec - 20)
    )
}

// MARK: - T9 (US-26): pairing attempt tokens prevent stale timeout/retry mutation

private func testPairingAttemptTokens() {
    print("\nT9 — pairing attempt generation/token (US-26)")
    let t0 = Date(timeIntervalSince1970: 1_800_000_100)
    var state = PairingState()
    let first = state.beginOutgoingRequest(deviceId: "phone", now: t0)
    checkEqual("T9 first attempt timestamp is cached", state.pendingTimestamp(for: "phone"), first.timestamp)

    let second = state.beginOutgoingRequest(deviceId: "phone", now: t0.addingTimeInterval(1))
    check("T9 second attempt gets a new token", second.token != first.token)
    checkEqual("T9 second attempt timestamp is cached", state.pendingTimestamp(for: "phone"), second.timestamp)
    check("T9 old token no longer resolves for retry", state.pendingRequest(for: "phone", token: first.token) == nil)
    check(
        "T9 old token resolves to the current attempt only when matching",
        state.pendingRequest(for: "phone", token: second.token)?.timestamp == second.timestamp
    )
    check(
        "T9 old timeout cannot clear newer pending request",
        !state.timeoutOutgoingRequest(deviceId: "phone", token: first.token, now: t0.addingTimeInterval(30))
    )
    checkEqual(
        "T9 newer pending request survives old timeout",
        state.pendingTimestamp(for: "phone"),
        second.timestamp
    )
    check(
        "T9 current timeout clears its own request",
        state.timeoutOutgoingRequest(deviceId: "phone", token: second.token, now: t0.addingTimeInterval(30))
    )
    check("T9 current timeout clears pending request", !state.hasPendingOutgoing("phone"))
    check("T9 current timeout clears cached timestamp", state.cachedPairTimestamp(for: "phone") == nil)

    // A timeout firing after its attempt already timed out must not touch a new attempt.
    let old = state.beginOutgoingRequest(deviceId: "tablet", now: t0)
    check(
        "T9 first timeout clears its attempt",
        state.timeoutOutgoingRequest(deviceId: "tablet", token: old.token, now: t0.addingTimeInterval(30))
    )
    let new = state.beginOutgoingRequest(deviceId: "tablet", now: t0.addingTimeInterval(31))
    check(
        "T9 duplicate timeout from old token is ignored",
        !state.timeoutOutgoingRequest(deviceId: "tablet", token: old.token, now: t0.addingTimeInterval(32))
    )
    checkEqual(
        "T9 new attempt survives stale duplicate timeout",
        state.pendingTimestamp(for: "tablet"),
        new.timestamp
    )
    state.cancelPairing(deviceId: "tablet")
    check("T9 cancel clears pending attempt", !state.hasPendingOutgoing("tablet"))
    check("T9 cancel clears cached timestamp", state.cachedPairTimestamp(for: "tablet") == nil)
    check(
        "T9 timeout after cancel is ignored",
        !state.timeoutOutgoingRequest(deviceId: "tablet", token: new.token, now: t0.addingTimeInterval(40))
    )

    // Cancel + immediate retry in the same second must not reuse the old timestamp,
    // otherwise the previous attempt's acceptance could complete the new one.
    let cancelled = state.beginOutgoingRequest(deviceId: "camera", now: t0)
    state.cancelPairing(deviceId: "camera")
    let retried = state.beginOutgoingRequest(deviceId: "camera", now: t0)
    check("T9 new attempt after cancel uses a distinct timestamp", retried.timestamp != cancelled.timestamp)
    checkEqual(
        "T9 old acceptance timestamp does not match the new attempt",
        state.evaluateOutgoingAcceptance(deviceId: "camera", remoteTimestamp: cancelled.timestamp),
        .rejectTimestampMismatch(expected: retried.timestamp, received: cancelled.timestamp)
    )

    // A new attempt must not reuse a previously consumed timestamp.
    var reuse = PairingState()
    let pairedAt = Date(timeIntervalSince1970: 1_800_000_200)
    let consumedTs = 1_800_000_200
    reuse.markPaired(deviceId: "phone", timestamp: consumedTs, now: pairedAt)
    reuse.clearForUnpair(deviceId: "phone")
    let repaired = reuse.beginOutgoingRequest(deviceId: "phone", now: pairedAt, timestamp: consumedTs)
    check("T9 new request avoids reusing a consumed timestamp", repaired.timestamp != consumedTs)
}

// MARK: - T10 (US-26): pair=false/unpair policy

private func testUnpairPolicy() {
    print("\nT10 — pair=false/unpair policy (US-26)")
    let t0 = Date(timeIntervalSince1970: 1_800_000_300)
    var state = PairingState()
    checkEqual(
        "T10 unpair while not paired and not pending is ignored",
        state.evaluateUnpair(deviceId: "phone", isPaired: false, now: t0),
        .ignoreNotPaired
    )

    let pending = state.beginOutgoingRequest(deviceId: "phone", now: t0)
    checkEqual(
        "T10 pair=false while pending outgoing keeps pending behavior",
        state.evaluateUnpair(deviceId: "phone", isPaired: false, now: t0),
        .keepPendingOutgoing
    )
    check("T10 pending request remains active after pair=false", state.hasPendingOutgoing("phone"))
    checkEqual("T10 pending timestamp remains cached after pair=false", state.pendingTimestamp(for: "phone"), pending.timestamp)
    state.cancelPairing(deviceId: "phone")

    state.markPaired(deviceId: "watch", timestamp: Int(t0.timeIntervalSince1970), now: t0)
    checkEqual(
        "T10 pair=false inside 10s just-paired grace is ignored",
        state.evaluateUnpair(deviceId: "watch", isPaired: true, now: t0.addingTimeInterval(9.9)),
        .ignoreGracePeriod
    )
    checkEqual(
        "T10 pair=false at 10s boundary unpairs",
        state.evaluateUnpair(deviceId: "watch", isPaired: true, now: t0.addingTimeInterval(10)),
        .unpair
    )
    checkEqual(
        "T10 normal pair=false when paired unpairs",
        state.evaluateUnpair(deviceId: "watch", isPaired: true, now: t0.addingTimeInterval(60)),
        .unpair
    )
    checkEqual(
        "T10 paired device without grace marker unpairs",
        state.evaluateUnpair(deviceId: "legacy", isPaired: true, now: t0),
        .unpair
    )

    state.markPaired(deviceId: "tablet", timestamp: 1_800_000_310, now: t0)
    _ = state.beginOutgoingRequest(deviceId: "tablet", now: t0.addingTimeInterval(1))
    state.clearForUnpair(deviceId: "tablet")
    check("T10 clearForUnpair clears pending outgoing", !state.hasPendingOutgoing("tablet"))
    check("T10 clearForUnpair clears just-paired grace", state.recentlyPaired["tablet"] == nil)
    check("T10 clearForUnpair clears cached timestamp", state.cachedPairTimestamp(for: "tablet") == nil)
    check(
        "T10 clearForUnpair preserves consumed timestamp for replay protection",
        state.isTimestampConsumed(deviceId: "tablet", timestamp: 1_800_000_310)
    )
}

// MARK: - T11 (US-27): certificate pinning and unpair/repair

private func testConnectionSecurityPolicy() {
    print("\nT11 — certificate pinning and unpair/repair (US-27)")
    let certA = Data([0x01, 0x02, 0x03, 0x04])
    let certB = Data([0x05, 0x06, 0x07, 0x08])
    checkEqual(
        "T11 paired peer with pinned certificate is allowed",
        ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: certA, peerCertificate: certA),
        .allowPairedCertificatePinned
    )
    check(
        "T11 pinned decision authorizes paired session",
        ConnectionSecurityDecision.allowPairedCertificatePinned.authorizesPairedSession
    )
    let mismatch = ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: certA, peerCertificate: certB)
    checkEqual("T11 paired peer with mismatched certificate is rejected", mismatch, .rejectCertificateMismatch)
    check("T11 certificate mismatch is not allowed", !mismatch.isAllowed)
    let missingPeer = ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: certA, peerCertificate: nil)
    checkEqual("T11 paired peer without certificate is rejected", missingPeer, .rejectMissingPeerCertificate)
    check("T11 missing peer certificate is not allowed", !missingPeer.isAllowed)
    checkEqual(
        "T11 empty peer certificate is rejected as missing",
        ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: certA, peerCertificate: Data()),
        .rejectMissingPeerCertificate
    )
    checkEqual(
        "T11 paired device without stored certificate is rejected",
        ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: nil, peerCertificate: certA),
        .rejectMissingStoredCertificate
    )
    checkEqual(
        "T11 legacy placeholder stored certificate is rejected",
        ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: Data([0x00]), peerCertificate: certA),
        .rejectMissingStoredCertificate
    )
    let unpaired = ConnectionSecurityPolicy.evaluate(isPaired: false, storedCertificate: nil, peerCertificate: certA)
    checkEqual("T11 unpaired device is allowed only as unpaired discovery", unpaired, .allowUnpaired)
    check("T11 unpaired decision never authorizes a paired session", !unpaired.authorizesPairedSession)

    // Simulate full unpair + repair flow using the pure policy/state.
    let now = Date(timeIntervalSince1970: 1_800_000_400)
    let nowSec = Int(now.timeIntervalSince1970)
    var state = PairingState()
    var storedCertificate: Data? = nil
    var isPaired = false

    let initial = state.evaluateIncomingRequest(deviceId: "phone", isPaired: isPaired, remoteTimestamp: nowSec, now: now)
    checkEqual("T11 first pairing requires user confirmation", initial, .presentDialog(timestamp: nowSec))
    state.markPaired(deviceId: "phone", timestamp: nowSec, now: now)
    storedCertificate = certA
    isPaired = true
    state.finishIncomingDialog(deviceId: "phone")
    checkEqual(
        "T11 pinned cert A connects while paired",
        ConnectionSecurityPolicy.evaluate(isPaired: isPaired, storedCertificate: storedCertificate, peerCertificate: certA),
        .allowPairedCertificatePinned
    )

    // Unpair removes the stored cert.
    state.clearForUnpair(deviceId: "phone")
    storedCertificate = nil
    isPaired = false
    let afterUnpair = ConnectionSecurityPolicy.evaluate(
        isPaired: isPaired,
        storedCertificate: storedCertificate,
        peerCertificate: certA
    )
    checkEqual("T11 unpair removes pinned cert; old cert can only be unpaired discovery", afterUnpair, .allowUnpaired)
    check("T11 old cert after unpair cannot authorize a paired session", !afterUnpair.authorizesPairedSession)

    // Replaying the old pair packet cannot re-pair the unpaired device.
    let replay = state.evaluateIncomingRequest(
        deviceId: "phone",
        isPaired: false,
        remoteTimestamp: nowSec,
        now: now.addingTimeInterval(5)
    )
    checkEqual("T11 replayed pair packet is rejected after unpair", replay, .rejectReplayedTimestamp(timestamp: nowSec))
    check("T11 replayed pair packet does not open dialog", !state.isShowingIncomingDialog("phone"))
    checkEqual(
        "T11 repair without a timestamp is rejected",
        state.evaluateIncomingRequest(deviceId: "phone", isPaired: false, remoteTimestamp: nil, now: now.addingTimeInterval(5)),
        .rejectMissingTimestamp
    )

    // Repair requires a fresh valid request + confirmation and pins the new cert.
    let freshTimestamp = nowSec + 5
    let fresh = state.evaluateIncomingRequest(
        deviceId: "phone",
        isPaired: false,
        remoteTimestamp: freshTimestamp,
        now: now.addingTimeInterval(5)
    )
    checkEqual("T11 repair requires fresh request confirmation", fresh, .presentDialog(timestamp: freshTimestamp))
    state.markPaired(deviceId: "phone", timestamp: freshTimestamp, now: now.addingTimeInterval(5))
    storedCertificate = certB
    isPaired = true
    state.finishIncomingDialog(deviceId: "phone")
    checkEqual(
        "T11 old cert A is rejected after repair pins new cert B",
        ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: storedCertificate, peerCertificate: certA),
        .rejectCertificateMismatch
    )
    checkEqual(
        "T11 newly pinned cert B connects after repair",
        ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: storedCertificate, peerCertificate: certB),
        .allowPairedCertificatePinned
    )
}

// MARK: - T12: payload path, filename, port and size validation

private func testPayloadValidation() {
    print("\nT12 — payload validation, path sanitization, ports and size caps")
    checkEqual("T12 ordinary filename is preserved", PayloadTransferValidation.sanitizeFilename("photo.jpg"), "photo.jpg")
    checkEqual("T12 empty filename falls back to download", PayloadTransferValidation.sanitizeFilename(""), "download")
    checkEqual("T12 single dot filename falls back to download", PayloadTransferValidation.sanitizeFilename("."), "download")
    checkEqual("T12 double dot filename is neutralized", PayloadTransferValidation.sanitizeFilename(".."), "_")
    checkEqual("T12 leading dot is stripped", PayloadTransferValidation.sanitizeFilename(".hidden.png"), "hidden.png")
    checkEqual("T12 separators and colon are replaced", PayloadTransferValidation.sanitizeFilename("a/b\\c:d"), "a_b_c_d")
    checkEqual("T12 null bytes are removed", PayloadTransferValidation.sanitizeFilename("a\0b.txt"), "ab.txt")

    let traversal = PayloadTransferValidation.sanitizeFilename("../../etc/passwd")
    check(
        "T12 traversal filename has no separators or parent components",
        !traversal.contains("/") && !traversal.contains("\\") && !traversal.contains("..")
            && !traversal.hasPrefix(".") && !traversal.isEmpty,
        traversal
    )
    check("T12 traversal filename keeps safe leaf text", traversal.contains("etc_passwd"), traversal)

    let longName = String(repeating: "a", count: 400) + ".png"
    let truncated = PayloadTransferValidation.sanitizeFilename(longName)
    check("T12 long filename is capped at 250 UTF-8 bytes", truncated.utf8.count <= 250, "\(truncated.utf8.count)")
    check("T12 long filename preserves extension", truncated.hasSuffix(".png"), truncated)
    let multibyteLong = String(repeating: "é", count: 300) + ".txt"
    let truncatedMultibyte = PayloadTransferValidation.sanitizeFilename(multibyteLong)
    check("T12 multibyte filename stays within byte cap", truncatedMultibyte.utf8.count <= 250, "\(truncatedMultibyte.utf8.count)")
    check("T12 multibyte filename preserves extension", truncatedMultibyte.hasSuffix(".txt"))

    let component = PayloadTransferValidation.safePathComponent("../../evil", fallback: "device")
    check(
        "T12 safe path component removes traversal",
        !component.contains("/") && !component.contains("\\") && !component.contains("..") && !component.hasPrefix("."),
        component
    )
    checkEqual("T12 empty path component uses fallback", PayloadTransferValidation.safePathComponent("", fallback: "device"), "device")
    check(
        "T12 path component respects byte cap",
        PayloadTransferValidation.safePathComponent(String(repeating: "x", count: 400)).utf8.count <= 120
    )

    let existing: Set<String> = ["a.txt", "a (1).txt"]
    let unique = PayloadTransferValidation.uniqueFilename("a.txt") { existing.contains($0) }
    checkEqual("T12 duplicate filename picks next suffix", unique, "a (2).txt")
    let uniqueNoExt = PayloadTransferValidation.uniqueFilename("b") { $0 == "b" }
    checkEqual("T12 duplicate extensionless filename picks next suffix", uniqueNoExt, "b (1)")
    checkEqual("T12 unused filename is not changed", PayloadTransferValidation.uniqueFilename("fresh.txt") { _ in false }, "fresh.txt")

    let destination = URL(fileURLWithPath: "/tmp/apfelbindung-downloads/final.bin")
    let partialA = PayloadTransferValidation.partialURL(for: destination, token: UUID())
    let partialB = PayloadTransferValidation.partialURL(for: destination, token: UUID())
    check("T12 partial file stays in destination directory", partialA.deletingLastPathComponent().path == destination.deletingLastPathComponent().path)
    check("T12 partial file is hidden and marked partial", partialA.lastPathComponent.hasPrefix(".") && partialA.lastPathComponent.hasSuffix(".partial"))
    check("T12 retry partial names are unique per attempt", partialA.path != partialB.path)
    check("T12 partial file never replaces destination name", partialA.path != destination.path)

    let directory = URL(fileURLWithPath: "/tmp/apfelbindung-downloads", isDirectory: true)
    let resolved = PayloadTransferValidation.resolveDestination(directory: directory, filename: "../../etc/passwd")
    check("T12 destination stays inside directory", resolved != nil && PayloadTransferValidation.isPath(resolved!.path, containedIn: directory.path))
    check("T12 sibling prefix is not treated as inside", !PayloadTransferValidation.isPath("/tmp/apfelbindung-downloads2/x", containedIn: directory.path))
    check("T12 directory itself is not a contained file", !PayloadTransferValidation.isPath(directory.path, containedIn: directory.path))
    check("T12 valid child path is inside", PayloadTransferValidation.isPath("/tmp/apfelbindung-downloads/file.txt", containedIn: directory.path))

    checkEqual("T12 port parses Int", PayloadTransferValidation.parsePort(1739), 1739)
    checkEqual("T12 port parses Int64", PayloadTransferValidation.parsePort(Int64(1740)), 1740)
    checkEqual("T12 port parses Double", PayloadTransferValidation.parsePort(Double(1741)), 1741)
    checkEqual("T12 port parses String", PayloadTransferValidation.parsePort(" 1742 "), 1742)
    checkEqual("T12 port parses boundary 1", PayloadTransferValidation.parsePort(1), 1)
    checkEqual("T12 port parses boundary 65535", PayloadTransferValidation.parsePort(65_535), 65_535)
    check("T12 port zero is rejected", PayloadTransferValidation.parsePort(0) == nil)
    check("T12 negative port is rejected", PayloadTransferValidation.parsePort(-1) == nil)
    check("T12 port above 65535 is rejected", PayloadTransferValidation.parsePort(65_536) == nil)
    check("T12 fractional port is rejected", PayloadTransferValidation.parsePort(1739.5) == nil)
    check("T12 boolean port is rejected", PayloadTransferValidation.parsePort(true) == nil)
    check("T12 non-numeric port is rejected", PayloadTransferValidation.parsePort("abc") == nil)
    check("T12 missing port is rejected", PayloadTransferValidation.parsePort(nil) == nil)
    check("T12 nil port is invalid", !PayloadTransferValidation.validatePort(nil))
    check("T12 zero port is invalid", !PayloadTransferValidation.validatePort(0))
    check("T12 port 1 is valid", PayloadTransferValidation.validatePort(1))

    checkEqual("T12 missing payload size rejected", PayloadTransferValidation.validateSize(nil), .missing)
    checkEqual("T12 zero payload size rejected", PayloadTransferValidation.validateSize(0), .nonPositive)
    checkEqual("T12 negative payload size rejected", PayloadTransferValidation.validateSize(-5), .nonPositive)
    checkEqual("T12 one-byte payload accepted", PayloadTransferValidation.validateSize(1), .valid)
    checkEqual("T12 max payload size accepted", PayloadTransferValidation.validateSize(PayloadTransferLimits.maxFileSizeBytes), .valid)
    checkEqual(
        "T12 size above cap rejected",
        PayloadTransferValidation.validateSize(PayloadTransferLimits.maxFileSizeBytes + 1),
        .tooLarge(limit: PayloadTransferLimits.maxFileSizeBytes)
    )
    checkEqual(
        "T12 custom size cap enforced",
        PayloadTransferValidation.validateSize(101, maxBytes: 100),
        .tooLarge(limit: 100)
    )

    check("T12 valid IPv4 accepted", PayloadTransferValidation.isValidIPv4("192.168.1.20"))
    check("T12 invalid IPv4 rejected", !PayloadTransferValidation.isValidIPv4("999.1.1.1"))
    check("T12 hostname rejected for IPv4 socket path", !PayloadTransferValidation.isValidIPv4("localhost"))
}

// MARK: - T13: transfer state machine, progress, cancel/retry and integrity

private func testPayloadTransferStateAndIntegrity() {
    print("\nT13 — transfer state transitions, progress, cancel/retry, size and checksum")
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    var record = PayloadTransferRecord(
        id: "t1",
        deviceId: "dev-a",
        direction: .receive,
        purpose: .share,
        filename: "file.bin",
        expectedBytes: 100,
        localURL: URL(fileURLWithPath: "/tmp/file.bin"),
        createdAt: t0
    )
    checkEqual("T13 new record starts queued", record.state, .queued)
    checkEqual("T13 queued progress is zero", record.progressPercent, 0)
    checkEqual("T13 queued fraction is zero", record.progressFraction, 0)
    check("T13 queued record can be cancelled", record.canCancel)
    check("T13 queued record cannot be retried", !record.canRetry)
    check("T13 progress update ignored while queued", !record.updateProgress(10))

    check("T13 queued record becomes active", record.markActive(at: t0.addingTimeInterval(1)))
    checkEqual("T13 active state", record.state, .active)
    check("T13 active record can be cancelled", record.canCancel)
    check("T13 active record cannot be retried", !record.canRetry)
    check("T13 progress updates while active", record.updateProgress(50, at: t0.addingTimeInterval(2)))
    checkEqual("T13 transferred bytes tracked", record.transferredBytes, 50)
    checkEqual("T13 progress fraction is half", record.progressFraction, 0.5)
    checkEqual("T13 progress percent is 50", record.progressPercent, 50)
    check("T13 progress clamps bytes beyond expected", record.updateProgress(250))
    checkEqual("T13 clamped transferred bytes", record.transferredBytes, 100)
    checkEqual("T13 clamped percent is 100", record.progressPercent, 100)
    checkEqual("T13 still active until marked complete", record.state, .active)

    let abcHash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    checkEqual("T13 SHA-256 of abc matches known vector", PayloadChecksum.sha256Hex(Data("abc".utf8)), abcHash)
    checkEqual(
        "T13 SHA-256 of empty data matches known vector",
        PayloadChecksum.sha256Hex(Data()),
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    )
    check("T13 valid SHA-256 accepted", PayloadIntegrity.isValidSHA256(abcHash))
    check("T13 short SHA-256 rejected", !PayloadIntegrity.isValidSHA256("abc"))
    check("T13 non-hex SHA-256 rejected", !PayloadIntegrity.isValidSHA256(String(repeating: "z", count: 64)))

    check("T13 invalid checksum does not complete transfer", !record.markCompleted(sha256: "bad"))
    checkEqual("T13 record remains active after rejected completion", record.state, .active)

    var incomplete = PayloadTransferRecord(
        id: "t2",
        deviceId: "dev-a",
        direction: .send,
        purpose: .share,
        filename: "short.bin",
        expectedBytes: 100,
        createdAt: t0
    )
    _ = incomplete.markActive()
    _ = incomplete.updateProgress(99)
    check("T13 exact byte count required for completion", !incomplete.markCompleted(sha256: abcHash))
    checkEqual("T13 short transfer stays active", incomplete.state, .active)
    check("T13 short transfer can fail with message", incomplete.markFailed("incomplete"))
    checkEqual("T13 failed state after incomplete", incomplete.state, .failed)
    checkEqual("T13 failed error message preserved", incomplete.errorMessage, "incomplete")
    check("T13 failed record can be retried", incomplete.canRetry)
    check("T13 failed record can no longer be cancelled", !incomplete.markCancelled())
    check("T13 failed record reset for retry", incomplete.markQueuedForRetry())
    checkEqual("T13 retry state queued", incomplete.state, .queued)
    checkEqual("T13 retry clears progress", incomplete.transferredBytes, 0)
    checkEqual("T13 retry clears checksum", incomplete.sha256, nil)
    checkEqual("T13 retry clears error", incomplete.errorMessage, nil)
    checkEqual("T13 retry increments count", incomplete.retryCount, 1)

    check("T13 exact-size transfer completes with checksum", record.markCompleted(sha256: abcHash))
    checkEqual("T13 completed state", record.state, .completed)
    checkEqual("T13 completed checksum stored", record.sha256, abcHash)
    checkEqual("T13 completed percent is 100", record.progressPercent, 100)
    check("T13 completed record cannot be cancelled", !record.canCancel)
    check("T13 completed record cannot be retried", !record.canRetry)
    check("T13 completed retry reset rejected", !record.markQueuedForRetry())
    check("T13 completed progress updates rejected", !record.updateProgress(0))
    check("T13 completed failure rejected", !record.markFailed("late"))

    var cancelled = PayloadTransferRecord(
        id: "t3",
        deviceId: "dev-b",
        direction: .receive,
        purpose: .smsAttachment,
        filename: "photo.jpg",
        expectedBytes: 500,
        localURL: URL(fileURLWithPath: "/tmp/photo.jpg"),
        createdAt: t0
    )
    _ = cancelled.markActive()
    _ = cancelled.updateProgress(200)
    check("T13 active record can be cancelled", cancelled.markCancelled())
    checkEqual("T13 cancelled state", cancelled.state, .cancelled)
    checkEqual("T13 cancel clears error", cancelled.errorMessage, nil)
    check("T13 cancelled record can be retried", cancelled.canRetry)
    check("T13 cancelled retry reset succeeds", cancelled.markQueuedForRetry())
    checkEqual("T13 retry after cancel queues", cancelled.state, .queued)
    checkEqual("T13 retry after cancel resets bytes", cancelled.transferredBytes, 0)
    checkEqual("T13 retry after cancel increments count", cancelled.retryCount, 1)
    checkEqual("T13 retry reuses same destination without duplicate name", cancelled.localURL?.path, "/tmp/photo.jpg")
    checkEqual("T13 retry keeps expected byte count", cancelled.expectedBytes, 500)
    check("T13 queued retry becomes active", cancelled.markActive())
    checkEqual("T13 reactivated state", cancelled.state, .active)

    let cleanupDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("apfelbindung-cleanup-\(UUID().uuidString)", isDirectory: true)
    let destinationFile = cleanupDir.appendingPathComponent("keep.bin")
    let partialFile = cleanupDir.appendingPathComponent(".keep.bin.partial")
    defer { try? FileManager.default.removeItem(at: cleanupDir) }
    do {
        try FileManager.default.createDirectory(at: cleanupDir, withIntermediateDirectories: true)
        try Data("partial".utf8).write(to: partialFile)
        try Data("complete".utf8).write(to: destinationFile)
        check("T13 cancel cleanup removes partial file", PayloadTransferCleanup.removePartial(at: partialFile))
        check("T13 cancel cleanup leaves destination untouched", FileManager.default.fileExists(atPath: destinationFile.path))
        check(
            "T13 destination content intact after partial cleanup",
            PayloadChecksum.sha256Hex(fileURL: destinationFile) == PayloadChecksum.sha256Hex(Data("complete".utf8))
        )
        check("T13 cleanup of missing partial succeeds", PayloadTransferCleanup.removePartial(at: partialFile))
    } catch {
        check("T13 cleanup fixture prepared", false, "\(error)")
    }

    var queuedFailure = PayloadTransferRecord(
        id: "t4",
        deviceId: "dev-c",
        direction: .send,
        purpose: .clipboardFile,
        filename: "doc.pdf",
        expectedBytes: 10,
        createdAt: t0
    )
    check("T13 queued validation failure permitted", queuedFailure.markFailed("File too large"))
    checkEqual("T13 failed before start state", queuedFailure.state, .failed)
    checkEqual("T13 failed before start error", queuedFailure.errorMessage, "File too large")
    check("T13 failed-before-start retry allowed", queuedFailure.markQueuedForRetry())

    checkEqual(
        "T13 integrity accepts exact size and hash",
        PayloadIntegrity.evaluate(expectedBytes: 100, receivedBytes: 100, computedSHA256: abcHash),
        .complete(sha256: abcHash)
    )
    checkEqual(
        "T13 integrity rejects short read",
        PayloadIntegrity.evaluate(expectedBytes: 100, receivedBytes: 99, computedSHA256: abcHash),
        .sizeMismatch(expected: 100, received: 99)
    )
    checkEqual(
        "T13 integrity rejects long read",
        PayloadIntegrity.evaluate(expectedBytes: 100, receivedBytes: 101, computedSHA256: abcHash),
        .sizeMismatch(expected: 100, received: 101)
    )
    checkEqual(
        "T13 integrity rejects missing hash",
        PayloadIntegrity.evaluate(expectedBytes: 100, receivedBytes: 100, computedSHA256: nil),
        .invalidChecksum
    )
    checkEqual(
        "T13 integrity rejects malformed hash",
        PayloadIntegrity.evaluate(expectedBytes: 100, receivedBytes: 100, computedSHA256: "nope"),
        .invalidChecksum
    )
    checkEqual(
        "T13 integrity rejects non-positive expected size",
        PayloadIntegrity.evaluate(expectedBytes: 0, receivedBytes: 0, computedSHA256: abcHash),
        .sizeMismatch(expected: 0, received: 0)
    )

    let tempURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("apfelbindung-logic-tests-\(UUID().uuidString).bin")
    defer { try? FileManager.default.removeItem(at: tempURL) }
    do {
        try Data("abc".utf8).write(to: tempURL)
        checkEqual("T13 streaming file checksum matches", PayloadChecksum.sha256Hex(fileURL: tempURL), abcHash)
        check("T13 missing file checksum returns nil", PayloadChecksum.sha256Hex(fileURL: tempURL.appendingPathExtension("missing")) == nil)
    } catch {
        check("T13 file checksum fixture written", false, "\(error)")
    }
}

// MARK: - T14: SMS attachment parsing and state transitions

private func testSMSAttachments() {
    print("\nT14 — SMS attachment parsing and state transitions")
    let rawSnake: [[String: Any]] = [[
        "part_id": 7,
        "mime_type": "image/jpeg",
        "encoded_thumbnail": "AAAA",
        "unique_identifier": "photo.jpg"
    ]]
    let snakeParsed = SMSAttachment.parseList(rawSnake, messageId: 42)
    checkEqual("T14 snake_case attachment parsed", snakeParsed.count, 1)
    if let attachment = snakeParsed.first {
        checkEqual("T14 snake_case id uses unique_identifier", attachment.id, "photo.jpg")
        checkEqual("T14 snake_case part id parsed", attachment.partId, 7)
        checkEqual("T14 snake_case mime type parsed", attachment.mimeType, "image/jpeg")
        checkEqual("T14 parsed attachment starts remote", attachment.state, .remote)
        checkEqual("T14 parsed attachment progress is zero", attachment.progress, 0)
        checkEqual("T14 parsed attachment has no local path", attachment.localPath, nil)
        check("T14 remote attachment can be retried/downloaded", attachment.canRetry)
    }

    let rawCamel: [[String: Any]] = [[
        "partId": "8",
        "mimeType": "video/mp4",
        "uniqueIdentifier": "clip.mp4",
        "fileName": "Holiday Clip.mp4",
        "size": "12345"
    ]]
    let camelParsed = SMSAttachment.parseList(rawCamel, messageId: 42)
    checkEqual("T14 camelCase attachment parsed", camelParsed.count, 1)
    if let attachment = camelParsed.first {
        checkEqual("T14 camelCase unique id parsed", attachment.id, "clip.mp4")
        checkEqual("T14 camelCase part id parses string", attachment.partId, 8)
        checkEqual("T14 camelCase mime parsed", attachment.mimeType, "video/mp4")
        checkEqual("T14 camelCase filename parsed", attachment.name, "Holiday Clip.mp4")
        checkEqual("T14 camelCase size parsed", attachment.sizeBytes, 12_345)
    }

    let mixed = SMSAttachment.parseList([
        ["partID": Int64(9), "mime_type": "application/pdf", "name": "doc.pdf"],
        123,
        "bad",
        ["nothing": 1]
    ] as [Any], messageId: 5)
    checkEqual("T14 malformed attachment entries are skipped", mixed.count, 1)
    checkEqual("T14 attachment without unique id falls back to part id", mixed.first?.id, "9")
    checkEqual("T14 mixed spelling name parsed", mixed.first?.name, "doc.pdf")

    let singular = SMSAttachment.parseList(
        ["unique_identifier": "single.bin", "mime_type": "application/octet-stream"],
        messageId: 5
    )
    checkEqual("T14 singular attachment object tolerated", singular.count, 1)
    checkEqual("T14 singular attachment id parsed", singular.first?.id, "single.bin")

    checkEqual("T14 nil attachment list yields none", SMSAttachment.parseList(nil, messageId: 1).count, 0)
    checkEqual("T14 string attachment list yields none", SMSAttachment.parseList("bad", messageId: 1).count, 0)
    checkEqual("T14 empty attachment dict is skipped", SMSAttachment.parseList([["unknown": "x"]], messageId: 1).count, 0)

    var attachment = SMSAttachment(
        id: "a1",
        partId: 1,
        uniqueIdentifier: "f.bin",
        mimeType: "application/octet-stream",
        name: "f.bin",
        sizeBytes: 1000
    )
    check("T14 begin download transitions remote to downloading", attachment.beginDownload(transferId: "tr1"))
    checkEqual("T14 downloading state", attachment.state, .downloading)
    checkEqual("T14 transfer id recorded", attachment.transferId, "tr1")
    checkEqual("T14 download progress reset", attachment.progress, 0)
    check("T14 progress updates while downloading", attachment.updateProgress(downloadedBytes: 500, expectedBytes: 1000))
    checkEqual("T14 download progress fraction", attachment.progress, 0.5)
    checkEqual("T14 downloaded bytes tracked", attachment.downloadedBytes, 500)
    check("T14 progress clamps beyond expected", attachment.updateProgress(downloadedBytes: 5000, expectedBytes: 1000))
    checkEqual("T14 clamped progress fraction", attachment.progress, 1)
    checkEqual("T14 clamped downloaded bytes", attachment.downloadedBytes, 1000)
    check("T14 mark downloaded from downloading", attachment.markDownloaded(localPath: "/tmp/f.bin", name: "file.bin"))
    checkEqual("T14 downloaded state", attachment.state, .downloaded)
    checkEqual("T14 downloaded progress is one", attachment.progress, 1)
    checkEqual("T14 downloaded local path stored", attachment.localPath, "/tmp/f.bin")
    checkEqual("T14 downloaded name updated", attachment.name, "file.bin")
    check("T14 downloaded attachment cannot begin download again", !attachment.beginDownload())
    check("T14 downloaded attachment cannot fail", !attachment.markFailed("late"))
    check("T14 downloaded attachment cannot be cancelled", !attachment.markCancelled())
    check("T14 downloaded attachment is not retryable", !attachment.canRetry)

    var failing = SMSAttachment(id: "a2", partId: 2, uniqueIdentifier: "g.bin")
    check("T14 second attachment begins download", failing.beginDownload())
    check("T14 second attachment progress updates", failing.updateProgress(downloadedBytes: 250, expectedBytes: 1000))
    checkEqual("T14 second attachment progress is 25%", failing.progress, 0.25)
    check("T14 attachment can fail while downloading", failing.markFailed("expired"))
    checkEqual("T14 failed attachment state", failing.state, .failed)
    checkEqual("T14 failed attachment error stored", failing.errorMessage, "expired")
    check("T14 failed attachment can be retried", failing.canRetry)
    check("T14 failed attachment can begin download again", failing.beginDownload())
    checkEqual("T14 retry resets state downloading", failing.state, .downloading)
    checkEqual("T14 retry clears error", failing.errorMessage, nil)
    checkEqual("T14 retry clears progress", failing.progress, 0)
    check("T14 downloading attachment can be cancelled", failing.markCancelled())
    checkEqual("T14 cancelled attachment state", failing.state, .cancelled)
    check("T14 cancelled attachment can be retried", failing.canRetry)
    check("T14 cancelled attachment begins download with transfer", failing.beginDownload(transferId: "tr2"))
    checkEqual("T14 retried transfer id recorded", failing.transferId, "tr2")
    check("T14 retried attachment marks downloaded", failing.markDownloaded(localPath: "/tmp/g.bin"))
    checkEqual("T14 retried attachment local path", failing.localPath, "/tmp/g.bin")

    let existing = [
        SMSAttachment(
            id: "photo.jpg",
            partId: 7,
            uniqueIdentifier: "photo.jpg",
            mimeType: "image/jpeg",
            state: .downloaded,
            localPath: "/tmp/photo.jpg",
            progress: 1,
            downloadedBytes: 123,
            transferId: "tr7"
        )
    ]
    let incoming = [
        SMSAttachment(
            id: "photo.jpg",
            partId: 7,
            uniqueIdentifier: "photo.jpg",
            mimeType: "image/png",
            name: "Photo.jpg",
            sizeBytes: 999,
            state: .remote,
            progress: 0
        ),
        SMSAttachment(id: "new.jpg", partId: 8, uniqueIdentifier: "new.jpg", mimeType: "image/png")
    ]
    let merged = SMSAttachment.merge(existing: existing, incoming: incoming)
    checkEqual("T14 merge keeps existing and adds new attachment", merged.count, 2)
    if let preserved = merged.first(where: { $0.id == "photo.jpg" }) {
        checkEqual("T14 merge preserves downloaded state", preserved.state, .downloaded)
        checkEqual("T14 merge preserves local path", preserved.localPath, "/tmp/photo.jpg")
        checkEqual("T14 merge preserves progress", preserved.progress, 1)
        checkEqual("T14 merge updates metadata", preserved.mimeType, "image/png")
        checkEqual("T14 merge fills missing name", preserved.name, "Photo.jpg")
    }
}

// MARK: - T15: SMS delivery state and confirmation

private func testSMSDeliveryState() {
    print("\nT15 — SMS optimistic delivery state and phone confirmation")
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    var store = SMSDataStore()
    let sent = store.addOutgoingMessage(
        deviceId: "A",
        threadId: 1,
        phoneNumber: "+1 (555) 0100",
        body: "Hello",
        now: t0
    )
    check("T15 optimistic message gets a negative local id", sent.id < 0)
    check("T15 optimistic message has local id", sent.localID != nil)
    checkEqual("T15 optimistic message starts sending", sent.deliveryState, .sending)
    check("T15 optimistic message is outgoing", sent.isFromMe)
    checkEqual("T15 outgoing message stored once", store.messages(for: "A", threadId: 1).count, 1)

    let incomingOther: [String: Any] = [
        "id": 10,
        "thread_id": 1,
        "address": "+15550100",
        "body": "Hello",
        "date": t0.addingTimeInterval(5).timeIntervalSince1970 * 1000,
        "type": 1,
        "read": false
    ]
    var result = store.processMessages([incomingOther], deviceId: "A", now: t0.addingTimeInterval(6))
    check("T15 incoming message does not confirm outgoing", result.confirmedLocalIDs.isEmpty)
    checkEqual(
        "T15 optimistic message still sending after inbound sync",
        store.messages(for: "A", threadId: 1).first(where: { $0.localID == sent.localID })?.deliveryState,
        .sending
    )

    let oldOutgoing: [String: Any] = [
        "id": 11,
        "thread_id": 1,
        "address": "+15550100",
        "body": "Hello",
        "date": t0.addingTimeInterval(-600).timeIntervalSince1970 * 1000,
        "type": 2,
        "read": true
    ]
    result = store.processMessages([oldOutgoing], deviceId: "A", now: t0.addingTimeInterval(7))
    check("T15 old outgoing history does not confirm optimistic message", result.confirmedLocalIDs.isEmpty)

    check(
        "T15 timeout marks sending message unconfirmed",
        store.markDeliveryUnconfirmed(deviceId: "A", localID: sent.localID!, reason: "Phone did not confirm")
    )
    let optimistic = store.messages(for: "A", threadId: 1).first(where: { $0.id == sent.id })
    checkEqual("T15 unconfirmed state", optimistic?.deliveryState, .unconfirmed)
    checkEqual("T15 unconfirmed error stored", optimistic?.deliveryError, "Phone did not confirm")
    checkEqual("T15 unconfirmed effective state is not sent", optimistic?.effectiveDeliveryState, .unconfirmed)
    check("T15 second timeout of non-sending message rejected", !store.markDeliveryUnconfirmed(deviceId: "A", localID: sent.localID!))
    check("T15 unconfirmed message is retryable", optimistic?.localID != nil && SMSDeliveryPolicy.canRetry(optimistic?.deliveryState))
    checkEqual("T15 retryable lookup finds unconfirmed message", store.retryableMessage(deviceId: "A", messageID: sent.id)?.id, sent.id)

    let retried = store.markDeliverySending(deviceId: "A", messageID: sent.id)
    checkEqual("T15 retry moves unconfirmed back to sending", retried?.deliveryState, .sending)
    checkEqual("T15 retry clears delivery error", retried?.deliveryError, nil)

    let failing = store.addOutgoingMessage(
        deviceId: "A",
        threadId: 1,
        phoneNumber: "+15550100",
        body: "Fail me",
        now: t0.addingTimeInterval(10)
    )
    check("T15 failure marks sending message failed", store.markDeliveryFailed(deviceId: "A", localID: failing.localID!, reason: "Not connected"))
    var failed = store.messages(for: "A", threadId: 1).first(where: { $0.id == failing.id })
    checkEqual("T15 failed state", failed?.deliveryState, .failed)
    checkEqual("T15 failed error stored", failed?.deliveryError, "Not connected")
    check("T15 failed message not reported as sent", failed?.effectiveDeliveryState != .sent)
    checkEqual("T15 failed message is retryable", store.retryableMessage(deviceId: "A", messageID: failing.id)?.id, failing.id)
    check("T15 failed message can be discarded", store.discardMessage(deviceId: "A", messageID: failing.id))
    failed = store.messages(for: "A", threadId: 1).first(where: { $0.id == failing.id })
    check("T15 discarded message removed", failed == nil)

    let confirmation: [String: Any] = [
        "id": 20,
        "thread_id": 1,
        "address": "+15550100",
        "body": "Hello",
        "date": t0.addingTimeInterval(20).timeIntervalSince1970 * 1000,
        "type": 2,
        "read": true
    ]
    result = store.processMessages([confirmation], deviceId: "A", now: t0.addingTimeInterval(21))
    checkEqual("T15 phone sync confirms optimistic message", result.confirmedLocalIDs, [sent.localID!])
    let afterConfirm = store.messages(for: "A", threadId: 1)
    check("T15 optimistic message removed after confirmation", !afterConfirm.contains(where: { $0.id == sent.id }))
    if let synced = afterConfirm.first(where: { $0.id == 20 }) {
        checkEqual("T15 synced sent message marked sent", synced.deliveryState, .sent)
        checkEqual("T15 synced sent message effective state sent", synced.effectiveDeliveryState, .sent)
    } else {
        check("T15 synced sent message inserted", false)
    }
    let countAfterConfirm = afterConfirm.count
    result = store.processMessages([confirmation], deviceId: "A", now: t0.addingTimeInterval(22))
    check("T15 repeated sync confirmation not re-matched", result.confirmedLocalIDs.isEmpty)
    checkEqual("T15 repeated sync does not duplicate message", store.messages(for: "A", threadId: 1).count, countAfterConfirm)

    let pendingTimeout = store.addOutgoingMessage(
        deviceId: "A",
        threadId: 1,
        phoneNumber: "+15550100",
        body: "Never confirmed",
        now: t0.addingTimeInterval(30)
    )
    _ = store.markDeliveryUnconfirmed(deviceId: "A", localID: pendingTimeout.localID!, reason: "Phone did not confirm")
    let timeoutMessage = store.messages(for: "A", threadId: 1).first(where: { $0.id == pendingTimeout.id })
    check("T15 timed-out message never becomes sent", timeoutMessage?.deliveryState == .unconfirmed && timeoutMessage?.effectiveDeliveryState != .sent)
    check("T15 unconfirmed message can be discarded on explicit user action", store.discardMessage(deviceId: "A", messageID: pendingTimeout.id))

    let retryable = store.addOutgoingMessage(
        deviceId: "A",
        threadId: 1,
        phoneNumber: "+15550100",
        body: "Retry succeeds",
        now: t0.addingTimeInterval(40)
    )
    _ = store.markDeliverySending(deviceId: "A", messageID: retryable.id)
    let retryConfirmation: [String: Any] = [
        "id": 21,
        "thread_id": 1,
        "address": "+15550100",
        "body": "Retry succeeds",
        "date": t0.addingTimeInterval(45).timeIntervalSince1970 * 1000,
        "type": 2,
        "read": true
    ]
    result = store.processMessages([retryConfirmation], deviceId: "A", now: t0.addingTimeInterval(46))
    checkEqual("T15 retry confirmation matches optimistic message", result.confirmedLocalIDs, [retryable.localID!])
    check("T15 retried optimistic message removed", !store.messages(for: "A", threadId: 1).contains(where: { $0.id == retryable.id }))

    // Sent messages are not retryable or discardable.
    check("T15 sent message is not retryable", store.retryableMessage(deviceId: "A", messageID: 20) == nil)
    check("T15 sent message cannot be discarded", !store.discardMessage(deviceId: "A", messageID: 20))
}

// MARK: - T16: SMS per-device isolation, read persistence, attachments and legacy cache

private func testSMSIsolationPersistenceAndLegacyCache() {
    print("\nT16 — SMS per-device isolation, read persistence, attachments and legacy cache")
    let t0 = Date(timeIntervalSince1970: 1_800_001_000)
    var data = SMSDataStore()
    let rawA: [String: Any] = [
        "id": 100,
        "thread_id": 10,
        "address": "+15550001",
        "body": "From A",
        "date": t0.timeIntervalSince1970 * 1000,
        "type": 1,
        "read": false,
        "attachments": [
            ["part_id": 1, "mime_type": "image/png", "unique_identifier": "a.png"]
        ]
    ]
    let rawB: [String: Any] = [
        "id": 200,
        "threadId": 20,
        "address": "+15550002",
        "body": "From B",
        "date": t0.addingTimeInterval(1).timeIntervalSince1970 * 1000,
        "type": 1,
        "read": false
    ]
    let resultA = data.processMessages([rawA], deviceId: "deviceA", now: t0)
    let resultB = data.processMessages([rawB], deviceId: "deviceB", now: t0)
    checkEqual("T16 deviceA message parsed", resultA.parsed, 1)
    checkEqual("T16 deviceB message parsed", resultB.parsed, 1)
    checkEqual("T16 deviceA has only its thread", data.conversations(for: "deviceA").map { $0.id }, [Int64(10)])
    checkEqual("T16 deviceB has only its thread", data.conversations(for: "deviceB").map { $0.id }, [Int64(20)])
    check("T16 deviceA has no deviceB messages", data.messages(for: "deviceA", threadId: 20).isEmpty)
    check("T16 deviceB has no deviceA messages", data.messages(for: "deviceB", threadId: 10).isEmpty)
    checkEqual("T16 deviceA unread count starts at one", data.conversations(for: "deviceA").first?.unreadCount, 1)
    checkEqual("T16 deviceB unread count starts at one", data.conversations(for: "deviceB").first?.unreadCount, 1)

    let messageA = data.messages(for: "deviceA", threadId: 10).first!
    checkEqual("T16 message parsed with attachment", messageA.attachments.count, 1)
    checkEqual("T16 parsed attachment id", messageA.attachments.first?.id, "a.png")
    checkEqual("T16 parsed attachment state", messageA.attachments.first?.state, .remote)

    check("T16 mark thread read on deviceA", data.markThreadRead(deviceId: "deviceA", threadId: 10, now: t0.addingTimeInterval(5)))
    checkEqual("T16 deviceA unread cleared", data.conversations(for: "deviceA").first?.unreadCount, 0)
    checkEqual("T16 deviceA message marked read", data.messages(for: "deviceA", threadId: 10).first?.read, true)
    checkEqual("T16 deviceB unread unaffected by deviceA mark read", data.conversations(for: "deviceB").first?.unreadCount, 1)

    check(
        "T16 attachment starts downloading on deviceA",
        data.setAttachmentDownloading(
            deviceId: "deviceA",
            threadId: 10,
            messageId: 100,
            attachmentId: "a.png",
            transferId: "trA"
        ) != nil
    )
    checkEqual(
        "T16 attachment progress updates",
        data.updateAttachmentProgress(
            deviceId: "deviceA",
            threadId: 10,
            messageId: 100,
            attachmentId: "a.png",
            transferredBytes: 50,
            expectedBytes: 100
        )?.progress,
        0.5
    )
    check("T16 deviceB attachment lookup does not see deviceA data", data.attachment(
        deviceId: "deviceB",
        threadId: 10,
        messageId: 100,
        attachmentId: "a.png"
    ) == nil)

    let encodedA = data.encodeCache(deviceId: "deviceA")
    check("T16 deviceA cache encodes", encodedA != nil)
    guard let encodedA, let decodedCacheA = SMSDataStore.decodeCache(encodedA) else {
        check("T16 deviceA cache decodes", false)
        return
    }
    var reloaded = SMSDataStore()
    reloaded.setState(from: decodedCacheA, for: "deviceA")
    checkEqual("T16 persisted read state keeps unread zero", reloaded.conversations(for: "deviceA").first?.unreadCount, 0)
    checkEqual("T16 persisted message keeps read true", reloaded.messages(for: "deviceA", threadId: 10).first?.read, true)
    let reloadedAttachment = reloaded.attachment(
        deviceId: "deviceA",
        threadId: 10,
        messageId: 100,
        attachmentId: "a.png"
    )
    checkEqual("T16 interrupted downloading attachment normalizes to failed", reloadedAttachment?.state, .failed)
    checkEqual("T16 interrupted attachment keeps error", reloadedAttachment?.errorMessage, "Download interrupted")
    checkEqual("T16 interrupted attachment clears transfer id", reloadedAttachment?.transferId, nil)
    checkEqual("T16 interrupted attachment keeps partial progress", reloadedAttachment?.progress, 0.5)

    var olderRaw = rawA
    olderRaw["id"] = 101
    olderRaw["attachments"] = [Any]()
    _ = reloaded.processMessages([olderRaw], deviceId: "deviceA", now: t0.addingTimeInterval(6))
    checkEqual("T16 older unread sync does not resurrect unread after mark read", reloaded.conversations(for: "deviceA").first?.unreadCount, 0)
    checkEqual("T16 older synced message treated read by watermark", reloaded.messages(for: "deviceA", threadId: 10).first(where: { $0.id == 101 })?.read, true)

    var newerRaw = rawA
    newerRaw["id"] = 102
    newerRaw["body"] = "Newer"
    newerRaw["date"] = t0.addingTimeInterval(10).timeIntervalSince1970 * 1000
    newerRaw["attachments"] = [Any]()
    _ = reloaded.processMessages([newerRaw], deviceId: "deviceA", now: t0.addingTimeInterval(11))
    checkEqual("T16 newer unread message after watermark increments unread", reloaded.conversations(for: "deviceA").first?.unreadCount, 1)
    checkEqual("T16 newer message remains unread", reloaded.messages(for: "deviceA", threadId: 10).first(where: { $0.id == 102 })?.read, false)

    check(
        "T16 downloaded attachment updates state/path/progress",
        data.markAttachmentDownloaded(
            deviceId: "deviceA",
            threadId: 10,
            messageId: 100,
            attachmentId: "a.png",
            localPath: "/tmp/a.png"
        ) != nil
    )
    let downloaded = data.attachment(deviceId: "deviceA", threadId: 10, messageId: 100, attachmentId: "a.png")
    checkEqual("T16 downloaded state", downloaded?.state, .downloaded)
    checkEqual("T16 downloaded progress one", downloaded?.progress, 1)
    checkEqual("T16 downloaded local path", downloaded?.localPath, "/tmp/a.png")
    check("T16 downloaded attachment no longer retryable", downloaded?.canRetry == false)

    let rawBAttachment: [String: Any] = [
        "id": 201,
        "thread_id": 20,
        "address": "+15550002",
        "body": "B attachment",
        "date": t0.addingTimeInterval(2).timeIntervalSince1970 * 1000,
        "type": 1,
        "read": true,
        "attachments": [
            ["part_id": 2, "mime_type": "image/jpeg", "unique_identifier": "b.jpg"]
        ]
    ]
    _ = data.processMessages([rawBAttachment], deviceId: "deviceB", now: t0)
    let bAttachment = data.attachment(deviceId: "deviceB", threadId: 20, messageId: 201, attachmentId: "b.jpg")
    checkEqual("T16 deviceB attachment parsed remote", bAttachment?.state, .remote)
    check("T16 deviceB attachment begins download", data.setAttachmentDownloading(
        deviceId: "deviceB",
        threadId: 20,
        messageId: 201,
        attachmentId: "b.jpg"
    ) != nil)
    checkEqual("T16 deviceB attachment fails with error", data.markAttachmentFailed(
        deviceId: "deviceB",
        threadId: 20,
        messageId: 201,
        attachmentId: "b.jpg",
        error: "expired"
    )?.errorMessage, "expired")
    checkEqual("T16 deviceB attachment is retryable after failure", data.attachment(
        deviceId: "deviceB",
        threadId: 20,
        messageId: 201,
        attachmentId: "b.jpg"
    )?.canRetry, true)
    check("T16 deviceB attachment retries", data.setAttachmentDownloading(
        deviceId: "deviceB",
        threadId: 20,
        messageId: 201,
        attachmentId: "b.jpg",
        transferId: "trB"
    ) != nil)
    checkEqual("T16 deviceB attachment progress", data.updateAttachmentProgress(
        deviceId: "deviceB",
        threadId: 20,
        messageId: 201,
        attachmentId: "b.jpg",
        transferredBytes: 25,
        expectedBytes: 100
    )?.progress, 0.25)
    let bDone = data.markAttachmentDownloaded(
        deviceId: "deviceB",
        threadId: 20,
        messageId: 201,
        attachmentId: "b.jpg",
        localPath: "/tmp/b.jpg",
        name: "b.jpg"
    )
    checkEqual("T16 deviceB attachment downloaded", bDone?.state, .downloaded)
    checkEqual("T16 deviceB attachment local path", bDone?.localPath, "/tmp/b.jpg")

    // Legacy cache written before 4.0 (no attachment/delivery/watermark fields) must load.
    struct LegacyMessage: Codable {
        let id: Int64
        let threadId: Int64
        let address: String
        let body: String
        let date: Date
        let type: Int
        let read: Bool
    }
    struct LegacyConversation: Codable {
        let id: Int64
        let name: String
        let phoneNumber: String
        let lastMessage: String
        let lastMessageDate: Date
        let unreadCount: Int
    }
    struct LegacyCache: Codable {
        let conversations: [LegacyConversation]
        let messages: [Int64: [LegacyMessage]]
    }
    let legacyConversation = LegacyConversation(
        id: 77,
        name: "Legacy",
        phoneNumber: "+15557777",
        lastMessage: "Old body",
        lastMessageDate: t0,
        unreadCount: 0
    )
    let legacyMessage = LegacyMessage(
        id: 770,
        threadId: 77,
        address: "+15557777",
        body: "Old body",
        date: t0,
        type: 1,
        read: true
    )
    do {
        let legacyData = try JSONEncoder().encode(LegacyCache(
            conversations: [legacyConversation],
            messages: [77: [legacyMessage]]
        ))
        guard let legacyCache = SMSDataStore.decodeCache(legacyData) else {
            check("T16 legacy cache decodes", false)
            return
        }
        checkEqual("T16 legacy cache conversations load", legacyCache.conversations.count, 1)
        checkEqual("T16 legacy cache messages load", legacyCache.messages[77]?.count, 1)
        let loadedLegacy = legacyCache.messages[77]?.first
        checkEqual("T16 legacy message body preserved", loadedLegacy?.body, "Old body")
        check("T16 legacy message decodes with empty attachments", loadedLegacy?.attachments.isEmpty == true)
        checkEqual("T16 legacy message has nil delivery state", loadedLegacy?.deliveryState, nil)
        var legacyStore = SMSDataStore()
        legacyStore.setState(from: legacyCache, for: "legacy")
        checkEqual("T16 legacy store exposes conversation", legacyStore.conversations(for: "legacy").count, 1)
        checkEqual("T16 legacy store exposes message", legacyStore.messages(for: "legacy", threadId: 77).count, 1)
    } catch {
        check("T16 legacy cache fixture encodes", false, "\(error)")
    }

    // Loading a cache with in-flight states must never fake success.
    let sendingMessage = SMSMessage(
        id: -50,
        threadId: 5,
        address: "+1",
        body: "pending",
        date: t0,
        type: 2,
        read: true,
        attachments: [
            SMSAttachment(id: "x", state: .downloading, progress: 0.4)
        ],
        deliveryState: .sending,
        deliveryError: nil,
        localID: "lid"
    )
    let inFlightCache = SMSCache(
        conversations: [
            SMSConversation(
                id: 5,
                name: "+1",
                phoneNumber: "+1",
                lastMessage: "pending",
                lastMessageDate: t0,
                unreadCount: 0
            )
        ],
        messages: [5: [sendingMessage]],
        readWatermarks: nil
    )
    var normalizedStore = SMSDataStore()
    normalizedStore.setState(from: inFlightCache, for: "norm")
    let normalizedMessage = normalizedStore.messages(for: "norm", threadId: 5).first
    checkEqual("T16 in-flight sending message normalizes to unconfirmed", normalizedMessage?.deliveryState, .unconfirmed)
    checkEqual("T16 normalized message error explains missing confirmation", normalizedMessage?.deliveryError, "Not confirmed by phone")
    check("T16 normalized message is not sent", normalizedMessage?.effectiveDeliveryState != .sent)
    checkEqual("T16 in-flight attachment normalizes to failed", normalizedMessage?.attachments.first?.state, .failed)
    checkEqual("T16 normalized attachment error", normalizedMessage?.attachments.first?.errorMessage, "Download interrupted")
    checkEqual("T16 normalized attachment keeps progress", normalizedMessage?.attachments.first?.progress, 0.4)

    // Disconnect/tardown marks in-flight sends unconfirmed and downloads failed.
    var disconnectStore = SMSDataStore()
    let waiting = disconnectStore.addOutgoingMessage(
        deviceId: "D",
        threadId: 1,
        phoneNumber: "+2999",
        body: "Wait",
        now: t0
    )
    _ = disconnectStore.processMessages([[
        "id": 900,
        "thread_id": 1,
        "address": "+2999",
        "body": "mm",
        "date": t0.timeIntervalSince1970 * 1000,
        "type": 1,
        "read": true,
        "attachments": [["part_id": 3, "unique_identifier": "d.bin"]]
    ] as [String: Any]], deviceId: "D", now: t0)
    _ = disconnectStore.setAttachmentDownloading(
        deviceId: "D",
        threadId: 1,
        messageId: 900,
        attachmentId: "d.bin"
    )
    let unconfirmedIDs = disconnectStore.handleDisconnect(deviceId: "D", reason: "Device disconnected before confirmation")
    checkEqual("T16 disconnect returns unconfirmed local id", unconfirmedIDs, [waiting.localID!])
    let waitingAfter = disconnectStore.messages(for: "D", threadId: 1).first(where: { $0.id == waiting.id })
    checkEqual("T16 disconnect marks sending message unconfirmed", waitingAfter?.deliveryState, .unconfirmed)
    checkEqual("T16 disconnect error recorded", waitingAfter?.deliveryError, "Device disconnected before confirmation")
    check("T16 disconnect never marks message sent", waitingAfter?.effectiveDeliveryState != .sent)
    checkEqual(
        "T16 disconnect marks downloading attachment failed",
        disconnectStore.attachment(deviceId: "D", threadId: 1, messageId: 900, attachmentId: "d.bin")?.state,
        .failed
    )
}

// MARK: - T17 (US-10/US-11): phone normalization and safe matching

private func testContactsPhoneMatching() {
    print("\nT17 — contacts phone normalization and safe matching (US-11)")
    checkEqual(
        "T17 normalize strips spaces/dashes/parens with plus",
        ContactsPhoneNumber.normalize("+1 (555) 123-4567"),
        "15551234567"
    )
    checkEqual(
        "T17 normalize strips dots and slashes",
        ContactsPhoneNumber.normalize("555.123/4567"),
        "5551234567"
    )
    checkEqual(
        "T17 normalize handles 00 international prefix",
        ContactsPhoneNumber.normalize("00 34 612-34-56-78"),
        "34612345678"
    )
    checkEqual(
        "T17 normalize handles unicode whitespace and dashes",
        ContactsPhoneNumber.normalize("+34\u{00A0}612\u{2013}345\u{2014}678"),
        "34612345678"
    )
    checkEqual("T17 normalize rejects letters", ContactsPhoneNumber.normalize("Call 555-1234"), nil)
    checkEqual("T17 normalize rejects internal plus", ContactsPhoneNumber.normalize("+1 +555"), nil)
    checkEqual("T17 normalize rejects empty input", ContactsPhoneNumber.normalize("  "), nil)
    check("T17 formatted international is phone-like", ContactsPhoneNumber.isPhoneNumberLike("+1 (555) 123-4567"))
    check("T17 national number is phone-like", ContactsPhoneNumber.isPhoneNumberLike("612345678"))
    check("T17 word is not phone-like", !ContactsPhoneNumber.isPhoneNumberLike("Alice"))
    check("T17 text with digits is not phone-like", !ContactsPhoneNumber.isPhoneNumberLike("Order 1234567"))
    check("T17 too short is not phone-like", !ContactsPhoneNumber.isPhoneNumberLike("12345"))
    check("T17 too long is not phone-like", !ContactsPhoneNumber.isPhoneNumberLike("1234567890123456789"))

    check("T17 safe suffix matches country-code prefix", ContactsPhoneNumber.safeSuffixMatch("34612345678", "612345678"))
    check("T17 safe suffix rejects too-short suffix", !ContactsPhoneNumber.safeSuffixMatch("3461234567", "123456"))
    check("T17 safe suffix rejects large length gap", !ContactsPhoneNumber.safeSuffixMatch("999999612345678", "612345678"))
    check("T17 safe suffix rejects leading-zero shorter number", !ContactsPhoneNumber.safeSuffixMatch("34612345678", "0612345678"))

    let index = ContactsPhoneIndex(contacts: [
        ("Alice", ["+34 612 345 678"]),
        ("Bob", ["+1 (555) 123-4567"]),
        ("Trunk", ["0612345699"])
    ])
    checkEqual("T17 exact international match", index.displayName(for: "+34 612 345 678"), "Alice")
    checkEqual("T17 national number matches via suffix", index.displayName(for: "612345678"), "Alice")
    checkEqual("T17 national with trunk zero matches international", index.displayName(for: "0612345678"), "Alice")
    checkEqual("T17 US number matches E.164 contact", index.displayName(for: "555-123-4567"), "Bob")
    checkEqual("T17 trunk-zero contact matches international query", index.displayName(for: "+34 612 345 699"), "Trunk")
    checkEqual("T17 unknown number has no name", index.displayName(for: "9991234567"), nil)
    checkEqual("T17 short number is not suffix matched", index.displayName(for: "12345"), nil)
    checkEqual("T17 non-phone text has no name", index.displayName(for: "Alice"), nil)

    let ambiguous = ContactsPhoneIndex(contacts: [
        ("Ana", ["+34 612 345 678"]),
        ("Ben", ["+1 612 345 678"])
    ])
    checkEqual("T17 ambiguous suffix returns no name", ambiguous.displayName(for: "612345678"), nil)
    checkEqual("T17 exact match still resolves despite ambiguity", ambiguous.displayName(for: "+34 612 345 678"), "Ana")

    let duplicateNames = ContactsPhoneIndex(contacts: [
        ("Mom", ["+1 555 123 4567"]),
        ("Mom", ["5551234567"])
    ])
    checkEqual("T17 duplicate same-name contacts resolve", duplicateNames.displayName(for: "5551234567"), "Mom")
    let conflictingExact = ContactsPhoneIndex(contacts: [
        ("Mom", ["+1 555 123 4567"]),
        ("Work", ["1 (555) 123-4567"])
    ])
    checkEqual("T17 conflicting exact names return no name", conflictingExact.displayName(for: "5551234567"), nil)
}

// MARK: - T18 (US-10): snapshot timestamps, vCard codec tolerant shapes

private func testContactsSnapshotAndCodec() {
    print("\nT18 — contacts snapshot timestamps and vCard packet codec (US-10)")
    let vcardAlice = "BEGIN:VCARD\nVERSION:3.0\nFN:Alice\nTEL:+34612345678\nEND:VCARD"
    let vcardAliceChanged = "BEGIN:VCARD\nVERSION:3.0\nFN:Alice Smith\nTEL:+34612345678\nEND:VCARD"
    let vcardBob = "BEGIN:VCARD\nVERSION:3.0\nFN:Bob\nTEL:+15550109999\nEND:VCARD"
    let rawAlice = ContactsRawContact(
        uid: "uid-a",
        vcard: vcardAlice,
        displayName: "Alice",
        phoneNumbers: ["+34 612 345 678"]
    )

    let first = ContactsSnapshotBuilder.build(contacts: [rawAlice], nowMillis: 1_000_000)
    checkEqual("T18 first snapshot has one entry", first.entries.count, 1)
    checkEqual("T18 first timestamp uses now", first.timestampsByUID["uid-a"], 1_000_000)
    checkEqual("T18 snapshot vcard stored", first.vcardsByUID["uid-a"], vcardAlice)
    checkEqual("T18 snapshot index resolves contact name", first.displayName(forPhoneNumber: "612345678"), "Alice")
    let aliceHash = ContactsSnapshotBuilder.contentHash(for: vcardAlice)
    checkEqual("T18 snapshot stores content hash", first.entries.first?.contentHash, aliceHash)
    check(
        "T18 content hash changes with content",
        ContactsSnapshotBuilder.contentHash(for: vcardAliceChanged) != aliceHash
    )

    let unchanged = ContactsSnapshotBuilder.build(
        contacts: [rawAlice],
        previous: ContactsSnapshotBuilder.previousRecords(from: first),
        nowMillis: 5_000_000
    )
    checkEqual("T18 unchanged contact keeps timestamp", unchanged.timestampsByUID["uid-a"], 1_000_000)
    checkEqual("T18 unchanged snapshot data stable", unchanged.entries, first.entries)

    let changedRaw = ContactsRawContact(
        uid: "uid-a",
        vcard: vcardAliceChanged,
        displayName: "Alice Smith",
        phoneNumbers: ["+34 612 345 678"]
    )
    let changed = ContactsSnapshotBuilder.build(
        contacts: [changedRaw],
        previous: ContactsSnapshotBuilder.previousRecords(from: unchanged),
        nowMillis: 5_000_000
    )
    checkEqual("T18 changed contact gets new timestamp", changed.timestampsByUID["uid-a"], 5_000_000)
    check(
        "T18 changed timestamp differs from previous",
        changed.timestampsByUID["uid-a"] != unchanged.timestampsByUID["uid-a"]
    )
    checkEqual("T18 changed snapshot stores new vcard", changed.vcardsByUID["uid-a"], vcardAliceChanged)
    checkEqual("T18 changed snapshot updates display name", changed.displayName(forPhoneNumber: "+34612345678"), "Alice Smith")

    let monotonic = ContactsSnapshotBuilder.build(
        contacts: [ContactsRawContact(
            uid: "uid-a",
            vcard: "BEGIN:VCARD\nVERSION:3.0\nFN:Alice Again\nEND:VCARD",
            displayName: "Alice Again"
        )],
        previous: ContactsSnapshotBuilder.previousRecords(from: changed),
        nowMillis: 1_000_000
    )
    checkEqual(
        "T18 changed timestamp stays monotonic when clock goes backwards",
        monotonic.timestampsByUID["uid-a"],
        5_000_001
    )

    let multiple = ContactsSnapshotBuilder.build(contacts: [
        ContactsRawContact(uid: "uid-b", vcard: vcardBob, displayName: "Bob", phoneNumbers: ["+15550109999"]),
        rawAlice,
        ContactsRawContact(uid: "uid-a", vcard: vcardBob, displayName: "Duplicate", phoneNumbers: []),
        ContactsRawContact(uid: "", vcard: vcardBob, displayName: "Empty UID"),
        ContactsRawContact(uid: "uid-empty", vcard: "", displayName: "Empty vCard")
    ], nowMillis: 2_000)
    checkEqual("T18 snapshot dedupes and skips invalid contacts", multiple.entries.map { $0.uid }, ["uid-a", "uid-b"])
    checkEqual("T18 duplicate UID keeps first entry", multiple.displayName(forPhoneNumber: "612345678"), "Alice")
    checkEqual("T18 uid timestamps projection", multiple.uidTimestamps(), [
        ContactsUIDTimestamp(uid: "uid-a", timestamp: 2_000),
        ContactsUIDTimestamp(uid: "uid-b", timestamp: 2_000)
    ])
    checkEqual("T18 vCard entries filtered by requested UID", multiple.vCardEntries(forUIDs: ["uid-b", "missing"]), [
        ContactsVCardEntry(uid: "uid-b", vcard: vcardBob)
    ])

    // Response building uses canonical upstream shape: `uids` + flat uid keys.
    let timestampBody = ContactsPacketCodec.responseUIDsTimestampsBody(entries: [
        ContactsUIDTimestamp(uid: "c2", timestamp: 200),
        ContactsUIDTimestamp(uid: "c1", timestamp: 100),
        ContactsUIDTimestamp(uid: "c1", timestamp: 150)
    ])
    checkEqual("T18 response timestamp uids sorted", timestampBody["uids"] as? [String], ["c1", "c2"])
    checkEqual("T18 response timestamp body flattens uid", timestampBody["c1"] as? Int64, 150)
    checkEqual(
        "T18 response timestamp body roundtrip",
        ContactsPacketCodec.parseUIDTimestamps(body: timestampBody),
        [
            ContactsUIDTimestamp(uid: "c1", timestamp: 150),
            ContactsUIDTimestamp(uid: "c2", timestamp: 200)
        ]
    )

    let nestedTimestampBody = ContactsPacketCodec.responseUIDsTimestampsBody(
        entries: [ContactsUIDTimestamp(uid: "c1", timestamp: 100)],
        nested: true
    )
    check(
        "T18 nested timestamp body uses timestamps map",
        nestedTimestampBody["timestamps"] is [String: Int64]
    )
    checkEqual(
        "T18 nested timestamp body roundtrip",
        ContactsPacketCodec.parseUIDTimestamps(body: nestedTimestampBody),
        [ContactsUIDTimestamp(uid: "c1", timestamp: 100)]
    )

    let flatTimestamps: [String: Any] = [
        "uids": ["c1", "c2"],
        "c1": 1608700784336,
        "c2": "1608700782848"
    ]
    checkEqual("T18 parse upstream flat timestamps", ContactsPacketCodec.parseUIDTimestamps(body: flatTimestamps), [
        ContactsUIDTimestamp(uid: "c1", timestamp: 1608700784336),
        ContactsUIDTimestamp(uid: "c2", timestamp: 1608700782848)
    ])
    let nestedTimestamps: [String: Any] = [
        "uids": [1, 2],
        "timestamps": ["1": "300", "2": 400]
    ]
    checkEqual("T18 parse nested timestamps map with numeric uids", ContactsPacketCodec.parseUIDTimestamps(body: nestedTimestamps), [
        ContactsUIDTimestamp(uid: "1", timestamp: 300),
        ContactsUIDTimestamp(uid: "2", timestamp: 400)
    ])
    let mappedUIDs: [String: Any] = ["uids": ["u1": "500", "u2": 600]]
    checkEqual("T18 parse map-shaped uids/timestamps", ContactsPacketCodec.parseUIDTimestamps(body: mappedUIDs), [
        ContactsUIDTimestamp(uid: "u1", timestamp: 500),
        ContactsUIDTimestamp(uid: "u2", timestamp: 600)
    ])
    let alignedTimestamps: [String: Any] = ["uids": ["a", "b"], "timestamps": [700, "800"]]
    checkEqual("T18 parse aligned timestamps array", ContactsPacketCodec.parseUIDTimestamps(body: alignedTimestamps), [
        ContactsUIDTimestamp(uid: "a", timestamp: 700),
        ContactsUIDTimestamp(uid: "b", timestamp: 800)
    ])
    let mapOnlyTimestamps: [String: Any] = ["timestamps": ["z": 900]]
    checkEqual("T18 parse timestamps map without uids", ContactsPacketCodec.parseUIDTimestamps(body: mapOnlyTimestamps), [
        ContactsUIDTimestamp(uid: "z", timestamp: 900)
    ])
    let booleanTimestamp: [String: Any] = ["uids": ["a"], "a": true]
    checkEqual("T18 reject boolean timestamp", ContactsPacketCodec.parseUIDTimestamps(body: booleanTimestamp), [])
    let malformedTimestamp: [String: Any] = ["uids": ["a", "b"], "a": "nope", "b": 10]
    checkEqual("T18 skip malformed timestamp entries", ContactsPacketCodec.parseUIDTimestamps(body: malformedTimestamp), [
        ContactsUIDTimestamp(uid: "b", timestamp: 10)
    ])

    checkEqual(
        "T18 requested uids array tolerant of numbers/duplicates",
        ContactsPacketCodec.parseRequestedUIDs(body: ["uids": ["a", 2, "a", "", " b "] as [Any]]),
        ["a", "2", "b"]
    )
    checkEqual(
        "T18 requested uids map shape",
        ContactsPacketCodec.parseRequestedUIDs(body: ["uids": ["u1": true, "u2": 123]]),
        ["u1", "u2"]
    )
    checkEqual(
        "T18 requested single uid string",
        ContactsPacketCodec.parseRequestedUIDs(body: ["uids": "solo"]),
        ["solo"]
    )
    checkEqual(
        "T18 requested uids map fallback keys",
        ContactsPacketCodec.parseRequestedUIDs(body: ["uid1": true, "uid2": 1]),
        ["uid1", "uid2"]
    )
    checkEqual("T18 requested uids empty body", ContactsPacketCodec.parseRequestedUIDs(body: [:]), [])

    let vcardBody = ContactsPacketCodec.responseVCardsBody(entries: [
        ContactsVCardEntry(uid: "c2", vcard: vcardBob),
        ContactsVCardEntry(uid: "c1", vcard: vcardAlice)
    ])
    checkEqual("T18 response vcards uids sorted", vcardBody["uids"] as? [String], ["c1", "c2"])
    checkEqual("T18 response vcard body flattens uid", vcardBody["c1"] as? String, vcardAlice)
    checkEqual("T18 response vcard body roundtrip", ContactsPacketCodec.parseVCards(body: vcardBody), [
        ContactsVCardEntry(uid: "c1", vcard: vcardAlice),
        ContactsVCardEntry(uid: "c2", vcard: vcardBob)
    ])
    let nestedVCardBody = ContactsPacketCodec.responseVCardsBody(
        entries: [ContactsVCardEntry(uid: "c1", vcard: vcardAlice)],
        nested: true
    )
    check("T18 nested vcard body uses vcards map", nestedVCardBody["vcards"] is [String: String])
    checkEqual("T18 nested vcard body roundtrip", ContactsPacketCodec.parseVCards(body: nestedVCardBody), [
        ContactsVCardEntry(uid: "c1", vcard: vcardAlice)
    ])
    let nestedVCardsMap: [String: Any] = ["uids": ["c1"], "vcards": ["c1": vcardAlice]]
    checkEqual("T18 parse nested vcards map", ContactsPacketCodec.parseVCards(body: nestedVCardsMap), [
        ContactsVCardEntry(uid: "c1", vcard: vcardAlice)
    ])
    let alignedVCards: [String: Any] = [
        "uids": ["c1", "c2"],
        "vcards": [vcardAlice, vcardBob]
    ]
    checkEqual("T18 parse aligned vcards array", ContactsPacketCodec.parseVCards(body: alignedVCards), [
        ContactsVCardEntry(uid: "c1", vcard: vcardAlice),
        ContactsVCardEntry(uid: "c2", vcard: vcardBob)
    ])
    let dictVCards: [String: Any] = [
        "vcards": [["uid": "c1", "vcard": vcardAlice]]
    ]
    checkEqual("T18 parse vcards array of objects", ContactsPacketCodec.parseVCards(body: dictVCards), [
        ContactsVCardEntry(uid: "c1", vcard: vcardAlice)
    ])
    let flatVCards: [String: Any] = ["c1": vcardAlice]
    checkEqual("T18 parse flat vcards without uids", ContactsPacketCodec.parseVCards(body: flatVCards), [
        ContactsVCardEntry(uid: "c1", vcard: vcardAlice)
    ])
    let malformedVCards: [String: Any] = ["uids": ["c1", "c2"], "c1": "", "c2": vcardAlice]
    checkEqual("T18 skip empty vcards", ContactsPacketCodec.parseVCards(body: malformedVCards), [
        ContactsVCardEntry(uid: "c2", vcard: vcardAlice)
    ])
}

// MARK: - T19 (US-10/US-11): denied-permission policy, paired-only scope and enrichment

private func testContactsPolicyAndEnrichment() {
    print("\nT19 — contacts permission policy, paired-only scope and name enrichment (US-10/US-11)")
    checkEqual(
        "T19 unpaired authorized timestamps request ignored",
        ContactsRequestPolicy.decision(isPaired: false, authorization: .authorized, request: .allUIDTimestamps),
        .ignoreUnpaired
    )
    checkEqual(
        "T19 unpaired authorized vcards request ignored",
        ContactsRequestPolicy.decision(isPaired: false, authorization: .authorized, request: .vCards),
        .ignoreUnpaired
    )
    checkEqual(
        "T19 paired denied returns empty safe response",
        ContactsRequestPolicy.decision(isPaired: true, authorization: .denied, request: .allUIDTimestamps),
        .respondEmpty
    )
    checkEqual(
        "T19 paired restricted returns empty safe response",
        ContactsRequestPolicy.decision(isPaired: true, authorization: .restricted, request: .vCards),
        .respondEmpty
    )
    checkEqual(
        "T19 paired notDetermined responds empty and never prompts remotely",
        ContactsRequestPolicy.decision(isPaired: true, authorization: .notDetermined, request: .allUIDTimestamps),
        .respondEmpty
    )
    checkEqual(
        "T19 paired authorized serves data",
        ContactsRequestPolicy.decision(isPaired: true, authorization: .authorized, request: .allUIDTimestamps),
        .serveData
    )

    let vcard = "BEGIN:VCARD\nVERSION:3.0\nFN:Alice\nTEL:+34612345678\nEND:VCARD"
    let snapshot = ContactsSnapshotBuilder.build(contacts: [
        ContactsRawContact(
            uid: "uid-a",
            vcard: vcard,
            displayName: "Alice",
            phoneNumbers: ["+34 612 345 678"]
        )
    ], nowMillis: 1_000)
    checkEqual(
        "T19 unpaired timestamps response is nil",
        ContactsResponsePolicy.uidTimestamps(isPaired: false, authorization: .authorized, snapshot: snapshot),
        nil
    )
    checkEqual(
        "T19 denied timestamps response carries no data",
        ContactsResponsePolicy.uidTimestamps(isPaired: true, authorization: .denied, snapshot: snapshot),
        []
    )
    checkEqual(
        "T19 restricted vcards response carries no data",
        ContactsResponsePolicy.vCards(
            requestedUIDs: ["uid-a"],
            isPaired: true,
            authorization: .restricted,
            snapshot: snapshot
        ),
        []
    )
    checkEqual(
        "T19 notDetermined response never exposes contacts",
        ContactsResponsePolicy.vCards(
            requestedUIDs: ["uid-a"],
            isPaired: true,
            authorization: .notDetermined,
            snapshot: snapshot
        ),
        []
    )
    checkEqual(
        "T19 unpaired vcards response is nil",
        ContactsResponsePolicy.vCards(
            requestedUIDs: ["uid-a"],
            isPaired: false,
            authorization: .authorized,
            snapshot: snapshot
        ),
        nil
    )
    checkEqual(
        "T19 authorized vcards response filters requested uids",
        ContactsResponsePolicy.vCards(
            requestedUIDs: ["uid-a", "missing"],
            isPaired: true,
            authorization: .authorized,
            snapshot: snapshot
        ),
        [ContactsVCardEntry(uid: "uid-a", vcard: vcard)]
    )
    checkEqual(
        "T19 authorized timestamps response returns snapshot",
        ContactsResponsePolicy.uidTimestamps(
            isPaired: true,
            authorization: .authorized,
            snapshot: snapshot
        ),
        [ContactsUIDTimestamp(uid: "uid-a", timestamp: 1_000)]
    )

    let index = ContactsPhoneIndex(contacts: [("Alice", ["+34 612 345 678"])])
    checkEqual(
        "T19 notification phone title enriched",
        ContactTitleEnrichment.enrichedTitle("+34 612 345 678") { index.displayName(for: $0) },
        "Alice"
    )
    checkEqual(
        "T19 notification national title enriched",
        ContactTitleEnrichment.enrichedTitle("612345678") { index.displayName(for: $0) },
        "Alice"
    )
    checkEqual(
        "T19 notification unknown number keeps number",
        ContactTitleEnrichment.enrichedTitle("+34 699 999 999") { index.displayName(for: $0) },
        "+34 699 999 999"
    )
    checkEqual(
        "T19 notification non-phone title unchanged",
        ContactTitleEnrichment.enrichedTitle("Order 1234567") { index.displayName(for: $0) },
        "Order 1234567"
    )
    checkEqual(
        "T19 notification contact name title unchanged",
        ContactTitleEnrichment.enrichedTitle("Alice") { index.displayName(for: $0) },
        "Alice"
    )
    checkEqual(
        "T19 notification empty title unchanged",
        ContactTitleEnrichment.enrichedTitle("") { index.displayName(for: $0) },
        ""
    )

    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    var smsStore = SMSDataStore()
    _ = smsStore.addOutgoingMessage(
        deviceId: "A",
        threadId: 1,
        phoneNumber: "+34 612 345 678",
        body: "hola",
        now: t0
    )
    _ = smsStore.addOutgoingMessage(
        deviceId: "B",
        threadId: 2,
        phoneNumber: "+1 (555) 010-9999",
        body: "hey",
        now: t0
    )
    check(
        "T19 SMS conversation enrichment reports change",
        smsStore.applyContactNames { index.displayName(for: $0) }
    )
    let enrichedA = smsStore.conversations(for: "A").first
    checkEqual("T19 SMS matched conversation uses contact name", enrichedA?.name, "Alice")
    checkEqual("T19 SMS conversation keeps raw phone number", enrichedA?.phoneNumber, "+34 612 345 678")
    checkEqual("T19 SMS matched marker stored", enrichedA?.contactMatchedName, "Alice")
    let unknownB = smsStore.conversations(for: "B").first
    checkEqual("T19 SMS unknown conversation keeps number", unknownB?.name, "+1 (555) 010-9999")
    checkEqual("T19 SMS unknown has no matched marker", unknownB?.contactMatchedName, nil)
    check(
        "T19 repeated SMS enrichment is idempotent",
        !smsStore.applyContactNames { index.displayName(for: $0) }
    )

    let changedIndex = ContactsPhoneIndex(contacts: [("Alicia", ["+34 612 345 678"])])
    check(
        "T19 changed contact updates SMS conversation",
        smsStore.applyContactNames { changedIndex.displayName(for: $0) }
    )
    checkEqual("T19 SMS conversation shows updated contact name", smsStore.conversations(for: "A").first?.name, "Alicia")
    check(
        "T19 removed contact/revoked access reverts SMS name",
        smsStore.applyContactNames { _ in nil }
    )
    checkEqual("T19 SMS conversation reverts to number", smsStore.conversations(for: "A").first?.name, "+34 612 345 678")
    checkEqual("T19 SMS matched marker cleared", smsStore.conversations(for: "A").first?.contactMatchedName, nil)
    checkEqual("T19 SMS unknown conversation unaffected", smsStore.conversations(for: "B").first?.name, "+1 (555) 010-9999")

    let ambiguousIndex = ContactsPhoneIndex(contacts: [
        ("Ana", ["+34 612 345 678"]),
        ("Ben", ["+1 612 345 678"])
    ])
    checkEqual(
        "T19 ambiguous SMS number never gets wrong name",
        ContactTitleEnrichment.enrichedTitle("612345678") { ambiguousIndex.displayName(for: $0) },
        "612345678"
    )
    var ambiguousStore = SMSDataStore()
    _ = ambiguousStore.addOutgoingMessage(
        deviceId: "X",
        threadId: 1,
        phoneNumber: "612345678",
        body: "hola",
        now: t0
    )
    check(
        "T19 ambiguous SMS enrichment makes no change",
        !ambiguousStore.applyContactNames { ambiguousIndex.displayName(for: $0) }
    )
    checkEqual("T19 ambiguous SMS conversation keeps number", ambiguousStore.conversations(for: "X").first?.name, "612345678")

    var isolatedStore = SMSDataStore()
    _ = isolatedStore.addOutgoingMessage(
        deviceId: "A",
        threadId: 1,
        phoneNumber: "+34 612 345 678",
        body: "a",
        now: t0
    )
    _ = isolatedStore.addOutgoingMessage(
        deviceId: "B",
        threadId: 2,
        phoneNumber: "+34 612 345 678",
        body: "b",
        now: t0
    )
    check(
        "T19 targeted SMS enrichment updates device A only",
        isolatedStore.applyContactNames(deviceId: "A") { _ in "Alice" }
    )
    checkEqual("T19 device A conversation enriched", isolatedStore.conversations(for: "A").first?.name, "Alice")
    checkEqual("T19 device B conversation untouched", isolatedStore.conversations(for: "B").first?.name, "+34 612 345 678")
    checkEqual("T19 device B marker untouched", isolatedStore.conversations(for: "B").first?.contactMatchedName, nil)

    var incomingStore = SMSDataStore()
    _ = incomingStore.processMessages([[
        "id": 1,
        "thread_id": 10,
        "address": "+34 612 345 678",
        "body": "hola",
        "date": t0.timeIntervalSince1970 * 1000,
        "type": 1,
        "read": true,
        "contactName": "Phone Name"
    ] as [String: Any]], deviceId: "A", now: t0)
    checkEqual("T19 phone-provided name baseline", incomingStore.conversations(for: "A").first?.name, "Phone Name")
    check(
        "T19 local contact overrides phone-provided name",
        incomingStore.applyContactNames { _ in "Mac Contact" }
    )
    checkEqual("T19 incoming SMS conversation uses Mac contact name", incomingStore.conversations(for: "A").first?.name, "Mac Contact")
}

// MARK: - T20 (US-09): connectivity report parsing and per-device state

private func testConnectivityReport() {
    print("\nT20 — connectivity report parsing and per-device state (US-09)")
    let flat = ConnectivityReportParser.parse(["networkType": "5G", "signalStrength": 4])
    checkEqual("T20 flat network type parsed", flat.networkType, "5G")
    checkEqual("T20 flat signal strength parsed", flat.signalStrength, 4)
    check("T20 flat report is not empty", !flat.isEmpty)

    let nestedPayload: [String: Any] = ["networkType": "LTE", "signalStrength": 3]
    let nested = ConnectivityReportParser.parse(["signalStrength": nestedPayload])
    checkEqual("T20 nested network type parsed", nested.networkType, "LTE")
    checkEqual("T20 nested signal strength parsed", nested.signalStrength, 3)

    let nestedStrings: [String: Any] = ["networkType": "  WiFi  ", "signalStrength": " 2 "]
    let parsedStrings = ConnectivityReportParser.parse(["signalStrength": nestedStrings])
    checkEqual("T20 nested network type is trimmed", parsedStrings.networkType, "WiFi")
    checkEqual("T20 nested string signal strength parsed", parsedStrings.signalStrength, 2)

    let nestedStrengthFallback: [String: Any] = ["networkType": "HSPA", "strength": 1]
    let fallbackKey = ConnectivityReportParser.parse(["signal_strength": nestedStrengthFallback])
    checkEqual("T20 nested strength alias parsed", fallbackKey.signalStrength, 1)
    checkEqual("T20 nested network type alias container parsed", fallbackKey.networkType, "HSPA")

    let flatNetworkNestedStrength: [String: Any] = ["signalStrength": 2]
    let mixed = ConnectivityReportParser.parse([
        "networkType": "Edge",
        "signalStrength": flatNetworkNestedStrength
    ])
    checkEqual("T20 flat network type combined with nested strength", mixed.networkType, "Edge")
    checkEqual("T20 nested signal strength under nested dict", mixed.signalStrength, 2)

    let zeroStrength = ConnectivityReportParser.parse(["signalStrength": 0])
    checkEqual("T20 zero signal strength is a valid value", zeroStrength.signalStrength, 0)
    check("T20 report with only valid strength is not empty", !zeroStrength.isEmpty)

    let typeOnly = ConnectivityReportParser.parse(["networkType": "Ethernet"])
    checkEqual("T20 type-only report keeps network type", typeOnly.networkType, "Ethernet")
    checkEqual("T20 type-only report does not invent strength", typeOnly.signalStrength, nil)
    let strengthOnly = ConnectivityReportParser.parse(["signalStrength": 5])
    checkEqual("T20 strength-only report does not invent network type", strengthOnly.networkType, nil)
    checkEqual("T20 strength-only report keeps strength", strengthOnly.signalStrength, 5)

    let empty = ConnectivityReportParser.parse([:])
    check("T20 empty body produces empty report", empty.isEmpty)
    checkEqual("T20 empty body has nil network type", empty.networkType, nil)
    checkEqual("T20 empty body has nil strength", empty.signalStrength, nil)

    let malformed: [[String: Any]] = [
        ["signalStrength": true],
        ["signalStrength": -1],
        ["signalStrength": 6],
        ["signalStrength": 2.5],
        ["signalStrength": "abc"],
        ["signalStrength": ""],
        ["networkType": 5],
        ["networkType": "   "],
        ["networkType": true],
        ["networkType": NSNull()],
        ["signalStrength": NSNull()],
        ["signalStrength": ["networkType": 12, "signalStrength": "nope"]],
        ["signalStrength": ["nested": "garbage"]]
    ]
    for (index, body) in malformed.enumerated() {
        let parsed = ConnectivityReportParser.parse(body)
        check(
            "T20 malformed body \(index) produces empty report",
            parsed.isEmpty,
            "got \(parsed)"
        )
    }
    let longType = String(repeating: "x", count: ConnectivityReportParser.maxNetworkTypeLength + 1)
    check("T20 overly long network type is ignored", ConnectivityReportParser.parse(["networkType": longType]).isEmpty)

    let t1 = Date(timeIntervalSince1970: 1_800_002_000)
    let t2 = t1.addingTimeInterval(10)
    var state = ConnectivityDeviceState()
    checkEqual("T20 state starts with unknown network", state.networkType, nil)
    checkEqual("T20 state starts with unknown strength", state.signalStrength, nil)
    checkEqual("T20 state starts without timestamp", state.lastUpdated, nil)
    check("T20 valid report applies to state", state.apply(flat, at: t1))
    checkEqual("T20 state stores network type", state.networkType, "5G")
    checkEqual("T20 state stores strength", state.signalStrength, 4)
    checkEqual("T20 state stores lastUpdated", state.lastUpdated, t1)
    check("T20 empty report is ignored", !state.apply(ConnectivityReport(networkType: nil, signalStrength: nil), at: t2))
    checkEqual("T20 empty report keeps network type", state.networkType, "5G")
    checkEqual("T20 empty report keeps strength", state.signalStrength, 4)
    checkEqual("T20 empty report keeps timestamp", state.lastUpdated, t1)
    check("T20 partial report applies", state.apply(ConnectivityReport(networkType: "WiFi", signalStrength: nil), at: t2))
    checkEqual("T20 partial report updates network type", state.networkType, "WiFi")
    checkEqual("T20 partial report preserves previous strength", state.signalStrength, 4)
    checkEqual("T20 partial report updates timestamp", state.lastUpdated, t2)

    var stateA = ConnectivityDeviceState()
    var stateB = ConnectivityDeviceState()
    stateA.apply(ConnectivityReport(networkType: "5G", signalStrength: 4), at: t1)
    stateB.apply(ConnectivityReport(networkType: "2G", signalStrength: 1), at: t1)
    checkEqual("T20 device A state isolated", stateA.networkType, "5G")
    checkEqual("T20 device B state isolated", stateB.networkType, "2G")
    checkEqual("T20 device A strength isolated", stateA.signalStrength, 4)
    checkEqual("T20 device B strength isolated", stateB.signalStrength, 1)
}

// MARK: - T21 (US-08): lock strategy decision, fallback and paired-only policy

private func testLockDevicePolicy() {
    print("\nT21 — lock strategy decision/fallback and paired-only policy (US-08)")
    checkEqual(
        "T21 preferred mechanism uses SecurityAgent when available",
        LockStrategyPolicy.preferred(securityAgentAvailable: true, accessibilityGranted: false),
        .securityAgent
    )
    checkEqual(
        "T21 SecurityAgent stays preferred with Accessibility",
        LockStrategyPolicy.preferred(securityAgentAvailable: true, accessibilityGranted: true),
        .securityAgent
    )
    checkEqual(
        "T21 fallback uses synthetic shortcut with Accessibility",
        LockStrategyPolicy.preferred(securityAgentAvailable: false, accessibilityGranted: true),
        .syntheticShortcut
    )
    checkEqual(
        "T21 no mechanism reports accessibility failure",
        LockStrategyPolicy.preferred(securityAgentAvailable: false, accessibilityGranted: false),
        .unavailable(.accessibilityPermissionRequired)
    )
    checkEqual(
        "T21 runtime fallback uses synthetic shortcut with Accessibility",
        LockStrategyPolicy.fallback(accessibilityGranted: true),
        .syntheticShortcut
    )
    checkEqual(
        "T21 runtime fallback without Accessibility fails clearly",
        LockStrategyPolicy.fallback(accessibilityGranted: false),
        .unavailable(.accessibilityPermissionRequired)
    )

    checkEqual("T21 incoming lock from paired device locks Mac", LockRequestPolicy.incoming(isPaired: true), .lockLocal)
    checkEqual("T21 incoming lock from unpaired device is ignored", LockRequestPolicy.incoming(isPaired: false), .ignoreUnpaired)
    checkEqual(
        "T21 outgoing phone lock requires paired and connected",
        LockRequestPolicy.outgoing(isPaired: true, isConnected: true),
        .sendRemoteLockRequest
    )
    checkEqual(
        "T21 outgoing phone lock ignored for unpaired device",
        LockRequestPolicy.outgoing(isPaired: false, isConnected: true),
        .ignoreUnpaired
    )
    checkEqual(
        "T21 outgoing phone lock rejected without connection",
        LockRequestPolicy.outgoing(isPaired: true, isConnected: false),
        .rejectNotConnected
    )

    checkEqual("T21 synthetic shortcut identified as lock method", LockAttemptResult.locked(.syntheticShortcut), .locked(.syntheticShortcut))
    checkEqual("T21 unpaired lock result is explicit", LockAttemptResult.ignoredUnpaired, .ignoredUnpaired)
    check(
        "T21 failure exposes a clear user message",
        !LockFailureReason.accessibilityPermissionRequired.userMessage.isEmpty
            && !LockFailureReason.eventSynthesisFailed.userMessage.isEmpty
            && !LockFailureReason.notConnected.userMessage.isEmpty
    )
}

// MARK: - T22 (US-07): find-device ring, cancel and volume restore state

private func testFindDeviceRingState() {
    print("\nT22 — find-device ring/cancel/volume-restore state (US-07)")
    let snapshot = OutputVolumeSnapshot(deviceID: 1, volume: 0.2, muted: false)
    var state = FindDeviceRingState()
    check("T22 starts not ringing", !state.isRinging)
    checkEqual("T22 stopping when idle is unchanged", state.stop(), .unchanged)
    check("T22 first request starts ring", state.start(restoreVolume: snapshot))
    check("T22 is ringing after start", state.isRinging)
    checkEqual("T22 start records volume snapshot", state.savedVolume, snapshot)
    check("T22 duplicate start is ignored", !state.start(restoreVolume: nil))
    checkEqual("T22 duplicate start keeps original snapshot", state.savedVolume, snapshot)
    checkEqual(
        "T22 second request stops and returns volume snapshot",
        state.stop(),
        .stopped(restoreVolume: snapshot)
    )
    check("T22 stop clears ringing", !state.isRinging)
    checkEqual("T22 stop clears saved snapshot", state.savedVolume, nil)
    checkEqual("T22 repeated stop is unchanged", state.stop(), .unchanged)

    var toggleState = FindDeviceRingState()
    checkEqual("T22 toggle off to on starts", toggleState.toggle(restoreVolume: snapshot), .started)
    checkEqual(
        "T22 toggle on to off stops with snapshot",
        toggleState.toggle(restoreVolume: nil),
        .stopped(restoreVolume: snapshot)
    )

    var noVolume = FindDeviceRingState()
    check("T22 start without volume change", noVolume.start(restoreVolume: nil))
    checkEqual("T22 stop without volume change returns nil snapshot", noVolume.stop(), .stopped(restoreVolume: nil))

    let muted = OutputVolumeSnapshot(deviceID: 2, volume: 0.1, muted: true)
    var mutedState = FindDeviceRingState()
    check("T22 muted start", mutedState.start(restoreVolume: muted))
    checkEqual("T22 muted snapshot restored on stop", mutedState.stop(), .stopped(restoreVolume: muted))
}

// MARK: - T23 (US-22): screensaver assertion ref-count and release

private func testScreensaverAssertionState() {
    print("\nT23 — screensaver assertion ref-count/release (US-22)")
    var ledger = ScreensaverAssertionLedger()
    check("T23 no assertion initially", !ledger.isActive)
    checkEqual("T23 initial count zero", ledger.activeCount, 0)
    checkEqual("T23 first begin creates assertion", ledger.begin(token: "deviceA"), .create)
    check("T23 active after first begin", ledger.isActive)
    checkEqual("T23 second begin ref-counts without recreating", ledger.begin(token: "deviceB"), .none)
    checkEqual("T23 active count tracks both tokens", ledger.activeCount, 2)
    checkEqual("T23 duplicate token does not double count", ledger.begin(token: "deviceA"), .none)
    checkEqual("T23 duplicate token keeps count", ledger.activeCount, 2)
    checkEqual("T23 ending one token keeps assertion", ledger.end(token: "deviceA"), .none)
    check("T23 still active with one token", ledger.isActive)
    checkEqual("T23 ending unknown token is ignored", ledger.end(token: "unknown"), .none)
    checkEqual("T23 ending last token releases assertion", ledger.end(token: "deviceB"), .release)
    check("T23 inactive after last end", !ledger.isActive)
    checkEqual("T23 end when empty is no-op", ledger.end(token: "deviceB"), .none)
    checkEqual("T23 empty token is ignored on begin", ledger.begin(token: ""), .none)
    checkEqual("T23 empty token does not activate", ledger.activeCount, 0)

    _ = ledger.begin(token: "deviceA")
    _ = ledger.begin(token: "deviceB")
    checkEqual("T23 releaseAll releases active assertion", ledger.endAll(), .release)
    check("T23 releaseAll clears active state", !ledger.isActive)
    checkEqual("T23 releaseAll on empty is no-op", ledger.endAll(), .none)
}

// MARK: - T24 (US-18): run command validation, CRUD and corruption-safe persistence

private func testRunCommandStoreValidationAndPersistence() {
    print("\nT24 — run command validation, CRUD and persistence (US-18)")

    let validAbsolute = RunCommand(name: "Echo", executable: "/bin/echo", arguments: ["hello"])
    check("T24 valid absolute command passes validation", RunCommandValidator.validate(validAbsolute) == nil)
    check(
        "T24 explicit absolute executable path is unchanged",
        RunCommandValidator.resolvedExecutablePath("/usr/bin/printf", homeDirectory: "/Users/test") == "/usr/bin/printf"
    )
    checkEqual(
        "T24 user-relative ~/ executable resolves against home",
        RunCommandValidator.resolvedExecutablePath("~/bin/tool", homeDirectory: "/Users/test"),
        "/Users/test/bin/tool"
    )
    checkEqual(
        "T24 user-relative ~/ executable with trailing home slash resolves",
        RunCommandValidator.resolvedExecutablePath("~/bin/tool", homeDirectory: "/Users/test/"),
        "/Users/test/bin/tool"
    )
    check(
        "T24 relative executable is rejected",
        RunCommandValidator.validate(RunCommand(name: "Echo", executable: "echo")) == .invalidExecutablePath
    )
    check(
        "T24 dot-relative executable is rejected",
        RunCommandValidator.validate(RunCommand(name: "Script", executable: "./script.sh")) == .invalidExecutablePath
    )
    check(
        "T24 other-user tilde executable is rejected",
        RunCommandValidator.validate(RunCommand(name: "Other", executable: "~root/bin/tool")) == .invalidExecutablePath
    )
    check(
        "T24 root-only executable path is rejected",
        RunCommandValidator.validate(RunCommand(name: "Root", executable: "/")) == .invalidExecutablePath
    )
    check(
        "T24 empty name is rejected",
        RunCommandValidator.validate(RunCommand(name: "   ", executable: "/bin/echo")) == .emptyName
    )
    check(
        "T24 empty executable is rejected",
        RunCommandValidator.validate(RunCommand(name: "Echo", executable: "  ")) == .emptyExecutable
    )
    check(
        "T24 NUL byte in name is rejected",
        RunCommandValidator.validate(RunCommand(name: "bad\0name", executable: "/bin/echo")) == .nullByteInName
    )
    check(
        "T24 NUL byte in executable is rejected",
        RunCommandValidator.validate(RunCommand(name: "Echo", executable: "/bin/echo\0x")) == .nullByteInExecutable
    )
    check(
        "T24 NUL byte in argument is rejected with index",
        RunCommandValidator.validate(
            RunCommand(name: "Echo", executable: "/bin/echo", arguments: ["ok", "bad\0arg"])
        ) == .nullByteInArgument(index: 1)
    )
    check(
        "T24 oversized name is rejected",
        RunCommandValidator.validate(
            RunCommand(name: String(repeating: "n", count: RunCommandLimits.maxNameBytes + 1), executable: "/bin/echo")
        ) == .nameTooLong(limit: RunCommandLimits.maxNameBytes)
    )
    check(
        "T24 oversized executable path is rejected",
        RunCommandValidator.validate(
            RunCommand(name: "Echo", executable: "/" + String(repeating: "e", count: RunCommandLimits.maxExecutableBytes))
        ) == .executableTooLong(limit: RunCommandLimits.maxExecutableBytes)
    )
    check(
        "T24 too many arguments are rejected",
        RunCommandValidator.validate(
            RunCommand(
                name: "Echo",
                executable: "/bin/echo",
                arguments: Array(repeating: "a", count: RunCommandLimits.maxArguments + 1)
            )
        ) == .tooManyArguments(limit: RunCommandLimits.maxArguments)
    )
    check(
        "T24 oversized single argument is rejected",
        RunCommandValidator.validate(
            RunCommand(
                name: "Echo",
                executable: "/bin/echo",
                arguments: [String(repeating: "a", count: RunCommandLimits.maxArgumentBytes + 1)]
            )
        ) == .argumentTooLong(index: 0, limit: RunCommandLimits.maxArgumentBytes)
    )
    let largeArguments = Array(
        repeating: String(repeating: "b", count: RunCommandLimits.maxArgumentBytes),
        count: (RunCommandLimits.maxTotalArgumentBytes / RunCommandLimits.maxArgumentBytes) + 1
    )
    check(
        "T24 total argument size cap is enforced",
        RunCommandValidator.validate(
            RunCommand(name: "Echo", executable: "/bin/echo", arguments: largeArguments)
        ) == .argumentsTooLarge(limit: RunCommandLimits.maxTotalArgumentBytes)
    )
    check(
        "T24 empty id is rejected",
        RunCommandValidator.validate(RunCommand(id: "", name: "Echo", executable: "/bin/echo")) == .emptyId
    )
    check(
        "T24 id with whitespace is rejected",
        RunCommandValidator.validate(RunCommand(id: "bad id", name: "Echo", executable: "/bin/echo")) == .invalidId
    )

    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("apfelbindung-runcommand-tests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let fileURL = tempDir.appendingPathComponent("commands.json")
    let home = "/Users/test"
    let store = RunCommandStore(fileURL: fileURL, homeDirectory: home)

    guard case .success(let added) = store.add(
        name: "  Echo  ",
        executable: "/bin/echo",
        arguments: ["hello; touch /tmp/never", "$HOME", "two words"],
        requiresConfirmation: false
    ) else {
        check("T24 valid command added to store", false)
        return
    }
    check("T24 generated command id is stable UUID", UUID(uuidString: added.id) != nil)
    checkEqual("T24 name is trimmed on add", added.name, "Echo")
    checkEqual(
        "T24 argument strings are preserved exactly",
        added.arguments,
        ["hello; touch /tmp/never", "$HOME", "two words"]
    )
    checkEqual("T24 list returns added command", store.all, [added])

    if case .failure(let error) = store.add(name: "Bad", executable: "echo") {
        checkEqual("T24 invalid add returns validation error", error, .validation(.invalidExecutablePath))
    } else {
        check("T24 invalid add is rejected", false)
    }
    checkEqual("T24 failed add leaves list unchanged", store.all.count, 1)

    guard case .success(let second) = store.add(
        name: "Confirm",
        executable: "~/bin/tool",
        arguments: ["--flag"],
        requiresConfirmation: true
    ) else {
        check("T24 tilde executable command accepted", false)
        return
    }
    checkEqual("T24 list exposes both commands in order", store.all.map { $0.id }, [added.id, second.id])
    checkEqual("T24 confirmation flag stored", second.requiresConfirmation, true)
    check("T24 persistence file created", FileManager.default.fileExists(atPath: fileURL.path))

    var edited = added
    edited.name = "Echo Updated"
    edited.arguments = ["one", "two"]
    edited.requiresConfirmation = true
    if case .success(let saved) = store.update(edited) {
        checkEqual("T24 update preserves stable id", saved.id, added.id)
        checkEqual("T24 update replaces name", saved.name, "Echo Updated")
        checkEqual("T24 update replaces exact arguments", saved.arguments, ["one", "two"])
        checkEqual("T24 update replaces confirmation flag", saved.requiresConfirmation, true)
    } else {
        check("T24 valid update succeeds", false)
    }
    let missing = RunCommand(id: "missing-id", name: "Ghost", executable: "/bin/echo")
    if case .failure(let error) = store.update(missing) {
        checkEqual("T24 update of unknown id fails", error, .notFound("missing-id"))
    } else {
        check("T24 update of unknown id rejected", false)
    }
    var invalidEdit = edited
    invalidEdit.executable = "relative/tool"
    if case .failure(let error) = store.update(invalidEdit) {
        checkEqual("T24 invalid update rejected", error, .validation(.invalidExecutablePath))
    } else {
        check("T24 invalid update rejected", false)
    }
    checkEqual("T24 rejected update leaves stored command intact", store.command(withId: edited.id)?.executable, "/bin/echo")
    if case .failure(let error) = store.add(RunCommand(id: added.id, name: "Dup", executable: "/bin/echo")) {
        checkEqual("T24 duplicate id rejected", error, .duplicateId(added.id))
    } else {
        check("T24 duplicate id rejected", false)
    }

    let reloaded = RunCommandStore(fileURL: fileURL, homeDirectory: home)
    checkEqual("T24 reload restores commands and stable ids", reloaded.all.map { $0.id }, store.all.map { $0.id })
    checkEqual("T24 reload restores exact arguments", reloaded.command(withId: added.id)?.arguments, ["one", "two"])
    checkEqual("T24 reload restores confirmation flag", reloaded.command(withId: second.id)?.requiresConfirmation, true)
    check("T24 remove existing command succeeds", reloaded.remove(id: added.id))
    check("T24 remove unknown command returns false", !reloaded.remove(id: "missing-id"))
    let afterRemove = RunCommandStore(fileURL: fileURL, homeDirectory: home)
    checkEqual("T24 removal is persisted", afterRemove.all.map { $0.id }, [second.id])

    let corruptURL = tempDir.appendingPathComponent("corrupt.json")
    do {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let corruptData = Data("{not valid json".utf8)
        try corruptData.write(to: corruptURL)
        let corruptStore = RunCommandStore(fileURL: corruptURL, homeDirectory: home)
        checkEqual("T24 corrupt file loads as empty list", corruptStore.all.count, 0)
        let preserved = try Data(contentsOf: corruptURL)
        checkEqual("T24 corrupt file is left untouched on load", preserved, corruptData)
    } catch {
        check("T24 corrupt file fixture prepared", false, "\(error)")
    }

    let salvageURL = tempDir.appendingPathComponent("salvage.json")
    do {
        let valid = RunCommand(id: "valid-1", name: "Valid", executable: "/bin/echo")
        let invalid = RunCommand(id: "invalid-1", name: "Invalid", executable: "echo")
        let duplicate = RunCommand(id: "valid-1", name: "Duplicate", executable: "/bin/echo")
        let data = try JSONEncoder().encode([valid, invalid, duplicate])
        try data.write(to: salvageURL)
        let salvaged = RunCommandStore(fileURL: salvageURL, homeDirectory: home)
        checkEqual("T24 invalid entries and duplicate ids are skipped on load", salvaged.all.map { $0.id }, ["valid-1"])
        checkEqual("T24 salvage keeps first duplicate entry", salvaged.all.first?.name, "Valid")
    } catch {
        check("T24 salvage fixture prepared", false, "\(error)")
    }

    let limitURL = tempDir.appendingPathComponent("limit.json")
    do {
        let many = (0..<RunCommandLimits.maxCommands).map { index in
            RunCommand(id: "cmd-\(index)", name: "Command \(index)", executable: "/bin/echo")
        }
        let data = try JSONEncoder().encode(many)
        try data.write(to: limitURL)
        let limitStore = RunCommandStore(fileURL: limitURL, homeDirectory: home)
        checkEqual("T24 store loads max command count", limitStore.all.count, RunCommandLimits.maxCommands)
        if case .failure(let error) = limitStore.add(name: "Overflow", executable: "/bin/echo") {
            checkEqual("T24 add above command cap rejected", error, .tooManyCommands(limit: RunCommandLimits.maxCommands))
        } else {
            check("T24 add above command cap rejected", false)
        }
        checkEqual("T24 rejected overflow leaves list at cap", limitStore.all.count, RunCommandLimits.maxCommands)
    } catch {
        check("T24 limit fixture prepared", false, "\(error)")
    }
}

// MARK: - T25 (US-18): list/request/output codec, policy, paired-only and confirmation gating

private func testRunCommandProtocolPolicyAndConfirmation() {
    print("\nT25 — run command protocol, policy and confirmation gating (US-18)")
    let safe = RunCommand(
        id: "safe-1",
        name: "List files",
        executable: "/bin/ls",
        arguments: ["-1"],
        requiresConfirmation: false
    )
    let destructive = RunCommand(
        id: "danger-1",
        name: "Clean cache",
        executable: "/bin/rm",
        arguments: ["-rf", ".build"],
        requiresConfirmation: true
    )
    let duplicateA = RunCommand(id: "dup-a", name: "Same", executable: "/bin/echo")
    let duplicateB = RunCommand(id: "dup-b", name: "Same", executable: "/bin/echo")
    let commands = [safe, destructive, duplicateA, duplicateB]

    let listBody = RunCommandPacketCodec.encodeListBody([safe, destructive])
    checkEqual("T25 Android list body sets canAddCommand false", listBody["canAddCommand"] as? Bool, false)
    guard let listJSON = listBody["commandList"] as? String,
          let listData = listJSON.data(using: .utf8),
          let decodedMap = try? JSONSerialization.jsonObject(with: listData) as? [String: [String: String]] else {
        check("T25 Android commandList is a JSON string map", false)
        return
    }
    checkEqual("T25 Android commandList maps id to name", decodedMap["safe-1"]?["name"], "List files")
    checkEqual("T25 Android commandList maps id to display command", decodedMap["safe-1"]?["command"], "/bin/ls -1")
    checkEqual("T25 Android commandList includes confirmation command", decodedMap["danger-1"]?["name"], "Clean cache")
    checkEqual(
        "T25 Android commandList round-trips through tolerant parser",
        RunCommandPacketCodec.parseListBody(listBody),
        [
            .init(id: "danger-1", name: "Clean cache"),
            .init(id: "safe-1", name: "List files")
        ]
    )
    checkEqual(
        "T25 direct commandList map with name/command objects is decoded",
        RunCommandPacketCodec.parseListBody([
            "commandList": [
                "b": ["name": "Bee", "command": "/bin/echo b"],
                "a": ["name": "Aye", "command": "/bin/echo a"]
            ]
        ]),
        [.init(id: "a", name: "Aye"), .init(id: "b", name: "Bee")]
    )
    checkEqual(
        "T25 display command string quotes spaces and shell metacharacters safely",
        RunCommandPacketCodec.displayCommandString(for: RunCommand(
            name: "Quoted",
            executable: "/bin/echo",
            arguments: ["hello world", "a;b", "it's"]
        )),
        "/bin/echo 'hello world' 'a;b' 'it'\\''s'"
    )
    checkEqual(
        "T25 nested commands map is decoded",
        RunCommandPacketCodec.parseListBody(["commands": ["b": "B", "a": "A"]]),
        [.init(id: "a", name: "A"), .init(id: "b", name: "B")]
    )
    checkEqual(
        "T25 commandlist array of objects is decoded tolerantly",
        RunCommandPacketCodec.parseListBody([
            "commandlist": [
                ["id": "x", "name": "X"],
                ["key": "y", "label": "Y"],
                ["name": "Missing id"],
                "garbage"
            ]
        ]),
        [.init(id: "x", name: "X"), .init(id: "y", name: "Y")]
    )
    checkEqual(
        "T25 flat list skips malformed and empty entries",
        RunCommandPacketCodec.parseListBody([
            "good": "Good",
            "number": 5,
            "empty": "   ",
            "null": NSNull()
        ]),
        [.init(id: "good", name: "Good")]
    )
    let oversizedName = String(repeating: "n", count: RunCommandPacketCodec.maxListNameBytes + 1)
    checkEqual(
        "T25 flat list skips control ids, oversized names and nested duplicates",
        RunCommandPacketCodec.parseListBody([
            "bad\u{0}id": "Bad",
            "long": oversizedName,
            "ok": "Okay"
        ]),
        [.init(id: "ok", name: "Okay")]
    )
    checkEqual(
        "T25 duplicate ids in tolerant array keep first",
        RunCommandPacketCodec.parseListBody([
            "commandlist": [
                ["id": "same", "name": "First"],
                ["id": "same", "name": "Second"]
            ]
        ]),
        [.init(id: "same", name: "First")]
    )

    checkEqual("T25 key request identifier parsed", RunCommandPacketCodec.parseRequestIdentifier(["key": "safe-1"]), "safe-1")
    checkEqual("T25 legacy command request identifier parsed", RunCommandPacketCodec.parseRequestIdentifier(["command": "safe-1"]), "safe-1")
    checkEqual("T25 Android request body parses as run", RunCommandPacketCodec.parseRequest(["key": " safe-1 "]), .run("safe-1"))
    checkEqual("T25 legacy request body parses as run", RunCommandPacketCodec.parseRequest(["command": "safe-1"]), .run("safe-1"))
    checkEqual("T25 requestCommandList parses", RunCommandPacketCodec.parseRequest(["requestCommandList": true]), .requestCommandList)
    checkEqual("T25 stop request parses", RunCommandPacketCodec.parseRequest(["stop": true]), .stop)
    checkEqual("T25 setup request parses", RunCommandPacketCodec.parseRequest(["setup": true]), .setup)
    checkEqual("T25 non-string key is invalid", RunCommandPacketCodec.parseRequest(["key": 5]), .invalid)
    checkEqual("T25 empty request body is invalid", RunCommandPacketCodec.parseRequest([:]), .invalid)
    check(
        "T25 control requests are not run identifiers",
        RunCommandPacketCodec.parseRequestIdentifier(["requestCommandList": true]) == nil
            && RunCommandPacketCodec.parseRequestIdentifier(["stop": true]) == nil
            && RunCommandPacketCodec.parseRequestIdentifier(["setup": true]) == nil
    )
    checkEqual(
        "T25 request identifier trims surrounding whitespace",
        RunCommandPacketCodec.parseRequestIdentifier(["command": "  safe-1  "]),
        "safe-1"
    )
    check("T25 non-string request identifier rejected", RunCommandPacketCodec.parseRequestIdentifier(["command": 1]) == nil)
    check("T25 missing request identifier rejected", RunCommandPacketCodec.parseRequestIdentifier([:]) == nil)
    check("T25 empty request identifier rejected", RunCommandPacketCodec.parseRequestIdentifier(["command": "  "]) == nil)
    check("T25 NUL in request identifier rejected", RunCommandPacketCodec.parseRequestIdentifier(["command": "a\0b"]) == nil)
    check(
        "T25 oversized request identifier rejected",
        RunCommandPacketCodec.parseRequestIdentifier(
            ["command": String(repeating: "a", count: RunCommandPacketCodec.maxIdentifierBytes + 1)]
        ) == nil
    )

    checkEqual(
        "T25 policy resolves configured id",
        RunCommandPolicy.decision(body: ["command": "safe-1"], commands: commands),
        .execute(safe)
    )
    checkEqual(
        "T25 policy resolves Android key request body",
        RunCommandPolicy.decision(body: ["key": "safe-1"], commands: commands),
        .execute(safe)
    )
    checkEqual(
        "T25 policy resolves configured name when unique",
        RunCommandPolicy.decision(body: ["command": "List files"], commands: commands),
        .execute(safe)
    )
    checkEqual(
        "T25 policy requires confirmation by id",
        RunCommandPolicy.decision(body: ["command": "danger-1"], commands: commands),
        .requireConfirmation(destructive)
    )
    checkEqual(
        "T25 policy requires confirmation by name",
        RunCommandPolicy.decision(body: ["command": "Clean cache"], commands: commands),
        .requireConfirmation(destructive)
    )
    checkEqual(
        "T25 unknown command is rejected",
        RunCommandPolicy.decision(body: ["command": "missing"], commands: commands),
        .rejectUnknown
    )
    checkEqual(
        "T25 ambiguous name is rejected",
        RunCommandPolicy.decision(body: ["command": "Same"], commands: commands),
        .rejectUnknown
    )
    checkEqual(
        "T25 malformed request is rejected without execution",
        RunCommandPolicy.decision(body: ["command": "a\0b"], commands: commands),
        .rejectInvalid
    )

    let t0 = Date(timeIntervalSince1970: 1_800_003_000)
    var state = RunCommandStateMachine(commands: commands)
    checkEqual(
        "T25 unpaired device request is ignored",
        state.handleRequest(isPaired: false, isConnected: true, body: ["command": "safe-1"], deviceId: "phone", now: t0),
        .ignoredUnpaired
    )
    checkEqual(
        "T25 disconnected device request is ignored",
        state.handleRequest(isPaired: true, isConnected: false, body: ["command": "safe-1"], deviceId: "phone", now: t0),
        .ignoredDisconnected
    )
    checkEqual(
        "T25 paired connected unknown command is rejected",
        state.handleRequest(isPaired: true, isConnected: true, body: ["command": "missing"], deviceId: "phone", now: t0),
        .rejectedUnknown
    )
    check("T25 ignored/rejected requests record no execution", state.lastOutcome == nil)
    check("T25 ignored/rejected requests leave no pending confirmation", state.pendingConfirmation == nil)
    checkEqual(
        "T25 requestCommandList handled without execution",
        state.handleRequest(isPaired: true, isConnected: true, body: ["requestCommandList": true], deviceId: "phone", now: t0),
        .requestCommandList
    )
    checkEqual(
        "T25 stop request handled",
        state.handleRequest(isPaired: true, isConnected: true, body: ["stop": true], deviceId: "phone", now: t0),
        .stopRequested
    )
    checkEqual(
        "T25 setup request ignored",
        state.handleRequest(isPaired: true, isConnected: true, body: ["setup": true], deviceId: "phone", now: t0),
        .setupIgnored
    )
    checkEqual(
        "T25 paired connected safe command executes",
        state.handleRequest(isPaired: true, isConnected: true, body: ["command": "safe-1"], deviceId: "phone", now: t0),
        .execute(safe)
    )
    checkEqual(
        "T25 paired connected key request executes",
        state.handleRequest(isPaired: true, isConnected: true, body: ["key": "safe-1"], deviceId: "phone", now: t0),
        .execute(safe)
    )

    let pendingHandling = state.handleRequest(
        isPaired: true,
        isConnected: true,
        body: ["command": "danger-1"],
        deviceId: "phone-A",
        now: t0
    )
    guard case .awaitingConfirmation(let pending) = pendingHandling else {
        check("T25 confirmation command awaits local confirmation", false)
        return
    }
    checkEqual("T25 pending confirmation records command id", pending.commandId, "danger-1")
    checkEqual("T25 pending confirmation records command name", pending.commandName, "Clean cache")
    checkEqual("T25 pending confirmation records device id", pending.deviceId, "phone-A")
    checkEqual("T25 pending confirmation records request date", pending.requestedAt, t0)
    checkEqual("T25 pending confirmation is observable", state.pendingConfirmation, pending)
    check("T25 confirmation command does not execute before confirmation", state.lastOutcome == nil)
    checkEqual(
        "T25 second confirmation request is rejected while pending",
        state.handleRequest(
            isPaired: true,
            isConnected: true,
            body: ["command": "danger-1"],
            deviceId: "phone-A",
            now: t0.addingTimeInterval(1)
        ),
        .rejectedConfirmationPending
    )
    checkEqual("T25 pending request is unchanged after rejection", state.pendingConfirmation, pending)

    let denied = state.resolvePending(allow: false)
    checkEqual("T25 deny cancels pending confirmation", denied, .cancelled(pending))
    check("T25 deny clears pending confirmation", state.pendingConfirmation == nil)
    check("T25 deny executes nothing", state.lastOutcome == nil)
    checkEqual("T25 resolving without pending is a no-op", state.resolvePending(allow: true), .noPending)

    _ = state.handleRequest(
        isPaired: true,
        isConnected: true,
        body: ["command": "danger-1"],
        deviceId: "phone-A",
        now: t0.addingTimeInterval(2)
    )
    checkEqual("T25 allow confirmed request executes exact command", state.resolvePending(allow: true), .execute(destructive))
    check("T25 allow clears pending confirmation", state.pendingConfirmation == nil)

    _ = state.handleRequest(
        isPaired: true,
        isConnected: true,
        body: ["command": "danger-1"],
        deviceId: "phone-A",
        now: t0.addingTimeInterval(3)
    )
    state.updateCommands([safe])
    check("T25 removing pending command clears pending confirmation", state.pendingConfirmation == nil)
    checkEqual("T25 resolving removed command is a no-op", state.resolvePending(allow: true), .noPending)

    var deviceA = RunCommandStateMachine(commands: [safe, destructive])
    var deviceB = RunCommandStateMachine(commands: [safe, destructive])
    _ = deviceA.handleRequest(
        isPaired: true,
        isConnected: true,
        body: ["command": "danger-1"],
        deviceId: "phone-A",
        now: t0
    )
    let outcomeA = RunCommandOutcome(
        commandId: "danger-1",
        exitCode: 0,
        stdout: "A",
        stderr: "",
        truncated: false,
        timedOut: false,
        cancelled: false,
        timeoutSeconds: 0
    )
    deviceA.recordOutcome(outcomeA)
    check("T25 device A pending confirmation stays isolated", deviceA.pendingConfirmation?.commandId == "danger-1")
    check("T25 device B has no pending confirmation", deviceB.pendingConfirmation == nil)
    check("T25 device B has no last outcome", deviceB.lastOutcome == nil)
    checkEqual(
        "T25 device B resolves its own safe request",
        deviceB.handleRequest(
            isPaired: true,
            isConnected: true,
            body: ["command": "safe-1"],
            deviceId: "phone-B",
            now: t0
        ),
        .execute(safe)
    )
    checkEqual("T25 device A last outcome stays scoped to A", deviceA.lastOutcome, outcomeA)
    check("T25 device B separately resolves no pending request", deviceB.resolvePending(allow: true) == .noPending)

    let failedOutcome = RunCommandOutcome(
        commandId: "danger-1",
        exitCode: 2,
        stdout: "out",
        stderr: "err",
        truncated: true,
        timedOut: false,
        cancelled: false,
        timeoutSeconds: 0
    )
    let startedBody = RunCommandPacketCodec.encodeStartedBody(
        commandDisplay: RunCommandPacketCodec.displayCommandString(for: destructive),
        executionId: 7
    )
    checkEqual("T25 started packet signals commandStarted", startedBody["commandStarted"] as? Bool, true)
    checkEqual("T25 started packet carries display command", startedBody["command"] as? String, "/bin/rm -rf .build")
    checkEqual("T25 started packet carries integer id", startedBody["id"] as? Int, 7)

    let outputBodies = RunCommandPacketCodec.encodeOutputBodies(outcome: failedOutcome, executionId: 7)
    checkEqual("T25 failed outcome emits stdout and stderr packets", outputBodies.count, 2)
    checkEqual("T25 stdout packet carries commandOutput flag", outputBodies.first?["commandOutput"] as? Bool, true)
    checkEqual("T25 stdout packet carries stdout lines", outputBodies.first?["stdout"] as? [String], ["out"])
    checkEqual("T25 stdout packet carries empty stderr", outputBodies.first?["stderr"] as? [String], [])
    checkEqual("T25 stdout packet carries integer id", outputBodies.first?["id"] as? Int, 7)
    checkEqual("T25 stderr packet carries stderr lines", outputBodies.last?["stderr"] as? [String], ["err"])
    checkEqual("T25 stderr packet carries empty stdout", outputBodies.last?["stdout"] as? [String], [])

    let failedFinished = RunCommandPacketCodec.encodeFinishedBody(outcome: failedOutcome, executionId: 7)
    checkEqual("T25 finished packet carries commandFinished flag", failedFinished["commandFinished"] as? Bool, true)
    checkEqual("T25 finished packet carries success false", failedFinished["success"] as? Bool, false)
    checkEqual("T25 finished packet carries exit code", failedFinished["exitCode"] as? Int, 2)
    checkEqual("T25 finished packet carries integer id", failedFinished["id"] as? Int, 7)
    check("T25 failed outcome is not success", !failedOutcome.succeeded)

    let manyLines = RunCommandOutcome(
        commandId: "many",
        exitCode: 0,
        stdout: (1...12).map { "out\($0)" }.joined(separator: "\n") + "\n",
        stderr: "err1\r\nerr2\n",
        truncated: false,
        timedOut: false,
        cancelled: false,
        timeoutSeconds: 0
    )
    let manyBodies = RunCommandPacketCodec.encodeOutputBodies(outcome: manyLines, executionId: 9)
    checkEqual("T25 output is chunked into 5-line packets", manyBodies.map { ($0["stdout"] as? [String])?.count ?? 0 }, [5, 5, 2, 0])
    checkEqual("T25 stderr chunk is split to 5 lines max", manyBodies.map { ($0["stderr"] as? [String])?.count ?? 0 }, [0, 0, 0, 2])
    checkEqual("T25 chunked stderr strips CRLF", manyBodies[3]["stderr"] as? [String], ["err1", "err2"])
    checkEqual("T25 chunked stdout keeps order", manyBodies[2]["stdout"] as? [String], ["out11", "out12"])
    checkEqual("T25 all chunks share execution id", Set(manyBodies.compactMap { $0["id"] as? Int }), Set([9]))
    checkEqual("T25 line chunker returns no packets for empty output", RunCommandPacketCodec.lineChunks("").count, 0)
    checkEqual("T25 line chunker handles maxLines cap", RunCommandPacketCodec.lineChunks("a\nb\nc", maxLines: 2), [["a", "b"], ["c"]])

    let timeoutOutcome = RunCommandOutcome(
        commandId: "slow-1",
        exitCode: RunCommandExitCodes.timedOut,
        stdout: "slow",
        stderr: "",
        truncated: false,
        timedOut: true,
        cancelled: false,
        timeoutSeconds: 30
    )
    let timeoutBody = RunCommandPacketCodec.encodeFinishedBody(outcome: timeoutOutcome, executionId: 8)
    checkEqual("T25 timed out finished packet sends timeout exit code", timeoutBody["exitCode"] as? Int, 124)
    checkEqual("T25 timed out finished packet is not success", timeoutBody["success"] as? Bool, false)
    check("T25 timed out outcome is never success", !timeoutOutcome.succeeded)

    let deniedOutcome = RunCommandOutcome.cancelledByUser(commandId: "danger-1")
    checkEqual("T25 denied confirmation uses cancelled exit code", deniedOutcome.exitCode, RunCommandExitCodes.cancelledByUser)
    check("T25 denied confirmation is never success", !deniedOutcome.succeeded)
    check("T25 denied confirmation output is explicit", deniedOutcome.outputText.contains("cancelled"))
    let deniedBody = RunCommandPacketCodec.encodeFinishedBody(outcome: deniedOutcome, executionId: 10)
    checkEqual("T25 denied confirmation finished packet is not success", deniedBody["success"] as? Bool, false)
    checkEqual("T25 denied confirmation finished packet carries cancelled exit code", deniedBody["exitCode"] as? Int, -2)
    let removedOutcome = RunCommandOutcome.notConfigured(commandId: "danger-1")
    checkEqual("T25 removed command uses not-configured code", removedOutcome.exitCode, RunCommandExitCodes.notConfigured)
    check("T25 removed command is never success", !removedOutcome.succeeded)
    let removedBody = RunCommandPacketCodec.encodeFinishedBody(outcome: removedOutcome, executionId: 11)
    checkEqual("T25 removed command finished packet is not success", removedBody["success"] as? Bool, false)
    checkEqual("T25 removed command finished packet carries not-configured code", removedBody["exitCode"] as? Int, -3)

    var generator = RunCommandExecutionIDGenerator()
    checkEqual("T25 execution id generator increments", [generator.allocate(), generator.allocate(), generator.allocate()], [1, 2, 3])
}

// MARK: - T26 (US-18): exact args/no shell, output bounds, exit codes and timeout

private func testRunCommandExecution() {
    print("\nT26 — run command exact args, no shell, truncation, exit codes and timeout (US-18)")
    let weirdArguments = [
        "hello; touch /tmp/apfelbindung-pwned",
        "$(echo pwned)",
        "`id`",
        "*",
        "a b",
        "line1\nline2",
        "~"
    ]
    guard let spec = RunCommandProcessSpec.make(
        for: RunCommand(name: "Echo", executable: "/bin/echo", arguments: weirdArguments),
        homeDirectory: "/Users/test"
    ) else {
        check("T26 process spec builds from valid command", false)
        return
    }
    checkEqual("T26 process spec uses exact executable URL", spec.executableURL.path, "/bin/echo")
    checkEqual("T26 process spec preserves exact argument strings", spec.arguments, weirdArguments)
    checkEqual("T26 process spec does not add arguments", spec.arguments.count, weirdArguments.count)
    check(
        "T26 process spec never selects a shell",
        !["sh", "bash", "zsh"].contains(spec.executableURL.lastPathComponent)
    )
    check("T26 process spec does not inject -c", !spec.arguments.contains("-c"))
    check(
        "T26 process spec rejects relative executable",
        RunCommandProcessSpec.make(for: RunCommand(name: "Bad", executable: "echo")) == nil
    )
    checkEqual(
        "T26 process spec expands ~/ executable",
        RunCommandProcessSpec.make(
            for: RunCommand(name: "Tool", executable: "~/bin/tool"),
            homeDirectory: "/Users/test"
        )?.executableURL.path,
        "/Users/test/bin/tool"
    )

    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("apfelbindung-runcommand-exec-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let markerURL = tempDir.appendingPathComponent("shell-would-create-this")
    let literalArgs = [
        "hello; touch \(markerURL.path)",
        "$(echo pwned)",
        "`id`",
        "*",
        "two words"
    ]
    let literalSpec = RunCommandProcessSpec(executableURL: URL(fileURLWithPath: "/bin/echo"), arguments: literalArgs)
    let literalOutcome = RunCommandProcessRunner.run(spec: literalSpec, commandId: "literal-1", timeout: 5)
    checkEqual("T26 echo process exits zero", literalOutcome.exitCode, 0)
    checkEqual("T26 echo process captures exact literal arguments", literalOutcome.stdout, literalArgs.joined(separator: " ") + "\n")
    check("T26 shell metacharacters are not interpreted", !literalOutcome.stdout.contains("\npwned"))
    check("T26 shell redirection did not create a file", !FileManager.default.fileExists(atPath: markerURL.path))
    check("T26 successful process is reported as success", literalOutcome.succeeded)
    checkEqual("T26 successful process has no stderr", literalOutcome.stderr, "")
    check("T26 successful process is not truncated", !literalOutcome.truncated)
    check("T26 successful process is not timed out", !literalOutcome.timedOut)

    let falseSpec = RunCommandProcessSpec(executableURL: URL(fileURLWithPath: "/usr/bin/false"), arguments: [])
    let falseOutcome = RunCommandProcessRunner.run(spec: falseSpec, commandId: "false-1", timeout: 5)
    checkEqual("T26 non-zero process exit code preserved", falseOutcome.exitCode, 1)
    check("T26 non-zero exit is not success", !falseOutcome.succeeded)

    let missingURL = tempDir.appendingPathComponent("missing-file")
    let stderrSpec = RunCommandProcessSpec(executableURL: URL(fileURLWithPath: "/bin/cat"), arguments: [missingURL.path])
    let stderrOutcome = RunCommandProcessRunner.run(spec: stderrSpec, commandId: "stderr-1", timeout: 5)
    check("T26 stderr process fails with non-zero exit", stderrOutcome.exitCode != 0)
    check("T26 stderr is captured", !stderrOutcome.stderr.isEmpty)
    check("T26 failure output includes stderr", stderrOutcome.outputText.contains(stderrOutcome.stderr.trimmingCharacters(in: .whitespacesAndNewlines)))
    check("T26 failure is not success", !stderrOutcome.succeeded)
    checkEqual(
        "T26 failure output packet includes exit code",
        RunCommandProcessCodecHelper.exitCode(in: stderrOutcome),
        Int(stderrOutcome.exitCode)
    )

    let missingExecutableSpec = RunCommandProcessSpec(
        executableURL: URL(fileURLWithPath: "/nonexistent/apfelbindung-no-such-binary"),
        arguments: []
    )
    let launchOutcome = RunCommandProcessRunner.run(spec: missingExecutableSpec, commandId: "launch-1", timeout: 5)
    checkEqual("T26 launch failure uses launch-failed exit code", launchOutcome.exitCode, RunCommandExitCodes.launchFailed)
    check("T26 launch failure is not success", !launchOutcome.succeeded)
    check("T26 launch failure reports an error", !launchOutcome.stderr.isEmpty)

    let buffer = RunCommandOutputBuffer(maxBytes: 5)
    buffer.append(Data("abc".utf8))
    checkEqual("T26 buffer stores bytes under limit", buffer.byteCount, 3)
    check("T26 buffer not truncated under limit", !buffer.isTruncated)
    buffer.append(Data("defg".utf8))
    checkEqual("T26 buffer stays bounded at limit", buffer.byteCount, 5)
    check("T26 buffer reports truncation", buffer.isTruncated)
    checkEqual("T26 buffer keeps first bytes", buffer.string, "abcde")
    buffer.append(Data("more".utf8))
    checkEqual("T26 later chunks do not grow bounded buffer", buffer.byteCount, 5)
    checkEqual("T26 later chunks do not alter bytes", buffer.string, "abcde")
    let snapshot = buffer.snapshot()
    checkEqual("T26 buffer snapshot exposes bounded data", snapshot.data, Data("abcde".utf8))
    check("T26 buffer snapshot exposes truncation", snapshot.truncated)
    let zeroBuffer = RunCommandOutputBuffer(maxBytes: 0)
    zeroBuffer.append(Data("x".utf8))
    check("T26 zero-limit buffer only marks truncation", zeroBuffer.isTruncated && zeroBuffer.byteCount == 0)

    let longArg = String(repeating: "x", count: 200)
    let longSpec = RunCommandProcessSpec(executableURL: URL(fileURLWithPath: "/bin/echo"), arguments: [longArg])
    let truncatedOutcome = RunCommandProcessRunner.run(
        spec: longSpec,
        commandId: "long-1",
        timeout: 5,
        maxOutputBytes: 16
    )
    checkEqual("T26 long output process still exits zero", truncatedOutcome.exitCode, 0)
    check("T26 long output is truncated", truncatedOutcome.truncated)
    checkEqual("T26 truncated stdout respects byte cap", truncatedOutcome.stdout.utf8.count, 16)
    checkEqual("T26 truncated stdout keeps prefix", truncatedOutcome.stdout, String(repeating: "x", count: 16))
    check("T26 truncated output text includes marker", truncatedOutcome.outputText.contains("[output truncated]"))
    check("T26 truncated exit-zero process still reports exit code", truncatedOutcome.succeeded)

    check("T26 timeout policy false before deadline", !RunCommandTimeoutPolicy.shouldTerminate(elapsed: 9.9, timeout: 10))
    check("T26 timeout policy true at deadline", RunCommandTimeoutPolicy.shouldTerminate(elapsed: 10, timeout: 10))
    check("T26 timeout policy true after deadline", RunCommandTimeoutPolicy.shouldTerminate(elapsed: 10.1, timeout: 10))
    check("T26 timeout policy ignores negative elapsed", !RunCommandTimeoutPolicy.shouldTerminate(elapsed: -1, timeout: 10))
    check("T26 zero timeout disables deadline", !RunCommandTimeoutPolicy.shouldTerminate(elapsed: 100, timeout: 0))
    check("T26 negative timeout disables deadline", !RunCommandTimeoutPolicy.shouldTerminate(elapsed: 100, timeout: -1))
    check("T26 NaN elapsed never triggers timeout", !RunCommandTimeoutPolicy.shouldTerminate(elapsed: .nan, timeout: 10))
    check("T26 NaN timeout never triggers timeout", !RunCommandTimeoutPolicy.shouldTerminate(elapsed: 10, timeout: .nan))
    check("T26 infinite timeout never triggers timeout", !RunCommandTimeoutPolicy.shouldTerminate(elapsed: 10, timeout: .infinity))

    let sleepSpec = RunCommandProcessSpec(executableURL: URL(fileURLWithPath: "/bin/sleep"), arguments: ["5"])
    let started = Date()
    let timedOutOutcome = RunCommandProcessRunner.run(
        spec: sleepSpec,
        commandId: "slow-1",
        timeout: 0.25,
        maxOutputBytes: 1024
    )
    let elapsed = Date().timeIntervalSince(started)
    check("T26 running process is terminated at deadline", timedOutOutcome.timedOut)
    checkEqual("T26 timed out outcome uses timeout exit code", timedOutOutcome.exitCode, RunCommandExitCodes.timedOut)
    check("T26 timed out outcome is never success", !timedOutOutcome.succeeded)
    check("T26 timed out output explains timeout", timedOutOutcome.outputText.contains("timed out"))
    check("T26 timeout terminates promptly", elapsed < 3.0, "took \(elapsed)s")
}

private enum RunCommandProcessCodecHelper {
    static func exitCode(in outcome: RunCommandOutcome) -> Int? {
        RunCommandPacketCodec.encodeFinishedBody(outcome: outcome, executionId: 1)["exitCode"] as? Int
    }
}

// MARK: - T27 (US-14): MediaRemote command mapping, now-playing parsing and unavailable state

private func testMediaRemoteController() {
    print("\nT27 — MediaRemote command mapping, now-playing parsing and unavailable state (US-14)")
    checkEqual("T27 play raw value is 0", MediaRemoteCommand.play.rawValue, 0)
    checkEqual("T27 pause raw value is 1", MediaRemoteCommand.pause.rawValue, 1)
    checkEqual("T27 togglePlayPause raw value is 2", MediaRemoteCommand.togglePlayPause.rawValue, 2)
    checkEqual("T27 stop raw value is 3", MediaRemoteCommand.stop.rawValue, 3)
    checkEqual("T27 nextTrack raw value is 4", MediaRemoteCommand.nextTrack.rawValue, 4)
    checkEqual("T27 previousTrack raw value is 5", MediaRemoteCommand.previousTrack.rawValue, 5)
    checkEqual("T27 MediaRemoteCommand exposes six commands", MediaRemoteCommand.allCases.count, 6)

    checkEqual("T27 MPRIS Play maps to play", MediaRemoteCommand(mprisAction: "Play"), .play)
    checkEqual("T27 lowercase pause maps to pause", MediaRemoteCommand(mprisAction: "pause"), .pause)
    checkEqual("T27 MPRIS PlayPause maps to toggle", MediaRemoteCommand(mprisAction: "PlayPause"), .togglePlayPause)
    checkEqual("T27 toggle alias maps to toggle", MediaRemoteCommand(mprisAction: "toggle"), .togglePlayPause)
    checkEqual("T27 MPRIS Stop maps to stop", MediaRemoteCommand(mprisAction: "Stop"), .stop)
    checkEqual("T27 MPRIS Next maps to next", MediaRemoteCommand(mprisAction: "Next"), .nextTrack)
    checkEqual("T27 nexttrack alias maps to next", MediaRemoteCommand(mprisAction: "nextTrack"), .nextTrack)
    checkEqual("T27 MPRIS Previous maps to previous", MediaRemoteCommand(mprisAction: "Previous"), .previousTrack)
    checkEqual("T27 previousalias maps to previous", MediaRemoteCommand(mprisAction: " previous "), .previousTrack)
    check("T27 unknown MPRIS action maps to nil", MediaRemoteCommand(mprisAction: "Frobnicate") == nil)
    check("T27 empty MPRIS action maps to nil", MediaRemoteCommand(mprisAction: "   ") == nil)
    checkEqual("T27 play canonical MPRIS action", MediaRemoteCommand.play.mprisAction, "Play")
    checkEqual("T27 pause canonical MPRIS action", MediaRemoteCommand.pause.mprisAction, "Pause")
    checkEqual("T27 toggle canonical MPRIS action", MediaRemoteCommand.togglePlayPause.mprisAction, "PlayPause")
    checkEqual("T27 stop canonical MPRIS action", MediaRemoteCommand.stop.mprisAction, "Stop")
    checkEqual("T27 next canonical MPRIS action", MediaRemoteCommand.nextTrack.mprisAction, "Next")
    checkEqual("T27 previous canonical MPRIS action", MediaRemoteCommand.previousTrack.mprisAction, "Previous")

    let fullRaw: [String: Any] = [
        "kMRMediaRemoteNowPlayingInfoTitle": "Song",
        "kMRMediaRemoteNowPlayingInfoArtist": "Artist",
        "kMRMediaRemoteNowPlayingInfoAlbum": "Album",
        "kMRMediaRemoteNowPlayingInfoDuration": 240.5,
        "kMRMediaRemoteNowPlayingInfoElapsedTime": 61.25,
        "kMRMediaRemoteNowPlayingInfoPlaybackRate": 1.0
    ]
    let full = MediaRemoteNowPlayingParser.parse(fullRaw)
    checkEqual("T27 parsed title", full?.title, "Song")
    checkEqual("T27 parsed artist", full?.artist, "Artist")
    checkEqual("T27 parsed album", full?.album, "Album")
    checkEqual("T27 parsed duration seconds", full?.durationSeconds, 240.5)
    checkEqual("T27 parsed position seconds", full?.positionSeconds, 61.25)
    checkEqual("T27 playback rate 1 is playing", full?.isPlaying, true)
    checkEqual("T27 parsed info has metadata", full?.hasMetadata, true)
    checkEqual("T27 parsed info is not empty", full?.isEmpty, false)

    let pausedRaw: [String: Any] = [
        "kMRMediaRemoteNowPlayingInfoTitle": "  Paused Song  ",
        "kMRMediaRemoteNowPlayingInfoPlaybackRate": 0.0
    ]
    let paused = MediaRemoteNowPlayingParser.parse(pausedRaw)
    checkEqual("T27 trimmed title", paused?.title, "Paused Song")
    checkEqual("T27 playback rate 0 is paused", paused?.isPlaying, false)

    let alternate = MediaRemoteNowPlayingParser.parse([
        "title": "Alt",
        "artist": "Singer",
        "position": 12,
        "duration": 60,
        "playbackRate": 2
    ])
    checkEqual("T27 alternate title key", alternate?.title, "Alt")
    checkEqual("T27 alternate artist key", alternate?.artist, "Singer")
    checkEqual("T27 alternate position key", alternate?.positionSeconds, 12)
    checkEqual("T27 alternate duration key", alternate?.durationSeconds, 60)
    checkEqual("T27 positive playback rate 2 is playing", alternate?.isPlaying, true)

    check(
        "T27 empty now-playing dictionary is nil",
        MediaRemoteNowPlayingParser.parse([:]) == nil
    )
    check(
        "T27 unrecognized now-playing dictionary is nil",
        MediaRemoteNowPlayingParser.parse(["artwork": "data"]) == nil
    )
    let rateOnly = MediaRemoteNowPlayingParser.parse([
        "kMRMediaRemoteNowPlayingInfoPlaybackRate": 1.0
    ])
    check("T27 rate-only info still describes a player", rateOnly != nil)
    checkEqual("T27 rate-only info has no metadata", rateOnly?.hasMetadata, false)
    checkEqual("T27 rate-only info is playing", rateOnly?.isPlaying, true)

    let malformed = MediaRemoteNowPlayingParser.parse([
        "kMRMediaRemoteNowPlayingInfoTitle": 123,
        "kMRMediaRemoteNowPlayingInfoArtist": true,
        "kMRMediaRemoteNowPlayingInfoAlbum": NSNull(),
        "kMRMediaRemoteNowPlayingInfoDuration": "not-a-number",
        "kMRMediaRemoteNowPlayingInfoElapsedTime": -5,
        "kMRMediaRemoteNowPlayingInfoPlaybackRate": 1.0
    ])
    check("T27 malformed metadata still returns info for playing state", malformed != nil)
    check("T27 malformed title ignored", malformed?.title == nil)
    check("T27 malformed artist ignored", malformed?.artist == nil)
    check("T27 null album ignored", malformed?.album == nil)
    check("T27 malformed duration ignored", malformed?.durationSeconds == nil)
    check("T27 negative elapsed time ignored", malformed?.positionSeconds == nil)
    checkEqual("T27 malformed metadata keeps playing state", malformed?.isPlaying, true)

    let unavailable = MediaRemoteController(availability: .unavailable(reason: "missing framework"))
    check("T27 unavailable controller reports unavailable", !unavailable.availability.isAvailable)
    checkEqual("T27 unavailable controller reason", unavailable.availability.reason, "missing framework")
    check("T27 unavailable controller send returns false", !unavailable.send(.play))
    var fetchCalled = false
    var fetchedInfo: MediaNowPlayingInfo?
    unavailable.fetchNowPlaying { info in
        fetchCalled = true
        fetchedInfo = info
    }
    check("T27 unavailable fetch completes safely", fetchCalled)
    check("T27 unavailable fetch returns nil", fetchedInfo == nil)
    var unavailableRefreshCalls = 0
    var unavailableRefreshInfo: MediaNowPlayingInfo?
    unavailable.startPeriodicRefresh(interval: 0.1) { info in
        unavailableRefreshCalls += 1
        unavailableRefreshInfo = info
    }
    checkEqual("T27 unavailable periodic refresh reports nil once", unavailableRefreshCalls, 1)
    check("T27 unavailable periodic refresh never invents a player", unavailableRefreshInfo == nil)
    unavailable.stopPeriodicRefresh()
    let defaultUnavailable = MediaRemoteController()
    check("T27 default controller is explicitly unavailable", !defaultUnavailable.availability.isAvailable)

    var sentCommands: [MediaRemoteCommand] = []
    let backendInfo = MediaNowPlayingInfo(
        title: "Backend Song",
        artist: "Backend Artist",
        album: "Backend Album",
        positionSeconds: 5,
        durationSeconds: 20,
        isPlaying: true
    )
    let available = MediaRemoteController(
        availability: .available,
        send: { command in
            sentCommands.append(command)
            return true
        },
        fetch: { completion in
            completion(backendInfo)
        }
    )
    check("T27 available controller reports available", available.availability.isAvailable)
    for command in MediaRemoteCommand.allCases {
        check("T27 available send accepts \(command.mprisAction)", available.send(command))
    }
    checkEqual("T27 available send forwards every command in order", sentCommands, MediaRemoteCommand.allCases)
    var availableFetched: MediaNowPlayingInfo?
    available.fetchNowPlaying { info in availableFetched = info }
    checkEqual("T27 available fetch returns backend info", availableFetched, backendInfo)
    let failing = MediaRemoteController(
        availability: .available,
        send: { _ in false },
        fetch: nil
    )
    check("T27 available send failure propagates false", !failing.send(.play))
    var nilFetchCalled = false
    failing.fetchNowPlaying { info in
        nilFetchCalled = true
        check("T27 fetch without handler reports nil", info == nil)
    }
    check("T27 fetch without handler still completes", nilFetchCalled)
}

// MARK: - T28 (US-14/US-15): Android-compatible MPRIS request/action/player state codec and remote state

private func testMPRISCodecAndRemoteState() {
    print("\nT28 — Android-compatible MPRIS request/action/player state codec and remote media state (US-14/US-15)")

    let nowRequest = MPRISRequestParser.parse(["requestNowPlaying": true])
    checkEqual("T28 requestNowPlaying parsed", nowRequest.requestNowPlaying, true)
    checkEqual("T28 requestNowPlaying does not set player list", nowRequest.requestPlayerList, false)
    checkEqual("T28 requestNowPlaying has no action", nowRequest.actionResult, .none)
    check("T28 requestNowPlaying has no player", nowRequest.player == nil)

    let listRequest = MPRISRequestParser.parse(["requestPlayerList": true])
    checkEqual("T28 requestPlayerList parsed", listRequest.requestPlayerList, true)
    checkEqual("T28 requestPlayerList does not set now playing", listRequest.requestNowPlaying, false)

    let combined = MPRISRequestParser.parse([
        "requestNowPlaying": 1,
        "requestPlayerList": "true",
        "requestVolume": 1,
        "player": "  spotify  ",
        "action": "playpause"
    ])
    checkEqual("T28 numeric requestNowPlaying tolerated", combined.requestNowPlaying, true)
    checkEqual("T28 string requestPlayerList tolerated", combined.requestPlayerList, true)
    checkEqual("T28 requestVolume parsed", combined.requestVolume, true)
    checkEqual("T28 player trimmed", combined.player, "spotify")
    checkEqual("T28 PlayPause action parsed", combined.actionResult, .action(.togglePlayPause))
    checkEqual("T28 action accessor returns command", combined.action, .togglePlayPause)
    checkEqual("T28 action field presence reported", combined.hasActionField, true)

    let allActions: [(String, MediaRemoteCommand)] = [
        ("Play", .play),
        ("Pause", .pause),
        ("PlayPause", .togglePlayPause),
        ("Stop", .stop),
        ("Next", .nextTrack),
        ("Previous", .previousTrack)
    ]
    for (raw, expected) in allActions {
        checkEqual(
            "T28 action \(raw) parsed",
            MPRISRequestParser.parse(["action": raw]).actionResult,
            .action(expected)
        )
    }

    let unknownAction = MPRISRequestParser.parse(["action": "Frobnicate", "requestNowPlaying": true])
    checkEqual("T28 unknown action reported", unknownAction.actionResult, .unknown("Frobnicate"))
    check("T28 unknown action has no command", unknownAction.action == nil)
    checkEqual("T28 unknown action does not hide request flag", unknownAction.requestNowPlaying, true)
    check("T28 unknown action marks action field present", unknownAction.hasActionField)

    let malformedAction = MPRISRequestParser.parse(["action": 42])
    checkEqual("T28 non-string action is malformed", malformedAction.actionResult, .malformed)
    check("T28 malformed action has no command", malformedAction.action == nil)
    check("T28 malformed action marks action field present", malformedAction.hasActionField)
    checkEqual("T28 null action is none", MPRISRequestParser.parse(["action": NSNull()]).actionResult, .none)
    checkEqual("T28 empty action is none", MPRISRequestParser.parse(["action": "   "]).actionResult, .none)
    let longUnknown = String(repeating: "x", count: 200)
    if case .unknown(let stored) = MPRISRequestParser.parse(["action": longUnknown]).actionResult {
        check("T28 unknown action is bounded", stored.count <= 64)
    } else {
        check("T28 long unknown action is reported as unknown", false)
    }
    checkEqual(
        "T28 malformed request flag is ignored",
        MPRISRequestParser.parse(["requestNowPlaying": "nope", "requestPlayerList": ["x"]]).requestNowPlaying,
        false
    )
    checkEqual(
        "T28 malformed player list flag is ignored",
        MPRISRequestParser.parse(["requestPlayerList": ["x"]]).requestPlayerList,
        false
    )
    check("T28 control characters in player are rejected", MPRISRequestParser.parse(["player": "bad\nname", "requestNowPlaying": true]).player == nil)
    check("T28 numeric player is rejected", MPRISRequestParser.parse(["player": 5, "requestNowPlaying": true]).player == nil)
    check("T28 oversized player is rejected", MPRISRequestParser.parse([
        "player": String(repeating: "p", count: MPRISProtocol.maxPlayerNameLength + 1)
    ]).player == nil)

    let info = MediaNowPlayingInfo(
        title: "Title",
        artist: "Artist",
        album: "Album",
        positionSeconds: 12.345,
        durationSeconds: 180.0,
        isPlaying: true
    )
    let fullBody = MPRISStateCodec.encodeStateBody(
        info: info,
        players: [MPRISProtocol.macPlayerName],
        includeNowPlaying: true,
        includePlayerList: true
    )
    checkEqual("T28 state body carries active player", fullBody["player"] as? String, "apfelbindung")
    checkEqual("T28 state body carries canonical playerList", fullBody["playerList"] as? [String], ["apfelbindung"])
    check("T28 state body omits legacy players key", fullBody["players"] == nil)
    checkEqual("T28 state body carries title", fullBody["title"] as? String, "Title")
    checkEqual("T28 state body carries artist", fullBody["artist"] as? String, "Artist")
    checkEqual("T28 state body carries album", fullBody["album"] as? String, "Album")
    checkEqual("T28 state body carries isPlaying", fullBody["isPlaying"] as? Bool, true)
    checkEqual("T28 state body encodes canonical pos in milliseconds", (fullBody["pos"] as? Int64), 12345)
    check("T28 state body omits legacy position key", fullBody["position"] == nil)
    checkEqual("T28 state body encodes length in milliseconds", (fullBody["length"] as? Int64), 180000)
    checkEqual("T28 state body advertises next capability", fullBody["canGoNext"] as? Bool, true)
    checkEqual("T28 state body advertises previous capability", fullBody["canGoPrevious"] as? Bool, true)
    checkEqual("T28 state body advertises pause capability", fullBody["canPause"] as? Bool, true)
    checkEqual("T28 state body advertises play capability", fullBody["canPlay"] as? Bool, true)
    checkEqual("T28 state body advertises stop capability", fullBody["canStop"] as? Bool, true)
    checkEqual("T28 state body advertises seek capability", fullBody["canSeek"] as? Bool, true)
    checkEqual("T28 state body advertises volume", fullBody["volume"] as? Int, 100)
    checkEqual("T28 state body advertises rate", fullBody["rate"] as? Double, 1.0)

    let emptyBody = MPRISStateCodec.encodeStateBody(
        info: nil,
        players: [],
        includeNowPlaying: true,
        includePlayerList: true
    )
    checkEqual("T28 empty state player is empty string", emptyBody["player"] as? String, "")
    checkEqual("T28 empty state title is empty string", emptyBody["title"] as? String, "")
    checkEqual("T28 empty state artist is empty string", emptyBody["artist"] as? String, "")
    checkEqual("T28 empty state album is empty string", emptyBody["album"] as? String, "")
    checkEqual("T28 empty state is not playing", emptyBody["isPlaying"] as? Bool, false)
    checkEqual("T28 empty state pos is zero", (emptyBody["pos"] as? Int64), 0)
    checkEqual("T28 empty state length is zero", (emptyBody["length"] as? Int64), 0)
    checkEqual("T28 empty state player list is empty", emptyBody["playerList"] as? [String], [])
    checkEqual("T28 empty state excludes next capability", emptyBody["canGoNext"] as? Bool, false)
    checkEqual("T28 empty state excludes pause capability", emptyBody["canPause"] as? Bool, false)
    checkEqual("T28 empty state still advertises volume", emptyBody["volume"] as? Int, 100)

    let listOnly = MPRISStateCodec.encodeStateBody(
        info: info,
        players: ["apfelbindung"],
        includeNowPlaying: false,
        includePlayerList: true
    )
    check("T28 list-only response omits now-playing fields", listOnly["title"] == nil && listOnly["isPlaying"] == nil && listOnly["pos"] == nil)
    check("T28 list-only response omits active player metadata", listOnly["player"] == nil)
    checkEqual("T28 list-only response carries canonical playerList", listOnly["playerList"] as? [String], ["apfelbindung"])
    let nowOnly = MPRISStateCodec.encodeStateBody(
        info: nil,
        players: [],
        includeNowPlaying: true,
        includePlayerList: false
    )
    checkEqual("T28 now-playing response still carries playerList", nowOnly["playerList"] as? [String], [])
    checkEqual("T28 now-playing response is controlled", nowOnly["title"] as? String, "")

    let androidState = MPRISStateCodec.parsePlayerState([
        "player": "Spotify",
        "title": "Song",
        "artist": "Singer",
        "nowPlaying": "Song",
        "album": "Disc",
        "isPlaying": true,
        "pos": 4200,
        "length": 240000,
        "canPlay": true,
        "canPause": false,
        "canGoPrevious": true,
        "canGoNext": true,
        "canFastForward": false,
        "canRewind": false,
        "canSeek": true,
        "rate": 1.25,
        "volume": 65,
        "albumArtUrl": "kdeconnect://art/1"
    ])
    checkEqual("T28 Android metadata player", androidState?.player, "Spotify")
    checkEqual("T28 Android metadata title", androidState?.title, "Song")
    checkEqual("T28 Android metadata artist", androidState?.artist, "Singer")
    checkEqual("T28 Android metadata album", androidState?.album, "Disc")
    checkEqual("T28 Android metadata nowPlaying", androidState?.nowPlaying, "Song")
    checkEqual("T28 Android metadata isPlaying", androidState?.isPlaying, true)
    checkEqual("T28 Android metadata pos parsed", androidState?.positionMilliseconds, 4200)
    checkEqual("T28 Android metadata length parsed", androidState?.lengthMilliseconds, 240000)
    checkEqual("T28 Android metadata canPlay", androidState?.canPlay, true)
    checkEqual("T28 Android metadata canPause", androidState?.canPause, false)
    checkEqual("T28 Android metadata canGoPrevious", androidState?.canGoPrevious, true)
    checkEqual("T28 Android metadata canGoNext", androidState?.canGoNext, true)
    checkEqual("T28 Android metadata canFastForward", androidState?.canFastForward, false)
    checkEqual("T28 Android metadata canRewind", androidState?.canRewind, false)
    checkEqual("T28 Android metadata canSeek", androidState?.canSeek, true)
    checkEqual("T28 Android metadata rate", androidState?.rate, 1.25)
    checkEqual("T28 Android metadata volume", androidState?.volume, 65)
    checkEqual("T28 Android metadata albumArtUrl", androidState?.albumArtUrl, "kdeconnect://art/1")
    check("T28 Android packet is not empty", androidState?.isEmpty == false)

    let parsedState = MPRISStateCodec.parsePlayerState([
        "player": "spotify",
        "title": "Song",
        "artist": "Singer",
        "album": "Disc",
        "isPlaying": true,
        "position": 1500,
        "length": 240000
    ])
    checkEqual(
        "T28 legacy phone player state parsed with position alias",
        parsedState,
        MPRISPlayerState(
            player: "spotify",
            title: "Song",
            artist: "Singer",
            album: "Disc",
            isPlaying: true,
            positionMilliseconds: 1500,
            lengthMilliseconds: 240000
        )
    )
    let nowPlayingFallback = MPRISStateCodec.parsePlayerState(["nowPlaying": "Fallback Song", "isPlaying": true])
    checkEqual("T28 nowPlaying fallback fills title", nowPlayingFallback?.title, "Fallback Song")
    checkEqual("T28 nowPlaying fallback retains nowPlaying", nowPlayingFallback?.nowPlaying, "Fallback Song")
    let durationAlias = MPRISStateCodec.parsePlayerState(["title": "T", "duration": 9000])
    checkEqual("T28 duration alias parsed as length", durationAlias?.lengthMilliseconds, 9000)
    let partialState = MPRISStateCodec.parsePlayerState([
        "player": 5,
        "title": "Only Title",
        "position": -10,
        "length": "nope",
        "isPlaying": "maybe"
    ])
    check("T28 malformed phone player state still parses valid field", partialState != nil)
    check("T28 malformed phone player ignored", partialState?.player == nil)
    checkEqual("T28 malformed phone title preserved", partialState?.title, "Only Title")
    check("T28 negative phone position ignored", partialState?.positionMilliseconds == nil)
    check("T28 string phone length ignored", partialState?.lengthMilliseconds == nil)
    checkEqual("T28 unrecognized isPlaying defaults false", partialState?.isPlaying, false)
    check("T28 empty body has no player state", MPRISStateCodec.parsePlayerState([:]) == nil)
    check("T28 player list alone is not now-playing state", MPRISStateCodec.parsePlayerState(["playerList": ["spotify"]]) == nil)
    check("T28 arbitrary keys are not now-playing state", MPRISStateCodec.parsePlayerState(["foo": "bar"]) == nil)

    checkEqual(
        "T28 player list parsed from playerList, deduplicated and sanitized",
        MPRISStateCodec.parsePlayers(["playerList": ["spotify", "spotify", 5, "  vlc  ", "bad\nname"]]),
        ["spotify", "vlc"]
    )
    checkEqual("T28 legacy players alias parsed", MPRISStateCodec.parsePlayers(["players": ["a", "b"]]), ["a", "b"])
    checkEqual("T28 playerList preferred over legacy players", MPRISStateCodec.parsePlayers(["playerList": ["canonical"], "players": ["legacy"]]), ["canonical"])
    checkEqual("T28 empty player list is valid", MPRISStateCodec.parsePlayers(["playerList": []]), [])
    check("T28 non-array player list is nil", MPRISStateCodec.parsePlayers(["playerList": "spotify"]) == nil)
    check("T28 missing player list is nil", MPRISStateCodec.parsePlayers([:]) == nil)

    let playerListRequest = MPRISRequestCodec.encodePlayerListRequestBody()
    checkEqual("T28 player list request body has one key", playerListRequest.count, 1)
    checkEqual("T28 player list request asks player list", playerListRequest["requestPlayerList"] as? Bool, true)
    check("T28 player list request omits requestNowPlaying", playerListRequest["requestNowPlaying"] == nil)
    let nowPlayingRequest = MPRISRequestCodec.encodeNowPlayingRequestBody(player: "Spotify")
    checkEqual("T28 now playing request body has two keys", nowPlayingRequest.count, 2)
    checkEqual("T28 now playing request names player", nowPlayingRequest["player"] as? String, "Spotify")
    checkEqual("T28 now playing request asks now playing", nowPlayingRequest["requestNowPlaying"] as? Bool, true)
    check("T28 now playing request omits player list flag", nowPlayingRequest["requestPlayerList"] == nil)
    let actionRequest = MPRISRequestCodec.encodeActionBody(action: .togglePlayPause, player: "Spotify")
    checkEqual("T28 action request body has two keys", actionRequest.count, 2)
    checkEqual("T28 action request carries action", actionRequest["action"] as? String, "PlayPause")
    checkEqual("T28 action request carries player", actionRequest["player"] as? String, "Spotify")
    check("T28 action request omits requestNowPlaying", actionRequest["requestNowPlaying"] == nil)
    check("T28 action request omits player list flag", actionRequest["requestPlayerList"] == nil)
    for (raw, command) in allActions {
        let body = MPRISRequestCodec.encodeActionBody(action: command, player: "Spotify")
        checkEqual("T28 action body \(raw) player", body["player"] as? String, "Spotify")
        checkEqual("T28 action body \(raw) action", body["action"] as? String, raw)
        check("T28 action body \(raw) has no requestNowPlaying", body["requestNowPlaying"] == nil)
    }
    let refreshNoPlayer = MPRISRequestCodec.encodeRefreshBodies()
    checkEqual("T28 refresh without selection sends only player list", refreshNoPlayer.count, 1)
    checkEqual("T28 refresh player list request flag", refreshNoPlayer.first?["requestPlayerList"] as? Bool, true)
    let refreshWithPlayer = MPRISRequestCodec.encodeRefreshBodies(player: "Spotify")
    checkEqual("T28 refresh with selection sends two separate packets", refreshWithPlayer.count, 2)
    checkEqual("T28 refresh first packet is player list", refreshWithPlayer[0]["requestPlayerList"] as? Bool, true)
    check("T28 refresh first packet is not combined", refreshWithPlayer[0]["requestNowPlaying"] == nil)
    checkEqual("T28 refresh second packet is status request", refreshWithPlayer[1]["requestNowPlaying"] as? Bool, true)
    checkEqual("T28 refresh second packet targets selected player", refreshWithPlayer[1]["player"] as? String, "Spotify")
    check("T28 refresh second packet omits player list flag", refreshWithPlayer[1]["requestPlayerList"] == nil)

    let t0 = Date(timeIntervalSince1970: 1_800_003_000)
    var stateA = MPRISRemoteState()
    check("T28 remote media state starts empty", stateA.isEmpty)
    check("T28 remote media state starts without selected player", stateA.selectedPlayer == nil)
    checkEqual("T28 remote media state starts unknown", stateA.availability, .unknown)
    checkEqual("T28 remote media state starts without timestamp", stateA.lastUpdated, nil)
    stateA.applyPlayerList(["spotify", "vlc"], at: t0)
    checkEqual("T28 remote media player list stored", stateA.players, ["spotify", "vlc"])
    checkEqual("T28 remote media auto-selects first player", stateA.selectedPlayer, "spotify")
    checkEqual("T28 remote media list marks available", stateA.availability, .available)
    checkEqual("T28 remote media list timestamp stored", stateA.lastUpdated, t0)
    check("T28 remote media list is not empty", !stateA.isEmpty)
    let playerState = MPRISPlayerState(
        player: "spotify",
        title: "Song",
        artist: "Singer",
        album: "Disc",
        isPlaying: true,
        positionMilliseconds: 1000,
        lengthMilliseconds: 5000
    )
    stateA.applyNowPlaying(playerState, at: t0.addingTimeInterval(1))
    checkEqual("T28 remote now playing stored", stateA.nowPlaying, playerState)
    checkEqual("T28 remote now playing keeps selected player", stateA.selectedPlayer, "spotify")
    checkEqual("T28 remote now playing timestamp updated", stateA.lastUpdated, t0.addingTimeInterval(1))
    stateA.applyPlayerList(["vlc"], at: t0.addingTimeInterval(2))
    check("T28 removing active player clears stale now playing", stateA.nowPlaying == nil)
    checkEqual("T28 fallback selects remaining player", stateA.selectedPlayer, "vlc")
    checkEqual("T28 remaining player list preserved", stateA.players, ["vlc"])
    let newPlayerState = MPRISPlayerState(
        player: "newplayer",
        title: "New",
        artist: nil,
        album: nil,
        isPlaying: false,
        positionMilliseconds: nil,
        lengthMilliseconds: nil
    )
    stateA.applyNowPlaying(newPlayerState, at: t0.addingTimeInterval(3))
    checkEqual("T28 unknown active player added to list", stateA.players, ["vlc", "newplayer"])
    checkEqual("T28 metadata for unselected player adopts it when selection has no metadata", stateA.selectedPlayer, "newplayer")
    check("T28 manual select existing player works", stateA.selectPlayer("vlc"))
    checkEqual("T28 manual selection updates selected player", stateA.selectedPlayer, "vlc")
    check("T28 manual selection clears other player metadata", stateA.nowPlaying == nil)
    check("T28 manual select missing player rejected", !stateA.selectPlayer("missing"))
    stateA.applyPlayerList([], at: t0.addingTimeInterval(4))
    check("T28 empty player list clears selected player", stateA.selectedPlayer == nil)
    check("T28 empty player list clears now playing", stateA.nowPlaying == nil)
    checkEqual("T28 empty player list is available empty state", stateA.availability, .available)
    stateA.markUnavailable("Device is not connected", at: t0.addingTimeInterval(5))
    check("T28 unavailable media state clears players", stateA.players.isEmpty)
    check("T28 unavailable media state clears selected player", stateA.selectedPlayer == nil)
    check("T28 unavailable media state clears now playing", stateA.nowPlaying == nil)
    checkEqual("T28 unavailable media state is marked unavailable", stateA.availability, .unavailable("Device is not connected"))
    checkEqual("T28 unavailable media state exposes error", stateA.errorDescription, "Device is not connected")
    check("T28 unavailable media state reports unavailable", stateA.isUnavailable)
    stateA.markRequested(at: t0.addingTimeInterval(6))
    checkEqual("T28 new request clears stale unavailable state", stateA.availability, .unknown)
    stateA.clear()
    check("T28 cleared media state is empty", stateA.isEmpty)
    check("T28 cleared media state clears selected player", stateA.selectedPlayer == nil)
    checkEqual("T28 cleared media state returns unknown", stateA.availability, .unknown)
    checkEqual("T28 cleared media state removes timestamp", stateA.lastUpdated, nil)

    // Exact Android reply flow: playerList-only response auto-selects first
    // player, then caller builds a separate requestNowPlaying packet for it.
    var flowState = MPRISRemoteState()
    let incomingList = MPRISStateCodec.parsePlayers(["playerList": ["com.spotify.music", "com.google.android.youtube"]])
    flowState.applyPlayerList(incomingList ?? [], at: t0)
    checkEqual("T28 flow auto-selects first list player", flowState.selectedPlayer, "com.spotify.music")
    let autoStatus = MPRISRequestCodec.encodeNowPlayingRequestBody(player: flowState.selectedPlayer ?? "")
    checkEqual("T28 flow auto status request targets selected", autoStatus["player"] as? String, "com.spotify.music")
    checkEqual("T28 flow auto status requests now playing", autoStatus["requestNowPlaying"] as? Bool, true)
    check("T28 flow auto status request omits playerList", autoStatus["requestPlayerList"] == nil)
    let flowAction = MPRISRequestCodec.encodeActionBody(action: .nextTrack, player: flowState.selectedPlayer ?? "")
    checkEqual("T28 flow action request uses selected player", flowAction["player"] as? String, "com.spotify.music")
    checkEqual("T28 flow action request uses Next", flowAction["action"] as? String, "Next")
    check("T28 flow action request has no requestNowPlaying", flowAction["requestNowPlaying"] == nil)

    var stateB = MPRISRemoteState()
    stateB.applyPlayerList(["phone-B"], at: t0)
    stateB.applyNowPlaying(MPRISPlayerState(
        player: "phone-B",
        title: "B Song",
        artist: nil,
        album: nil,
        isPlaying: true,
        positionMilliseconds: nil,
        lengthMilliseconds: nil
    ), at: t0)
    stateA.applyPlayerList(["phone-A"], at: t0)
    checkEqual("T28 device A media players isolated", stateA.players, ["phone-A"])
    checkEqual("T28 device A selected player isolated", stateA.selectedPlayer, "phone-A")
    checkEqual("T28 device B media players isolated", stateB.players, ["phone-B"])
    checkEqual("T28 device B now playing isolated", stateB.nowPlaying?.title, "B Song")
}

// MARK: - T29 (US-16/US-17): CoreAudio clamping, systemvolume sink codec and remote volume state

private func testCoreAudioAndSystemVolume() {
    print("\nT29 — CoreAudio clamping, systemvolume sinkList codec and remote volume state (US-16/US-17)")
    checkEqual("T29 clamp below zero", SystemVolumeMath.clampPercent(-10), 0)
    checkEqual("T29 clamp at zero", SystemVolumeMath.clampPercent(0), 0)
    checkEqual("T29 clamp inside range", SystemVolumeMath.clampPercent(42), 42)
    checkEqual("T29 clamp at hundred", SystemVolumeMath.clampPercent(100), 100)
    checkEqual("T29 clamp above hundred", SystemVolumeMath.clampPercent(150), 100)
    checkEqual("T29 scalar from negative percent clamps to zero", SystemVolumeMath.scalar(fromPercent: -5), 0)
    checkEqual("T29 scalar from percent 42", SystemVolumeMath.scalar(fromPercent: 42), 0.42)
    checkEqual("T29 scalar from percent above range clamps", SystemVolumeMath.scalar(fromPercent: 250), 1)
    checkEqual("T29 percent from scalar zero", SystemVolumeMath.percent(fromScalar: 0), 0)
    checkEqual("T29 percent from scalar one", SystemVolumeMath.percent(fromScalar: 1), 100)
    checkEqual("T29 percent from scalar rounds", SystemVolumeMath.percent(fromScalar: 0.426), 43)
    checkEqual("T29 percent from scalar above range clamps", SystemVolumeMath.percent(fromScalar: 1.5), 100)
    checkEqual("T29 percent from negative scalar clamps", SystemVolumeMath.percent(fromScalar: -0.2), 0)
    checkEqual("T29 percent from NaN scalar is zero", SystemVolumeMath.percent(fromScalar: .nan), 0)
    checkEqual("T29 percent from positive infinity clamps", SystemVolumeMath.percent(fromScalar: .infinity), 100)
    checkEqual("T29 percent from negative infinity clamps", SystemVolumeMath.percent(fromScalar: -.infinity), 0)
    checkEqual("T29 clamped scalar NaN", SystemVolumeMath.clampedScalar(.nan), 0)
    checkEqual("T29 CoreAudio availability available", CoreAudioAvailability.available.isAvailable, true)
    checkEqual("T29 CoreAudio availability unavailable", CoreAudioAvailability.unavailable(reason: "no device").isAvailable, false)
    checkEqual("T29 CoreAudio availability reason", CoreAudioAvailability.unavailable(reason: "no device").reason, "no device")

    let encodedSinkBody = SystemVolumePacketCodec.encodeStateBody([
        SystemVolumeSink(name: "default", description: "Mac Audio Output", volume: 250, muted: false),
        SystemVolumeSink(name: "plain", description: nil, volume: -5, muted: true)
    ])
    check("T29 encoded state omits legacy sinks key", encodedSinkBody["sinks"] == nil)
    let encodedSinks = encodedSinkBody["sinkList"] as? [[String: Any]]
    checkEqual("T29 encoded sinkList count", encodedSinks?.count, 2)
    checkEqual("T29 encoded sink name", encodedSinks?.first?["name"] as? String, "default")
    checkEqual("T29 encoded sink description", encodedSinks?.first?["description"] as? String, "Mac Audio Output")
    checkEqual("T29 encoded sink volume clamped high", encodedSinks?.first?["volume"] as? Int, 100)
    checkEqual("T29 encoded sink muted", encodedSinks?.first?["muted"] as? Bool, false)
    checkEqual("T29 encoded sink maxVolume is 100", encodedSinks?.first?["maxVolume"] as? Int, 100)
    checkEqual("T29 encoded sink enabled is true", encodedSinks?.first?["enabled"] as? Bool, true)
    checkEqual("T29 encoded sink description falls back to name when missing", encodedSinks?.last?["description"] as? String, "plain")
    checkEqual("T29 encoded sink volume clamped low", encodedSinks?.last?["volume"] as? Int, 0)
    checkEqual("T29 encoded sink plain muted", encodedSinks?.last?["muted"] as? Bool, true)
    checkEqual("T29 encoded sink plain maxVolume", encodedSinks?.last?["maxVolume"] as? Int, 100)
    checkEqual("T29 encoded sink plain enabled", encodedSinks?.last?["enabled"] as? Bool, true)

    let parsedSinks = SystemVolumePacketCodec.parseSinksBody([
        "sinkList": [
            ["name": "speakers", "description": "Built-in", "volume": 42, "muted": false, "maxVolume": 100, "enabled": true],
            ["name": "headphones", "volume": "150", "muted": 1],
            ["name": "quiet", "volume": -5, "muted": true],
            ["name": "bad-volume", "volume": "loud"],
            ["volume": 50],
            "garbage",
            ["name": "speakers", "volume": 10]
        ]
    ])
    checkEqual(
        "T29 parsed sinkList codec handles clamping, malformed and duplicates",
        parsedSinks,
        [
            SystemVolumeSink(name: "speakers", description: "Built-in", volume: 42, muted: false),
            SystemVolumeSink(name: "headphones", description: nil, volume: 100, muted: true),
            SystemVolumeSink(name: "quiet", description: nil, volume: 0, muted: true)
        ]
    )
    let legacySinks = SystemVolumePacketCodec.parseSinksBody([
        "sinks": [
            ["name": "legacy", "description": "Legacy", "volume": 10, "muted": false]
        ]
    ])
    checkEqual(
        "T29 legacy sinks alias parsed",
        legacySinks,
        [SystemVolumeSink(name: "legacy", description: "Legacy", volume: 10, muted: false)]
    )
    let parsedStreams = SystemVolumePacketCodec.parseSinksBody([
        "streams": [
            ["name": "media", "title": "Media", "volume": 60, "muted": false]
        ]
    ])
    checkEqual(
        "T29 streams alias parsed with title description",
        parsedStreams,
        [SystemVolumeSink(name: "media", description: "Media", volume: 60, muted: false)]
    )
    checkEqual("T29 empty sinkList array is valid empty state", SystemVolumePacketCodec.parseSinksBody(["sinkList": []]), [])
    checkEqual("T29 null sinkList falls back to sinks alias", SystemVolumePacketCodec.parseSinksBody(["sinkList": NSNull(), "sinks": []]), [])
    check("T29 missing sink key is malformed", SystemVolumePacketCodec.parseSinksBody([:]) == nil)
    check("T29 non-array sink key is malformed", SystemVolumePacketCodec.parseSinksBody(["sinkList": "nope"]) == nil)
    check("T29 null sink key is malformed", SystemVolumePacketCodec.parseSinksBody(["sinkList": NSNull()]) == nil)

    let stateRequest = SystemVolumePacketCodec.parseRequest(["requestSinks": true])
    checkEqual("T29 requestSinks parsed", stateRequest, SystemVolumeRequest(isRequest: true, name: nil, volume: nil, muted: nil))
    let legacyStateRequest = SystemVolumePacketCodec.parseRequest(["request": true])
    checkEqual("T29 legacy request flag parsed", legacyStateRequest, SystemVolumeRequest(isRequest: true, name: nil, volume: nil, muted: nil))
    checkEqual("T29 numeric requestSinks parsed", SystemVolumePacketCodec.parseRequest(["requestSinks": 1])?.isRequest, true)
    let clampedHighRequest = SystemVolumePacketCodec.parseRequest(["name": "default", "volume": 150])
    checkEqual("T29 request volume clamped high", clampedHighRequest?.volume, 100)
    let clampedLowRequest = SystemVolumePacketCodec.parseRequest(["name": " default ", "volume": -5.4])
    checkEqual("T29 request name trimmed", clampedLowRequest?.name, "default")
    checkEqual("T29 request fractional volume rounded and clamped", clampedLowRequest?.volume, 0)
    let stringVolumeRequest = SystemVolumePacketCodec.parseRequest(["volume": "42.6"])
    checkEqual("T29 request string volume rounded", stringVolumeRequest?.volume, 43)
    let mutedRequest = SystemVolumePacketCodec.parseRequest(["muted": true])
    checkEqual("T29 request mute change parsed", mutedRequest?.muted, true)
    checkEqual("T29 request mute change has changes", mutedRequest?.hasChanges, true)
    checkEqual("T29 numeric muted parsed", SystemVolumePacketCodec.parseRequest(["muted": 0])?.muted, false)
    checkEqual("T29 phone volume command matches our sink name", SystemVolumePacketCodec.parseRequest(["name": SystemVolumeSink.defaultOutputName, "volume": 70])?.name, "default")
    check("T29 empty request body ignored", SystemVolumePacketCodec.parseRequest([:]) == nil)
    check("T29 unrecognized request body ignored", SystemVolumePacketCodec.parseRequest(["foo": "bar"]) == nil)
    check("T29 false request flag alone ignored", SystemVolumePacketCodec.parseRequest(["requestSinks": false]) == nil)
    check("T29 malformed request volume rejected", SystemVolumePacketCodec.parseRequest(["volume": "loud"]) == nil)
    check("T29 malformed request muted rejected", SystemVolumePacketCodec.parseRequest(["muted": "maybe"]) == nil)
    check("T29 malformed request flag ignored with no changes", SystemVolumePacketCodec.parseRequest(["requestSinks": "nope"]) == nil)
    check("T29 non-string request name rejected", SystemVolumePacketCodec.parseRequest(["name": 5, "volume": 10]) == nil)
    check("T29 empty request name rejected", SystemVolumePacketCodec.parseRequest(["name": "", "volume": 10]) == nil)
    check("T29 control characters in request name rejected", SystemVolumePacketCodec.parseRequest(["name": "a\nb", "volume": 10]) == nil)

    let encodedSet = SystemVolumePacketCodec.encodeSetBody(name: "default", volume: 150, muted: nil)
    checkEqual("T29 encoded set names sink", encodedSet?["name"] as? String, "default")
    checkEqual("T29 encoded set clamps volume", encodedSet?["volume"] as? Int, 100)
    check("T29 encoded set omits nil muted", encodedSet?["muted"] == nil)
    let encodedMute = SystemVolumePacketCodec.encodeSetBody(name: "default", volume: nil, muted: true)
    checkEqual("T29 encoded mute carries muted", encodedMute?["muted"] as? Bool, true)
    check("T29 encoded mute omits nil volume", encodedMute?["volume"] == nil)
    check("T29 encoded set without changes is nil", SystemVolumePacketCodec.encodeSetBody(name: "default") == nil)
    check("T29 encoded set without name is nil", SystemVolumePacketCodec.encodeSetBody(name: "", volume: 20) == nil)
    check("T29 encoded set rejects control name", SystemVolumePacketCodec.encodeSetBody(name: "a\nb", volume: 20) == nil)
    let encodedRequest = SystemVolumePacketCodec.encodeRequestStateBody()
    checkEqual("T29 encoded state request uses requestSinks", encodedRequest["requestSinks"] as? Bool, true)
    check("T29 encoded state request omits legacy request flag", encodedRequest["request"] == nil)

    let t0 = Date(timeIntervalSince1970: 1_800_004_000)
    var remote = RemoteSystemVolumeState()
    check("T29 remote volume starts empty", remote.isEmpty)
    checkEqual("T29 remote volume starts unknown", remote.availability, .unknown)
    checkEqual("T29 remote volume starts without timestamp", remote.lastUpdated, nil)
    remote.apply(streams: [
        SystemVolumeSink(name: "media", description: "Media", volume: 40, muted: false),
        SystemVolumeSink(name: "alarm", description: nil, volume: -3, muted: true)
    ], at: t0)
    check("T29 remote volume is not empty", !remote.isEmpty)
    checkEqual("T29 remote volume available", remote.availability, .available)
    checkEqual("T29 remote volume timestamp", remote.lastUpdated, t0)
    checkEqual("T29 remote volume clamps stored volumes", remote.streams.map { $0.volume }, [40, 0])
    checkEqual("T29 remote volume stores names", remote.streams.map { $0.name }, ["media", "alarm"])
    check("T29 local volume change clamps", remote.applyLocalChange(name: "media", volume: 180, muted: nil))
    checkEqual("T29 local volume change result", remote.streams.first?.volume, 100)
    check("T29 local mute change updates mute", remote.applyLocalChange(name: "alarm", volume: nil, muted: false))
    checkEqual("T29 local mute change result", remote.streams.last?.muted, false)
    check("T29 local change on unknown stream rejected", !remote.applyLocalChange(name: "missing", volume: 50, muted: nil))
    check("T29 identical local change reports no change", !remote.applyLocalChange(name: "media", volume: 100, muted: nil))
    remote.markUnavailable("Device is not connected", at: t0.addingTimeInterval(1))
    check("T29 unavailable remote volume clears streams", remote.streams.isEmpty)
    check("T29 unavailable remote volume is empty", remote.isEmpty)
    checkEqual("T29 unavailable remote volume state", remote.availability, .unavailable("Device is not connected"))
    checkEqual("T29 unavailable remote volume error", remote.errorDescription, "Device is not connected")
    check("T29 unavailable remote volume reports unavailable", remote.isUnavailable)
    checkEqual("T29 unavailable remote volume timestamp", remote.lastUpdated, t0.addingTimeInterval(1))
    remote.clear()
    check("T29 cleared remote volume is empty", remote.isEmpty)
    checkEqual("T29 cleared remote volume unknown", remote.availability, .unknown)
    checkEqual("T29 cleared remote volume timestamp", remote.lastUpdated, nil)
    remote.apply(streams: [], at: t0)
    check("T29 empty stream response is available empty state", remote.availability == .available && remote.isEmpty)

    var remoteB = RemoteSystemVolumeState()
    remoteB.apply(streams: [
        SystemVolumeSink(name: "phone-B", description: nil, volume: 30, muted: false)
    ], at: t0)
    var remoteA = RemoteSystemVolumeState()
    remoteA.apply(streams: [
        SystemVolumeSink(name: "phone-A", description: nil, volume: 70, muted: true)
    ], at: t0)
    checkEqual("T29 device A remote streams isolated", remoteA.streams.map { $0.name }, ["phone-A"])
    checkEqual("T29 device B remote streams isolated", remoteB.streams.map { $0.name }, ["phone-B"])
    check("T29 unavailable state does not leak to device B", !remoteB.isUnavailable)
}

// MARK: - T30 (US-14): Telephony media reuse policy

private func testTelephonyMediaPolicy() {
    print("\nT30 — telephony media pause/resume policy with shared MediaRemote (US-14)")
    let playingInfo = MediaNowPlayingInfo(
        title: "Song",
        artist: nil,
        album: nil,
        positionSeconds: 10,
        durationSeconds: 100,
        isPlaying: true
    )
    let pausedInfo = MediaNowPlayingInfo(
        title: "Song",
        artist: nil,
        album: nil,
        positionSeconds: 10,
        durationSeconds: 100,
        isPlaying: false
    )
    checkEqual(
        "T30 playing media app pauses even if CoreAudio is active",
        TelephonyMediaPolicy.pausePlan(mediaRemoteAvailable: true, nowPlayingInfo: playingInfo, audioOutputActive: true),
        .pausePlayback
    )
    checkEqual(
        "T30 playing media app pauses when CoreAudio is inactive",
        TelephonyMediaPolicy.pausePlan(mediaRemoteAvailable: true, nowPlayingInfo: playingInfo, audioOutputActive: false),
        .pausePlayback
    )
    checkEqual(
        "T30 paused media app is not paused even if CoreAudio is active",
        TelephonyMediaPolicy.pausePlan(mediaRemoteAvailable: true, nowPlayingInfo: pausedInfo, audioOutputActive: true),
        .ignore
    )
    checkEqual(
        "T30 no MediaRemote player falls back to active CoreAudio",
        TelephonyMediaPolicy.pausePlan(mediaRemoteAvailable: true, nowPlayingInfo: nil, audioOutputActive: true),
        .pausePlayback
    )
    checkEqual(
        "T30 no MediaRemote player and silent CoreAudio ignores pause",
        TelephonyMediaPolicy.pausePlan(mediaRemoteAvailable: true, nowPlayingInfo: nil, audioOutputActive: false),
        .ignore
    )
    checkEqual(
        "T30 unavailable MediaRemote records active fallback without pausing",
        TelephonyMediaPolicy.pausePlan(mediaRemoteAvailable: false, nowPlayingInfo: playingInfo, audioOutputActive: true),
        .mediaRemoteUnavailable(audioActive: true)
    )
    checkEqual(
        "T30 unavailable MediaRemote records silent fallback",
        TelephonyMediaPolicy.pausePlan(mediaRemoteAvailable: false, nowPlayingInfo: nil, audioOutputActive: false),
        .mediaRemoteUnavailable(audioActive: false)
    )
    checkEqual(
        "T30 resume only when our pause held after media was playing",
        TelephonyMediaPolicy.resumePlan(mediaPausedByUs: true, wasPlayingMedia: true, mediaRemoteAvailable: true, audioOutputActive: false),
        .resumePlayback
    )
    checkEqual(
        "T30 resume skipped when audio is already active again",
        TelephonyMediaPolicy.resumePlan(mediaPausedByUs: true, wasPlayingMedia: true, mediaRemoteAvailable: true, audioOutputActive: true),
        .ignore
    )
    checkEqual(
        "T30 resume skipped when we did not pause media",
        TelephonyMediaPolicy.resumePlan(mediaPausedByUs: false, wasPlayingMedia: true, mediaRemoteAvailable: true, audioOutputActive: false),
        .ignore
    )
    checkEqual(
        "T30 resume skipped when no media was playing",
        TelephonyMediaPolicy.resumePlan(mediaPausedByUs: true, wasPlayingMedia: false, mediaRemoteAvailable: true, audioOutputActive: false),
        .ignore
    )
    checkEqual(
        "T30 resume skipped when MediaRemote is unavailable",
        TelephonyMediaPolicy.resumePlan(mediaPausedByUs: true, wasPlayingMedia: true, mediaRemoteAvailable: false, audioOutputActive: false),
        .ignore
    )
}

// MARK: - T31 (US-12/US-13/US-30): Accessibility permission and remote-input gate policy

private func testAccessibilityPermissionPolicy() {
    print("\nT31 — accessibility permission and remote-input gate policy (US-12/US-13/US-30)")
    checkEqual(
        "T31 untrusted without request is notDetermined",
        AccessibilityPermissionPolicy.status(isTrusted: false, hasRequested: false),
        .notDetermined
    )
    checkEqual(
        "T31 untrusted after request is denied",
        AccessibilityPermissionPolicy.status(isTrusted: false, hasRequested: true),
        .denied
    )
    checkEqual(
        "T31 trusted is granted even before request",
        AccessibilityPermissionPolicy.status(isTrusted: true, hasRequested: false),
        .granted
    )
    checkEqual(
        "T31 trusted after request stays granted",
        AccessibilityPermissionPolicy.status(isTrusted: true, hasRequested: true),
        .granted
    )
    check("T31 granted can post events", AccessibilityPermissionStatus.granted.canPostEvents)
    check("T31 notDetermined cannot post events", !AccessibilityPermissionStatus.notDetermined.canPostEvents)
    check("T31 denied cannot post events", !AccessibilityPermissionStatus.denied.canPostEvents)
    check("T31 notDetermined requires action", AccessibilityPermissionStatus.notDetermined.requiresAction)
    check("T31 denied requires action", AccessibilityPermissionStatus.denied.requiresAction)
    check("T31 granted does not require action", !AccessibilityPermissionStatus.granted.requiresAction)
    checkEqual("T31 accessibility settings URL", PermissionRequestPolicy.accessibilitySettingsURLString, "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    checkEqual("T31 input monitoring settings URL", PermissionRequestPolicy.inputMonitoringSettingsURLString, "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    check("T31 settings open delay is bounded", PermissionRequestPolicy.settingsOpenDelay > 0 && PermissionRequestPolicy.settingsOpenDelay <= 1)
    check("T31 granted request does not open settings", !PermissionRequestPolicy.shouldOpenSettings(afterGranted: true))
    check("T31 ungranted request opens settings", PermissionRequestPolicy.shouldOpenSettings(afterGranted: false))
    check(
        "T31 denied action message points to System Settings",
        AccessibilityPermissionStatus.denied.actionMessage.contains("System Settings")
            && AccessibilityPermissionStatus.denied.actionMessage.contains("Accessibility")
    )
    check(
        "T31 notDetermined action message is actionable",
        AccessibilityPermissionStatus.notDetermined.actionMessage.contains("System Settings")
    )

    checkEqual("T31 notifications notDetermined maps to notDetermined", NotificationPermissionState(rawValue: 0), .notDetermined)
    checkEqual("T31 notifications denied maps to denied", NotificationPermissionState(rawValue: 1), .denied)
    checkEqual("T31 notifications authorized maps to granted", NotificationPermissionState(rawValue: 2), .granted)
    checkEqual("T31 notifications provisional maps to granted", NotificationPermissionState(rawValue: 3), .granted)
    checkEqual("T31 notifications ephemeral maps to granted", NotificationPermissionState(rawValue: 4), .granted)
    checkEqual("T31 notifications unknown raw value maps to unknown", NotificationPermissionState(rawValue: 99), .unknown)
    check("T31 notifications authorized is granted", NotificationPermissionState.isGranted(rawValue: 2))
    check("T31 notifications provisional is granted", NotificationPermissionState.isGranted(rawValue: 3))
    check("T31 notifications ephemeral is granted", NotificationPermissionState.isGranted(rawValue: 4))
    check("T31 notifications denied is not granted", !NotificationPermissionState.isGranted(rawValue: 1))
    check("T31 notifications notDetermined is not granted", !NotificationPermissionState.isGranted(rawValue: 0))
    check("T31 notifications unknown is not granted", !NotificationPermissionState.isGranted(rawValue: 99))

    checkEqual(
        "T31 gate rejects unpaired device even with permission",
        RemoteInputPolicy.decision(isPaired: false, isEnabled: true, status: .granted),
        .ignoreUnpaired
    )
    checkEqual(
        "T31 gate rejects unpaired before disabled check",
        RemoteInputPolicy.decision(isPaired: false, isEnabled: false, status: .granted),
        .ignoreUnpaired
    )
    checkEqual(
        "T31 gate rejects disabled plugin even with permission",
        RemoteInputPolicy.decision(isPaired: true, isEnabled: false, status: .granted),
        .ignoreDisabled
    )
    checkEqual(
        "T31 gate publishes permission required when notDetermined",
        RemoteInputPolicy.decision(isPaired: true, isEnabled: true, status: .notDetermined),
        .permissionRequired(.notDetermined)
    )
    checkEqual(
        "T31 gate publishes permission required when denied",
        RemoteInputPolicy.decision(isPaired: true, isEnabled: true, status: .denied),
        .permissionRequired(.denied)
    )
    checkEqual(
        "T31 gate allows paired enabled granted input",
        RemoteInputPolicy.decision(isPaired: true, isEnabled: true, status: .granted),
        .allow
    )
}

// MARK: - T32 (US-12): pointer delta normalization, clamping and scroll math

private func testRemoteInputMath() {
    print("\nT32 — remote pointer normalization/clamping and scroll math (US-12)")
    checkEqual(
        "T32 finite pointer delta is preserved",
        RemoteInputMath.normalizePointerDelta(dx: 12.5, dy: -4.25),
        PointerDelta(dx: 12.5, dy: -4.25)
    )
    checkEqual(
        "T32 oversized positive dx is clamped",
        RemoteInputMath.normalizePointerDelta(dx: 99_999, dy: 1)?.dx,
        4096
    )
    checkEqual(
        "T32 oversized negative dx is clamped",
        RemoteInputMath.normalizePointerDelta(dx: -99_999, dy: 1)?.dx,
        -4096
    )
    checkEqual(
        "T32 oversized positive dy is clamped",
        RemoteInputMath.normalizePointerDelta(dx: 1, dy: 99_999)?.dy,
        4096
    )
    checkEqual(
        "T32 oversized negative dy is clamped",
        RemoteInputMath.normalizePointerDelta(dx: 1, dy: -99_999)?.dy,
        -4096
    )
    check(
        "T32 non-finite deltas are rejected",
        RemoteInputMath.normalizePointerDelta(dx: .infinity, dy: 1) == nil
            && RemoteInputMath.normalizePointerDelta(dx: 1, dy: .nan) == nil
    )
    check(
        "T32 sub-epsilon movement is rejected",
        RemoteInputMath.normalizePointerDelta(dx: 0.001, dy: -0.002) == nil
    )

    let bounds = RemotePointerBounds(x: 0, y: 0, width: 1440, height: 900)
    checkEqual(
        "T32 cursor clamps to bottom-right screen bounds",
        RemoteInputMath.clampedPointer(RemotePointerPoint(x: 2000, y: 1000), to: bounds),
        RemotePointerPoint(x: 1440, y: 900)
    )
    checkEqual(
        "T32 cursor clamps to top-left screen bounds",
        RemoteInputMath.clampedPointer(RemotePointerPoint(x: -10, y: -20), to: bounds),
        RemotePointerPoint(x: 0, y: 0)
    )
    let offsetBounds = RemotePointerBounds(x: -1280, y: 25, width: 1280, height: 720)
    checkEqual(
        "T32 cursor clamp respects screen origin offsets",
        RemoteInputMath.clampedPointer(RemotePointerPoint(x: 500, y: 1000), to: offsetBounds),
        RemotePointerPoint(x: 0, y: 745)
    )
    checkEqual(
        "T32 cursor move applies delta",
        RemoteInputMath.movedPointer(
            from: RemotePointerPoint(x: 100, y: 100),
            by: PointerDelta(dx: 20, dy: -30),
            in: bounds
        ),
        RemotePointerPoint(x: 120, y: 70)
    )
    checkEqual(
        "T32 cursor move clamps at top-left edge",
        RemoteInputMath.movedPointer(
            from: RemotePointerPoint(x: 10, y: 10),
            by: PointerDelta(dx: -100, dy: -100),
            in: bounds
        ),
        RemotePointerPoint(x: 0, y: 0)
    )
    checkEqual(
        "T32 cursor move clamps at bottom-right edge",
        RemoteInputMath.movedPointer(
            from: RemotePointerPoint(x: 1430, y: 890),
            by: PointerDelta(dx: 100, dy: 100),
            in: bounds
        ),
        RemotePointerPoint(x: 1440, y: 900)
    )
    let zeroSizeBounds = RemotePointerBounds(x: 10, y: 20, width: 0, height: 0)
    checkEqual(
        "T32 zero-sized bounds clamp to origin",
        RemoteInputMath.clampedPointer(RemotePointerPoint(x: 500, y: 500), to: zeroSizeBounds),
        RemotePointerPoint(x: 10, y: 20)
    )

    checkEqual(
        "T32 scroll delta maps horizontal/vertical axes",
        RemoteInputMath.scrollDelta(horizontal: 2, vertical: -3),
        RemoteScrollDelta(horizontal: 2, vertical: -3)
    )
    checkEqual(
        "T32 oversized scroll delta is clamped",
        RemoteInputMath.scrollDelta(horizontal: 100, vertical: -100),
        RemoteScrollDelta(horizontal: 32, vertical: -32)
    )
    checkEqual("T32 tiny positive scroll keeps sign", RemoteInputMath.integerWheelDelta(0.2), 1)
    checkEqual("T32 tiny negative scroll keeps sign", RemoteInputMath.integerWheelDelta(-0.2), -1)
    checkEqual("T32 zero scroll is zero", RemoteInputMath.integerWheelDelta(0), 0)
    check("T32 zero scroll delta returns nil", RemoteInputMath.scrollDelta(horizontal: 0, vertical: 0) == nil)
    check("T32 non-finite scroll returns nil", RemoteInputMath.scrollDelta(horizontal: .nan, vertical: 1) == nil)
    checkEqual("T32 numeric strings parse tolerantly", RemoteInputMath.parseNumber("12.5"), 12.5)
    check("T32 booleans are not numbers", RemoteInputMath.parseNumber(true) == nil)
    checkEqual("T32 tolerant boolean string", RemoteInputMath.parseBool("true"), true)
    checkEqual("T32 tolerant boolean number", RemoteInputMath.parseBool(0), false)
    check("T32 invalid boolean strings are rejected", RemoteInputMath.parseBool("maybe") == nil)
}

// MARK: - T33 (US-12): mousepad request parsing

private func testMousepadRequestParsing() {
    print("\nT33 — mousepad request parsing (US-12)")
    let move = MousepadRequestParser.parse(["dx": 12.0, "dy": -8.0])
    checkEqual("T33 movement delta parsed", move.movement, PointerDelta(dx: 12, dy: -8))
    checkEqual("T33 movement has no scroll", move.scroll, nil)
    checkEqual("T33 movement has no buttons", move.buttonEvents, [])
    check("T33 movement is not empty", !move.isEmpty)
    check("T33 normal movement is not clamped", !move.wasClamped)

    let oversizedMove = MousepadRequestParser.parse(["dx": 100_000, "dy": -100_000])
    checkEqual("T33 oversized movement dx clamped", oversizedMove.movement?.dx, 4096)
    checkEqual("T33 oversized movement dy clamped", oversizedMove.movement?.dy, -4096)
    check("T33 oversized movement reports clamped", oversizedMove.wasClamped)

    let invalidMove = MousepadRequestParser.parse(["dx": "abc", "dy": true])
    check("T33 invalid movement values are rejected", invalidMove.isEmpty)
    check("T33 zero movement is empty", MousepadRequestParser.parse(["dx": 0, "dy": 0]).isEmpty)
    check(
        "T33 single-axis movement defaults other axis to zero",
        MousepadRequestParser.parse(["dx": 5.0]).movement == PointerDelta(dx: 5, dy: 0)
    )

    let scrollGesture = MousepadRequestParser.parse(["scroll": true, "dx": 1.0, "dy": -2.0])
    checkEqual(
        "T33 boolean scroll uses dx/dy as scroll deltas",
        scrollGesture.scroll,
        RemoteScrollDelta(horizontal: 1, vertical: -2)
    )
    checkEqual("T33 boolean scroll does not also move", scrollGesture.movement, nil)

    let scrollClamped = MousepadRequestParser.parse(["scroll": true, "dx": 1.0, "dy": 100.0])
    checkEqual(
        "T33 oversized scroll is clamped",
        scrollClamped.scroll,
        RemoteScrollDelta(horizontal: 1, vertical: 32)
    )
    check("T33 oversized scroll reports clamped", scrollClamped.wasClamped)

    let numericScroll = MousepadRequestParser.parse(["scroll": 2])
    checkEqual(
        "T33 numeric scroll is a vertical scroll delta",
        numericScroll.scroll,
        RemoteScrollDelta(horizontal: 0, vertical: 2)
    )
    checkEqual("T33 numeric scroll has no movement", numericScroll.movement, nil)

    let invalidScroll = MousepadRequestParser.parse(["scroll": "not-a-number"])
    check("T33 invalid scroll field is ignored", invalidScroll.isEmpty)

    let moveNotScroll = MousepadRequestParser.parse(["scroll": false, "dx": 3.0, "dy": 4.0])
    checkEqual("T33 scroll=false keeps pointer movement", moveNotScroll.movement, PointerDelta(dx: 3, dy: 4))
    checkEqual("T33 scroll=false has no scroll", moveNotScroll.scroll, nil)

    let singleClick = MousepadRequestParser.parse(["singleclick": true])
    checkEqual("T33 singleclick maps to left click", singleClick.buttonEvents, [.click(.left, count: 1)])
    let leftClick = MousepadRequestParser.parse(["leftclick": true])
    checkEqual("T33 leftclick alias maps to left click", leftClick.buttonEvents, [.click(.left, count: 1)])
    let doubleClick = MousepadRequestParser.parse(["doubleclick": true])
    checkEqual("T33 doubleclick maps to double left click", doubleClick.buttonEvents, [.click(.left, count: 2)])
    let bothClick = MousepadRequestParser.parse(["singleclick": true, "doubleclick": true])
    checkEqual("T33 doubleclick takes precedence over singleclick", bothClick.buttonEvents, [.click(.left, count: 2)])
    let rightClick = MousepadRequestParser.parse(["rightclick": true])
    checkEqual("T33 rightclick maps to right click", rightClick.buttonEvents, [.click(.right, count: 1)])
    let middleClick = MousepadRequestParser.parse(["middleclick": true])
    checkEqual("T33 middleclick maps to middle click", middleClick.buttonEvents, [.click(.middle, count: 1)])
    let stringClick = MousepadRequestParser.parse(["click": "right"])
    checkEqual("T33 string click maps to button", stringClick.buttonEvents, [.click(.right, count: 1)])
    let invalidClick = MousepadRequestParser.parse(["singleclick": "maybe"])
    check("T33 invalid click flag is ignored", invalidClick.isEmpty)

    let taps = MousepadRequestParser.parse(["taps": 3])
    checkEqual("T33 taps map to repeated left clicks", taps.buttonEvents, [.click(.left, count: 3)])
    let oversizedTaps = MousepadRequestParser.parse(["taps": 99])
    checkEqual("T33 oversized taps clamp to maximum", oversizedTaps.buttonEvents, [.click(.left, count: 5)])
    check("T33 oversized taps report clamped", oversizedTaps.wasClamped)
    let tap = MousepadRequestParser.parse(["tap": true])
    checkEqual("T33 tap maps to single left click", tap.buttonEvents, [.click(.left, count: 1)])

    let singleHold = MousepadRequestParser.parse(["singlehold": true])
    checkEqual("T33 singlehold presses left button", singleHold.buttonEvents, [.down(.left)])
    let singleRelease = MousepadRequestParser.parse(["singlerelease": true])
    checkEqual("T33 singlerelease releases left button", singleRelease.buttonEvents, [.up(.left)])
    let holdTrue = MousepadRequestParser.parse(["hold": true])
    checkEqual("T33 hold true presses left button", holdTrue.buttonEvents, [.down(.left)])
    let holdFalse = MousepadRequestParser.parse(["hold": false])
    checkEqual("T33 hold false releases left button", holdFalse.buttonEvents, [.up(.left)])
    let holdRight = MousepadRequestParser.parse(["hold": "right"])
    checkEqual("T33 hold string presses named button", holdRight.buttonEvents, [.down(.right)])
    let holdMiddle = MousepadRequestParser.parse(["holdMiddle": true])
    checkEqual("T33 holdMiddle presses middle button", holdMiddle.buttonEvents, [.down(.middle)])
    let holdMiddleFalse = MousepadRequestParser.parse(["holdMiddle": false])
    checkEqual("T33 holdMiddle false releases middle button", holdMiddleFalse.buttonEvents, [.up(.middle)])
    let releaseAll = MousepadRequestParser.parse(["releaseall": true])
    checkEqual(
        "T33 releaseall releases all buttons",
        releaseAll.buttonEvents,
        [.up(.left), .up(.right), .up(.middle)]
    )
    let releaseString = MousepadRequestParser.parse(["release": "all"])
    checkEqual(
        "T33 release=all releases all buttons",
        releaseString.buttonEvents,
        [.up(.left), .up(.right), .up(.middle)]
    )
    let releaseLeft = MousepadRequestParser.parse(["release": true])
    checkEqual("T33 release=true releases left button", releaseLeft.buttonEvents, [.up(.left)])

    check(
        "T33 keyboard fields are detected in mousepad payload",
        MousepadRequestParser.hasKeyboardFields(["key": "a"])
            && MousepadRequestParser.hasKeyboardFields(["specialKey": 1])
            && !MousepadRequestParser.hasKeyboardFields(["dx": 1.0])
    )
    checkEqual(
        "T33 mousepad keyboard payload parses through remote keyboard parser",
        MousepadRequestParser.keyboardOutcome(["key": "a", "shift": true]),
        .key(RemoteKeyboardKeyEvent(key: .text("a"), modifiers: .shift))
    )
    check(
        "T33 non-keyboard payload has no keyboard outcome",
        MousepadRequestParser.keyboardOutcome(["dx": 1.0]) == nil
    )
}

// MARK: - T34 (US-12): remote keyboard parsing and key mapping

private func testRemoteKeyboardParsing() {
    print("\nT34 — remote keyboard parsing and key mapping (US-12)")
    checkEqual(
        "T34 plain text key string parses as text",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "hello"]),
        .key(RemoteKeyboardKeyEvent(key: .text("hello"), modifiers: []))
    )
    checkEqual(
        "T34 unicode text key string is preserved",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "hola ñ 你好"]),
        .key(RemoteKeyboardKeyEvent(key: .text("hola ñ 你好"), modifiers: []))
    )
    checkEqual(
        "T34 numeric-looking string key is text, not keycode",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "5"]),
        .key(RemoteKeyboardKeyEvent(key: .text("5"), modifiers: []))
    )
    checkEqual(
        "T34 specialKey zero falls through to text key",
        RemoteKeyboardProtocol.parse(
            type: "kdeconnect.remotekeyboard",
            body: ["key": "a", "specialKey": 0]
        ),
        .key(RemoteKeyboardKeyEvent(key: .text("a"), modifiers: []))
    )
    checkEqual(
        "T34 specialKey zero without key is empty",
        RemoteKeyboardProtocol.parse(
            type: "kdeconnect.remotekeyboard",
            body: ["specialKey": 0]
        ),
        .ignored(.emptyPayload)
    )
    checkEqual(
        "T34 specialKey takes precedence over key when nonzero",
        RemoteKeyboardProtocol.parse(
            type: "kdeconnect.remotekeyboard",
            body: ["key": "a", "specialKey": 12]
        ),
        .key(RemoteKeyboardKeyEvent(key: .special(.returnKey), modifiers: []))
    )

    let namedSpecials: [(String, RemoteSpecialKey)] = [
        ("Return", .returnKey),
        ("enter", .returnKey),
        ("KEYCODE_ENTER", .returnKey),
        ("Backspace", .backspace),
        ("Tab", .tab),
        ("Escape", .escape),
        ("Delete", .deleteForward),
        ("Left", .left),
        ("Right", .right),
        ("Up", .up),
        ("Down", .down),
        ("PageUp", .pageUp),
        ("Page_Down", .pageDown),
        ("Home", .home),
        ("End", .end),
        ("F5", .f5),
        ("f12", .f12),
        ("space", .space)
    ]
    for (name, expected) in namedSpecials {
        checkEqual(
            "T34 named key \(name) maps to \(expected)",
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": name]),
            .key(RemoteKeyboardKeyEvent(key: .special(expected), modifiers: []))
        )
    }

    let kdeSpecialCodes: [(Int, RemoteSpecialKey)] = [
        (1, .backspace),
        (2, .tab),
        (4, .left),
        (5, .up),
        (6, .right),
        (7, .down),
        (8, .pageUp),
        (9, .pageDown),
        (10, .home),
        (11, .end),
        (12, .returnKey),
        (13, .deleteForward),
        (14, .escape),
        (25, .f5),
        (32, .f12)
    ]
    for (code, expected) in kdeSpecialCodes {
        checkEqual(
            "T34 KDE specialKey \(code) maps to \(expected)",
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["specialKey": code]),
            .key(RemoteKeyboardKeyEvent(key: .special(expected), modifiers: []))
        )
    }
    checkEqual(
        "T34 unknown KDE specialKey is rejected",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["specialKey": 99]),
        .ignored(.unknownKey)
    )
    checkEqual(
        "T34 unmapped KDE specialKey code is rejected",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["specialKey": 15]),
        .ignored(.unknownKey)
    )

    let androidKeycodes: [(Int, RemoteSpecialKey)] = [
        (66, .returnKey),
        (67, .backspace),
        (61, .tab),
        (111, .escape),
        (112, .deleteForward),
        (19, .up),
        (20, .down),
        (21, .left),
        (22, .right),
        (92, .pageUp),
        (93, .pageDown),
        (122, .home),
        (123, .end),
        (131, .f1),
        (142, .f12)
    ]
    for (code, expected) in androidKeycodes {
        checkEqual(
            "T34 Android keycode \(code) maps to \(expected)",
            RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": code]),
            .key(RemoteKeyboardKeyEvent(key: .special(expected), modifiers: []))
        )
    }
    checkEqual(
        "T34 unknown Android keycode is rejected",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": 9999]),
        .ignored(.unknownKey)
    )
    checkEqual(
        "T34 fractional numeric keycode is rejected",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": 66.5]),
        .ignored(.unknownKey)
    )
    checkEqual(
        "T34 unknown KEYCODE name is rejected",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "KEYCODE_UNKNOWN"]),
        .ignored(.unknownKey)
    )
    checkEqual(
        "T34 out-of-range function key name is rejected",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "f13"]),
        .ignored(.unknownKey)
    )
    checkEqual(
        "T34 modifier-only key names are ignored safely",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "Shift"]),
        .ignored(.modifierOnly)
    )

    checkEqual(
        "T34 modifier flags are parsed for text",
        RemoteKeyboardProtocol.parse(
            type: "kdeconnect.remotekeyboard",
            body: ["key": "c", "shift": true, "ctrl": true, "alt": true, "super": true]
        ),
        .key(RemoteKeyboardKeyEvent(key: .text("c"), modifiers: [.shift, .control, .option, .command]))
    )
    checkEqual(
        "T34 malformed modifier flags are ignored safely",
        RemoteKeyboardProtocol.parse(
            type: "kdeconnect.remotekeyboard",
            body: ["key": "a", "shift": "maybe", "ctrl": "yes"]
        ),
        .key(RemoteKeyboardKeyEvent(key: .text("a"), modifiers: .control))
    )
    checkEqual(
        "T34 keyState press is applied",
        RemoteKeyboardProtocol.parse(
            type: "kdeconnect.remotekeyboard",
            body: ["key": "a", "keyState": "press"]
        ),
        .key(RemoteKeyboardKeyEvent(key: .text("a"), modifiers: []))
    )
    checkEqual(
        "T34 keyState release is ignored",
        RemoteKeyboardProtocol.parse(
            type: "kdeconnect.remotekeyboard",
            body: ["key": "a", "keyState": "release"]
        ),
        .ignored(.keyRelease)
    )
    checkEqual(
        "T34 boolean keyState false is a release",
        RemoteKeyboardProtocol.parse(
            type: "kdeconnect.remotekeyboard",
            body: ["key": "a", "keyState": false]
        ),
        .ignored(.keyRelease)
    )
    checkEqual(
        "T34 unknown keyState value is rejected",
        RemoteKeyboardProtocol.parse(
            type: "kdeconnect.remotekeyboard",
            body: ["key": "a", "keyState": "sideways"]
        ),
        .ignored(.invalidKeyState)
    )
    checkEqual(
        "T34 empty key is rejected",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "   "]),
        .ignored(.emptyPayload)
    )
    checkEqual(
        "T34 missing key is rejected",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["shift": true]),
        .ignored(.emptyPayload)
    )
    checkEqual(
        "T34 NUL in key text is rejected",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.remotekeyboard", body: ["key": "a\u{0}b"]),
        .ignored(.malformed)
    )
    checkEqual(
        "T34 oversized text is rejected",
        RemoteKeyboardProtocol.parse(
            type: "kdeconnect.remotekeyboard",
            body: ["key": String(repeating: "a", count: 257)]
        ),
        .ignored(.oversized)
    )
    checkEqual(
        "T34 256-byte text is accepted",
        RemoteKeyboardProtocol.parse(
            type: "kdeconnect.remotekeyboard",
            body: ["key": String(repeating: "a", count: 256)]
        ),
        .key(RemoteKeyboardKeyEvent(key: .text(String(repeating: "a", count: 256)), modifiers: []))
    )

    checkEqual(
        "T34 keyboardstate true is accepted",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.keyboardstate", body: ["state": true]),
        .keyboardState(true)
    )
    checkEqual(
        "T34 mousepad keyboardstate false is accepted",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.mousepad.keyboardstate", body: ["state": "false"]),
        .keyboardState(false)
    )
    checkEqual(
        "T34 invalid keyboardstate is rejected",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.mousepad.keyboardstate", body: ["state": "maybe"]),
        .ignored(.invalidKeyState)
    )
    checkEqual(
        "T34 unknown packet type is rejected",
        RemoteKeyboardProtocol.parse(type: "kdeconnect.ping", body: ["key": "a"]),
        .ignored(.malformed)
    )

    checkEqual("T34 backspace virtual key code", RemoteSpecialKey.backspace.virtualKeyCode, 0x33)
    checkEqual("T34 return virtual key code", RemoteSpecialKey.returnKey.virtualKeyCode, 0x24)
    checkEqual("T34 escape virtual key code", RemoteSpecialKey.escape.virtualKeyCode, 0x35)
    checkEqual("T34 left arrow virtual key code", RemoteSpecialKey.left.virtualKeyCode, 0x7B)
    checkEqual("T34 page down virtual key code", RemoteSpecialKey.pageDown.virtualKeyCode, 0x79)
    checkEqual("T34 F5 virtual key code", RemoteSpecialKey.f5.virtualKeyCode, 0x60)
    checkEqual("T34 B virtual key code", RemoteSpecialKey.keyB.virtualKeyCode, 0x0B)
    checkEqual(
        "T34 special key virtual key codes are unique",
        RemoteSpecialKey.allCases.count,
        Set(RemoteSpecialKey.allCases.map { $0.virtualKeyCode }).count
    )
}

// MARK: - T35 (US-13): presenter action parsing and key mapping

private func testPresenterProtocol() {
    print("\nT35 — presenter action parsing and key mapping (US-13)")
    for action in PresenterAction.allCases {
        checkEqual(
            "T35 presenter action \(action.rawValue) parses from action field",
            PresenterProtocol.parse(["action": action.rawValue]).action,
            action
        )
        checkEqual(
            "T35 presenter action \(action.rawValue) parses from boolean flag",
            PresenterProtocol.parse([action.rawValue: true]).action,
            action
        )
    }

    let aliases: [(String, PresenterAction)] = [
        ("left", .goLeft),
        ("Right", .goRight),
        ("up", .goUp),
        ("down", .goDown),
        ("next", .goNext),
        ("pagedown", .goNext),
        ("previous", .goPrevious),
        ("prev", .goPrevious),
        ("page_up", .goPrevious),
        ("first", .goBegin),
        ("home", .goBegin),
        ("last", .goEnd),
        ("end", .goEnd),
        ("fullscreen", .goFullscreen),
        ("go_FullScreen", .goFullscreen),
        ("f5", .goFullscreen),
        ("blackscreen", .goBlackScreen),
        ("blank", .goBlackScreen),
        ("b", .goBlackScreen),
        ("escape", .escape),
        ("esc", .escape),
        ("zoomIn", .zoomIn),
        ("zoom+", .zoomIn),
        ("zoomOut", .zoomOut),
        ("zoom-", .zoomOut)
    ]
    for (alias, expected) in aliases {
        checkEqual(
            "T35 presenter alias \(alias) maps to \(expected)",
            PresenterActionParser.action(from: alias),
            expected
        )
    }

    checkEqual(
        "T35 nested action dictionary parses boolean flag",
        PresenterProtocol.parse(["action": ["goEnd": true]]).action,
        .goEnd
    )
    checkEqual(
        "T35 false boolean action flag is ignored",
        PresenterProtocol.parse(["goNext": false]).action,
        nil
    )
    check("T35 unknown action string is empty", PresenterProtocol.parse(["action": "dance"]).isEmpty)

    let stop = PresenterProtocol.parse(["stop": true])
    check("T35 stop packet is parsed", stop.stop)
    check("T35 stop packet is not empty", !stop.isEmpty)
    let stopAlias = PresenterProtocol.parse(["action": "stop"])
    check("T35 stop action alias is parsed", stopAlias.stop)
    let endSession = PresenterProtocol.parse(["endSession": true])
    check("T35 endSession flag is parsed as stop", endSession.stop)
    check("T35 stop false is empty", PresenterProtocol.parse(["stop": false]).isEmpty)

    let pointer = PresenterProtocol.parse(["dx": 25.5, "dy": -10.0])
    checkEqual("T35 pointer delta parsed", pointer.pointerDelta, PointerDelta(dx: 25.5, dy: -10))
    check("T35 pointer is not clamped", !pointer.wasClamped)
    let oversized = PresenterProtocol.parse(["dx": 100_000, "dy": -100_000])
    checkEqual("T35 oversized pointer dx clamped", oversized.pointerDelta?.dx, 4096)
    checkEqual("T35 oversized pointer dy clamped", oversized.pointerDelta?.dy, -4096)
    check("T35 oversized pointer reports clamped", oversized.wasClamped)
    check("T35 zero pointer is empty", PresenterProtocol.parse(["dx": 0, "dy": 0]).isEmpty)
    let tinyGyro = PresenterProtocol.parse(["dx": 0.0005, "dy": -0.0002])
    checkEqual("T35 tiny gyro pointer is preserved", tinyGyro.pointerDelta, PointerDelta(dx: 0.0005, dy: -0.0002))
    check("T35 tiny gyro pointer is visible", !tinyGyro.isEmpty)
    check(
        "T35 action and pointer can coexist",
        PresenterProtocol.parse(["action": "goNext", "dx": 1.0, "dy": 0.0]).action == .goNext
            && PresenterProtocol.parse(["action": "goNext", "dx": 1.0, "dy": 0.0]).pointerDelta == PointerDelta(dx: 1, dy: 0)
    )

    checkEqual("T35 goLeft maps to left arrow", PresenterActionParser.targetKey(for: .goLeft), .left)
    checkEqual("T35 goRight maps to right arrow", PresenterActionParser.targetKey(for: .goRight), .right)
    checkEqual("T35 goUp maps to up arrow", PresenterActionParser.targetKey(for: .goUp), .up)
    checkEqual("T35 goDown maps to down arrow", PresenterActionParser.targetKey(for: .goDown), .down)
    checkEqual("T35 goNext maps to page down", PresenterActionParser.targetKey(for: .goNext), .pageDown)
    checkEqual("T35 goPrevious maps to page up", PresenterActionParser.targetKey(for: .goPrevious), .pageUp)
    checkEqual("T35 goBegin maps to home", PresenterActionParser.targetKey(for: .goBegin), .home)
    checkEqual("T35 goEnd maps to end", PresenterActionParser.targetKey(for: .goEnd), .end)
    checkEqual("T35 goFullscreen maps to F5", PresenterActionParser.targetKey(for: .goFullscreen), .f5)
    checkEqual("T35 goBlackScreen maps to B", PresenterActionParser.targetKey(for: .goBlackScreen), .keyB)
    checkEqual("T35 escape maps to escape key", PresenterActionParser.targetKey(for: .escape), .escape)
    check("T35 zoom in has no standalone special key", PresenterActionParser.targetKey(for: .zoomIn) == nil)
    check("T35 zoom out has no standalone special key", PresenterActionParser.targetKey(for: .zoomOut) == nil)
    checkEqual(
        "T35 presenter key mapping uses expected virtual key codes",
        [
            PresenterActionParser.targetKey(for: .goNext)?.virtualKeyCode,
            PresenterActionParser.targetKey(for: .goPrevious)?.virtualKeyCode,
            PresenterActionParser.targetKey(for: .goFullscreen)?.virtualKeyCode,
            PresenterActionParser.targetKey(for: .goBlackScreen)?.virtualKeyCode
        ],
        [0x79, 0x74, 0x60, 0x0B]
    )
    checkEqual("T35 presenter action count includes escape and zoom", PresenterAction.allCases.count, 13)
    // Android PresenterPlugin sends these through kdeconnect.mousepad.request.
    checkEqual("T35 mousepad specialKey 8 maps to previous", PresenterActionParser.action(fromMousepadBody: ["specialKey": 8]), .goPrevious)
    checkEqual("T35 mousepad specialKey 9 maps to next", PresenterActionParser.action(fromMousepadBody: ["specialKey": 9]), .goNext)
    checkEqual("T35 mousepad specialKey 25 maps to fullscreen", PresenterActionParser.action(fromMousepadBody: ["specialKey": 25]), .goFullscreen)
    checkEqual("T35 mousepad specialKey 14 maps to escape", PresenterActionParser.action(fromMousepadBody: ["specialKey": 14]), .escape)
    checkEqual("T35 mousepad ctrl+plus maps to zoom in", PresenterActionParser.action(fromMousepadBody: ["key": "+", "ctrl": true]), .zoomIn)
    checkEqual("T35 mousepad ctrl+minus maps to zoom out", PresenterActionParser.action(fromMousepadBody: ["key": "-", "ctrl": true]), .zoomOut)
    check("T35 mousepad unmodified plus is not zoom", PresenterActionParser.action(fromMousepadBody: ["key": "+", "ctrl": false]) == nil)
    check("T35 mousepad ordinary text is not a presenter action", PresenterActionParser.action(fromMousepadBody: ["key": "a"]) == nil)
    check("T35 mousepad non-presenter special key is ignored", PresenterActionParser.action(fromMousepadBody: ["specialKey": 12]) == nil)
}

// MARK: - T48 (US-13): presenter pointer overlay math and Android mousepad key mapping
// (covered alongside T35; kept as its own section label for traceability)

private func testPresenterPointerOverlayAndMousepadMapping() {
    print("\nT48 — presenter pointer overlay math and Android mousepad action mapping (US-13)")
    var pointer = PresenterPointerState()
    checkEqual("T48 pointer starts centered x", pointer.x, 0.5)
    checkEqual("T48 pointer starts centered y", pointer.y, 0.5)
    check("T48 pointer starts hidden", !pointer.isVisible)
    check("T48 pointer delta applies", pointer.applyDelta(dx: 0.1, dy: 0.05, aspectRatio: 2.0))
    check("T48 pointer becomes visible on movement", pointer.isVisible)
    check("T48 pointer accumulates x", abs(pointer.x - 0.6) < 1e-9)
    check("T48 pointer scales y by aspect ratio", abs(pointer.y - 0.6) < 1e-9)
    check("T48 pointer clamps at right/bottom", {
        var p = PresenterPointerState()
        _ = p.applyDelta(dx: 5, dy: 5, aspectRatio: 1)
        return p.x == 1 && p.y == 1
    }())
    check("T48 pointer clamps at left/top", {
        var p = PresenterPointerState()
        _ = p.applyDelta(dx: -5, dy: -5, aspectRatio: 1)
        return p.x == 0 && p.y == 0
    }())
    check("T48 pointer accepts screen dimensions", {
        var p = PresenterPointerState()
        _ = p.applyDelta(dx: 0.1, dy: 0.1, screenWidth: 1920, screenHeight: 1080)
        return abs(p.x - 0.6) < 1e-9 && abs(p.y - (0.5 + 0.1 * (1920.0 / 1080.0))) < 1e-9
    }())
    var invalidPointer = PresenterPointerState()
    check("T48 non-finite pointer delta rejected", !invalidPointer.applyDelta(dx: .nan, dy: 0.1, aspectRatio: 1))
    check("T48 zero aspect ratio rejected", !invalidPointer.applyDelta(dx: 0.1, dy: 0.1, aspectRatio: 0))
    check("T48 invalid pointer update keeps hidden", !invalidPointer.isVisible)
    pointer.stop()
    check("T48 stop hides pointer overlay", !pointer.isVisible)
    checkEqual("T48 stop resets pointer x", pointer.x, 0.5)
    checkEqual("T48 stop resets pointer y", pointer.y, 0.5)
    checkEqual("T48 presenter overlay hide delay matches upstream 500ms", PresenterProtocol.pointerHideDelay, 0.5)

    // Exact Android PresenterPlugin mousepad.request payloads (KeyListenerView map).
    let payloads: [([String: Any], PresenterAction?)] = [
        (["specialKey": 8], .goPrevious),
        (["specialKey": 9], .goNext),
        (["specialKey": 25], .goFullscreen),
        (["specialKey": 14], .escape),
        (["key": "+", "ctrl": true], .zoomIn),
        (["key": "-", "ctrl": true], .zoomOut),
        (["key": "+"], nil),
        (["specialKey": 12], nil),
        (["dx": 0.25, "dy": -0.1], nil)
    ]
    for (body, expected) in payloads {
        checkEqual(
            "T48 Android mousepad payload \(body) maps to \(String(describing: expected))",
            PresenterActionParser.action(fromMousepadBody: body),
            expected
        )
    }
    check("T48 Android presenter pointer packet has no action", PresenterProtocol.parse(["dx": 0.02, "dy": -0.01]).action == nil)
    check("T48 Android presenter stop packet hides pointer", PresenterProtocol.parse(["stop": true]).stop)
}

// MARK: - T49: preferences category model for custom top category bar

private func testPreferencesCategories() {
    print("\nT49 — preferences categories and localized labels")
    checkEqual("T49 preferences category order", PreferencesCategory.allCases.map(\.rawValue), ["general", "devices", "plugins", "permissions", "updates", "privacy", "about"])
    checkEqual("T49 preferences title keys", PreferencesCategory.allCases.map(\.titleKey), ["General", "Devices", "Plugins", "Permissions", "Updates", "Privacy", "About"])
    checkEqual("T49 preferences title keys are unique", Set(PreferencesCategory.allCases.map(\.titleKey)).count, 7)
    check("T49 preferences icons are all non-empty", PreferencesCategory.allCases.allSatisfy { !$0.systemImage.isEmpty })
    checkEqual("T49 preferences accessibility identifiers are unique", Set(PreferencesCategory.allCases.map(\.accessibilityIdentifier)).count, 7)
    checkEqual("T49 preferences general identifier", PreferencesCategory.general.accessibilityIdentifier, "preferences.category.general")
}

// MARK: - T36 (US-22/US-12/US-13): remote input activity/inactivity and inhibit state

private func testRemoteInputActivityState() {
    print("\nT36 — remote input activity/inactivity and inhibit state (US-22)")
    let start = Date(timeIntervalSince1970: 1_000_000)
    var state = RemoteInputActivityState()
    checkEqual("T36 default inactivity timeout is 5s", state.inactivityTimeout, 5.0)
    check("T36 initially inactive", !state.isActive)
    checkEqual("T36 initial remaining time is zero", state.remainingTime(at: start), 0)
    checkEqual("T36 first activity transitions to active", state.recordActivity(at: start), true)
    check("T36 active after first activity", state.isActive)
    checkEqual("T36 deadline is activity plus timeout", state.expiresAt, start.addingTimeInterval(5))
    checkEqual("T36 remaining time at activity", state.remainingTime(at: start), 5)
    checkEqual(
        "T36 repeated activity stays active without retransition",
        state.recordActivity(at: start.addingTimeInterval(3)),
        false
    )
    checkEqual("T36 repeated activity extends deadline", state.expiresAt, start.addingTimeInterval(8))
    checkEqual(
        "T36 remaining time after refresh",
        state.remainingTime(at: start.addingTimeInterval(3)),
        5
    )
    checkEqual(
        "T36 not expired before timeout",
        state.expireIfNeeded(at: start.addingTimeInterval(7.9)),
        false
    )
    check("T36 still active before timeout", state.isActive)
    checkEqual(
        "T36 expires at timeout",
        state.expireIfNeeded(at: start.addingTimeInterval(8)),
        true
    )
    check("T36 inactive after timeout", !state.isActive)
    checkEqual(
        "T36 second expiry is a no-op",
        state.expireIfNeeded(at: start.addingTimeInterval(9)),
        false
    )
    checkEqual(
        "T36 remaining time after expiry is zero",
        state.remainingTime(at: start.addingTimeInterval(9)),
        0
    )

    check("T36 reactivates after expiry", state.recordActivity(at: start.addingTimeInterval(20)))
    checkEqual("T36 stop reports transition", state.stop(), true)
    check("T36 inactive after stop", !state.isActive)
    checkEqual("T36 stop on inactive is a no-op", state.stop(), false)

    var custom = RemoteInputActivityState(inactivityTimeout: 1.5)
    checkEqual("T36 custom timeout is respected", custom.inactivityTimeout, 1.5)
    _ = custom.recordActivity(at: start)
    checkEqual(
        "T36 custom timeout expires at 1.5s",
        custom.expireIfNeeded(at: start.addingTimeInterval(1.5)),
        true
    )
    var zeroTimeout = RemoteInputActivityState(inactivityTimeout: 0)
    checkEqual("T36 zero timeout falls back to default", zeroTimeout.inactivityTimeout, 5.0)
    var negativeTimeout = RemoteInputActivityState(inactivityTimeout: -1)
    checkEqual("T36 negative timeout falls back to default", negativeTimeout.inactivityTimeout, 5.0)
    var infiniteTimeout = RemoteInputActivityState(inactivityTimeout: .infinity)
    checkEqual("T36 infinite timeout falls back to default", infiniteTimeout.inactivityTimeout, 5.0)

    // Activity state drives the ref-counted screensaver assertion ledger.
    var ledger = ScreensaverAssertionLedger()
    var activity = RemoteInputActivityState()
    let token = "device:A"
    let activated = activity.recordActivity(at: start)
    checkEqual(
        "T36 first remote activity creates assertion",
        activated ? ledger.begin(token: token) : .none,
        .create
    )
    check("T36 assertion active while activity active", ledger.isActive)
    _ = activity.recordActivity(at: start.addingTimeInterval(4))
    checkEqual(
        "T36 activity refresh keeps existing assertion",
        ledger.begin(token: token),
        .none
    )
    checkEqual(
        "T36 inactivity expires tracker",
        activity.expireIfNeeded(at: start.addingTimeInterval(9)),
        true
    )
    checkEqual(
        "T36 inactivity releases assertion",
        ledger.end(token: token),
        .release
    )
    check("T36 assertion inactive after inactivity timeout", !ledger.isActive)

    // Multiple sources on one device release the assertion only after the last.
    var multiLedger = ScreensaverAssertionLedger()
    let mousepadToken = "device:A|mousepad"
    let keyboardToken = "device:A|remotekeyboard"
    _ = multiLedger.begin(token: mousepadToken)
    _ = multiLedger.begin(token: keyboardToken)
    checkEqual(
        "T36 stopping one source keeps assertion",
        multiLedger.end(token: mousepadToken),
        .none
    )
    check("T36 assertion still active for remaining source", multiLedger.isActive)
    checkEqual(
        "T36 stopping last source releases assertion",
        multiLedger.end(token: keyboardToken),
        .release
    )
}

// MARK: - T37 (US-20): digitizer normalization, rejection and session lifecycle

private func testDigitizerProtocol() {
    print("\nT37 — digitizer normalization, rejection and session lifecycle (US-20)")
    let start = DigitizerProtocol.parseSession([
        "action": "start",
        "width": 4096,
        "height": 2048,
        "resolutionX": 10000,
        "resolutionY": 10000
    ])
    guard case .start(let session) = start else {
        check("T37 valid session start parses", false, "got \(start)")
        return
    }
    check("T37 valid session start parses", true)
    checkEqual("T37 session width", session.width, 4096)
    checkEqual("T37 session height", session.height, 2048)
    checkEqual("T37 session resolutionX", session.resolutionX, 10000)
    checkEqual("T37 absolute session is not normalized", session.isNormalized, false)
    checkEqual("T37 session end action", DigitizerProtocol.parseSession(["action": "end"]), .end)
    checkEqual("T37 session end alias STOP", DigitizerProtocol.parseSession(["action": " STOP "]), .end)
    checkEqual("T37 session end boolean flag", DigitizerProtocol.parseSession(["stop": true]), .end)
    checkEqual("T37 session active false ends", DigitizerProtocol.parseSession(["active": false]), .end)

    let normalizedStart = DigitizerProtocol.parseSession(["action": "start"])
    guard case .start(let normalizedSession) = normalizedStart else {
        check("T37 normalized session without dimensions parses", false, "got \(normalizedStart)")
        return
    }
    check("T37 normalized session without dimensions parses", true)
    checkEqual("T37 normalized default width", normalizedSession.width, 1)
    checkEqual("T37 normalized default height", normalizedSession.height, 1)
    checkEqual("T37 normalized session flag", normalizedSession.isNormalized, true)

    if case .start(let flaggedSession) = DigitizerProtocol.parseSession([
        "action": "start", "width": 1000, "height": 1000, "normalized": true
    ]) {
        checkEqual("T37 explicit normalized flag is honored", flaggedSession.isNormalized, true)
    } else {
        check("T37 explicit normalized flag is honored", false)
    }

    let invalidSessions = [
        DigitizerProtocol.parseSession([:]) == .invalid(.missingAction),
        DigitizerProtocol.parseSession(["action": "dance"]) == .invalid(.unknownAction),
        DigitizerProtocol.parseSession(["action": 5]) == .invalid(.malformed),
        DigitizerProtocol.parseSession(["action": "start", "width": 100]) == .invalid(.invalidDimensions),
        DigitizerProtocol.parseSession(["action": "start", "width": -1, "height": 100]) == .invalid(.invalidDimensions),
        DigitizerProtocol.parseSession(["action": "start", "width": 0, "height": 100]) == .invalid(.invalidDimensions),
        DigitizerProtocol.parseSession(["action": "start", "width": Double.nan, "height": 100]) == .invalid(.invalidDimensions),
        DigitizerProtocol.parseSession(["action": "start", "width": Double.infinity, "height": 100]) == .invalid(.invalidDimensions),
        DigitizerProtocol.parseSession(["action": "start", "width": "wide", "height": 100]) == .invalid(.invalidDimensions),
        DigitizerProtocol.parseSession(["action": "start", "width": 100, "height": 100, "resolutionX": 0]) == .invalid(.invalidResolution),
        DigitizerProtocol.parseSession(["action": "start", "width": 100, "height": 100, "resolutionY": -5]) == .invalid(.invalidResolution),
        DigitizerProtocol.parseSession(["action": "start", "width": 100, "height": 100, "resolutionX": Double.infinity]) == .invalid(.invalidResolution),
        DigitizerProtocol.parseSession(["active": "maybe"]) == .invalid(.invalidState),
        DigitizerProtocol.parseSession(["action": "start", "width": 100, "height": 100, "normalized": "maybe"]) == .invalid(.malformed)
    ]
    check("T37 malformed/out-of-range session packets are rejected", invalidSessions.allSatisfy { $0 })

    let absSession = DigitizerSession(width: 4096, height: 2048, resolutionX: 10000, resolutionY: 10000, isNormalized: false)
    let event = DigitizerProtocol.parseEvent([
        "x": 2048, "y": 1024, "pressure": 0.5, "active": true, "touching": true, "tool": "Pen"
    ], session: absSession)
    guard case .event(let parsedEvent) = event else {
        check("T37 absolute coordinates normalize", false, "got \(event)")
        return
    }
    check("T37 absolute coordinates normalize", true)
    checkEqual("T37 normalized x", parsedEvent.normalizedX, 0.5)
    checkEqual("T37 normalized y", parsedEvent.normalizedY, 0.5)
    checkEqual("T37 pressure preserved", parsedEvent.pressure, 0.5)
    checkEqual("T37 active preserved", parsedEvent.active, true)
    checkEqual("T37 touching preserved", parsedEvent.touching, true)
    checkEqual("T37 tool preserved", parsedEvent.tool, .pen)
    checkEqual("T37 active touching is not lift", parsedEvent.isLift, false)

    if case .event(let maxEvent) = DigitizerProtocol.parseEvent(["x": 4096, "y": 2048], session: absSession) {
        checkEqual("T37 x at tablet width maps to 1.0", maxEvent.normalizedX, 1.0)
        checkEqual("T37 y at tablet height maps to 1.0", maxEvent.normalizedY, 1.0)
    } else {
        check("T37 boundary coordinates accepted", false)
    }
    if case .event(let stringEvent) = DigitizerProtocol.parseEvent(["x": "2048", "y": "1024"], session: absSession) {
        checkEqual("T37 numeric strings tolerated", stringEvent.normalizedX, 0.5)
    } else {
        check("T37 numeric strings tolerated", false)
    }

    let normSession = DigitizerSession(width: 1, height: 1, resolutionX: 1, resolutionY: 1, isNormalized: true)
    if case .event(let normEvent) = DigitizerProtocol.parseEvent(["x": 0.25, "y": 0.75], session: normSession) {
        checkEqual("T37 normalized x preserved", normEvent.normalizedX, 0.25)
        checkEqual("T37 normalized y preserved", normEvent.normalizedY, 0.75)
    } else {
        check("T37 normalized coordinates accepted", false)
    }

    let rejectedEvents = [
        DigitizerProtocol.parseEvent(["x": 1, "y": 1], session: nil) == .ignored(.noSession),
        DigitizerProtocol.parseEvent([:], session: absSession) == .ignored(.empty),
        DigitizerProtocol.parseEvent(["x": 1], session: absSession) == .ignored(.partialCoordinates),
        DigitizerProtocol.parseEvent(["x": 4097, "y": 1], session: absSession) == .ignored(.outOfRange),
        DigitizerProtocol.parseEvent(["x": -1, "y": 1], session: absSession) == .ignored(.outOfRange),
        DigitizerProtocol.parseEvent(["x": 1, "y": 2049], session: absSession) == .ignored(.outOfRange),
        DigitizerProtocol.parseEvent(["x": 1.1, "y": 0.5], session: normSession) == .ignored(.outOfRange),
        DigitizerProtocol.parseEvent(["x": -0.1, "y": 0.5], session: normSession) == .ignored(.outOfRange),
        DigitizerProtocol.parseEvent(["x": Double.nan, "y": 1], session: absSession) == .ignored(.nonFinite),
        DigitizerProtocol.parseEvent(["x": 1, "y": Double.infinity], session: absSession) == .ignored(.nonFinite),
        DigitizerProtocol.parseEvent(["x": "abc", "y": 1], session: absSession) == .ignored(.malformed),
        DigitizerProtocol.parseEvent(["x": true, "y": 1], session: absSession) == .ignored(.malformed),
        DigitizerProtocol.parseEvent(["pressure": -0.1], session: absSession) == .ignored(.invalidPressure),
        DigitizerProtocol.parseEvent(["pressure": 1.1], session: absSession) == .ignored(.invalidPressure),
        DigitizerProtocol.parseEvent(["pressure": Double.nan], session: absSession) == .ignored(.invalidPressure),
        DigitizerProtocol.parseEvent(["active": "maybe"], session: absSession) == .ignored(.invalidState),
        DigitizerProtocol.parseEvent(["touching": "maybe"], session: absSession) == .ignored(.invalidState),
        DigitizerProtocol.parseEvent(["tool": "brush"], session: absSession) == .ignored(.invalidTool),
        DigitizerProtocol.parseEvent(["tool": 5], session: absSession) == .ignored(.invalidTool),
        DigitizerProtocol.parseEvent(["x": 5000, "y": 100, "touching": false], session: absSession) == .ignored(.outOfRange)
    ]
    check("T37 invalid digitizer packets are rejected atomically", rejectedEvents.allSatisfy { $0 })

    if case .event(let liftEvent) = DigitizerProtocol.parseEvent(["touching": false], session: absSession) {
        check("T37 touching false is lift", liftEvent.isLift)
    } else {
        check("T37 touching false is lift", false)
    }
    if case .event(let activeLift) = DigitizerProtocol.parseEvent(["active": false], session: absSession) {
        check("T37 active false is lift", activeLift.isLift)
    } else {
        check("T37 active false is lift", false)
    }
    if case .event(let rubberEvent) = DigitizerProtocol.parseEvent(["tool": "eraser"], session: absSession) {
        checkEqual("T37 eraser tool alias maps to rubber", rubberEvent.tool, .rubber)
    } else {
        check("T37 eraser tool alias maps to rubber", false)
    }

    let bounds = RemotePointerBounds(x: 0, y: 0, width: 1000, height: 500)
    checkEqual(
        "T37 screen point maps normalized coordinates",
        DigitizerMath.screenPoint(normalizedX: 0.5, normalizedY: 0.25, in: bounds),
        RemotePointerPoint(x: 500, y: 125)
    )
    let offsetBounds = RemotePointerBounds(x: -1280, y: 25, width: 1280, height: 720)
    checkEqual(
        "T37 screen point respects screen origin",
        DigitizerMath.screenPoint(normalizedX: 1, normalizedY: 1, in: offsetBounds),
        RemotePointerPoint(x: 0, y: 745)
    )
    check(
        "T37 screen point clamps normalized range",
        DigitizerMath.screenPoint(normalizedX: 2, normalizedY: -1, in: bounds) == RemotePointerPoint(x: 1000, y: 0)
    )
    check(
        "T37 screen point rejects invalid bounds",
        DigitizerMath.screenPoint(normalizedX: 0.5, normalizedY: 0.5, in: RemotePointerBounds(x: 0, y: 0, width: 0, height: 100)) == nil
    )
    check(
        "T37 screen point rejects non-finite input",
        DigitizerMath.screenPoint(normalizedX: .nan, normalizedY: 0.5, in: bounds) == nil
    )

    var machine = DigitizerStateMachine()
    check("T37 state machine starts without session", !machine.isSessionActive)
    checkEqual(
        "T37 event without session emits nothing",
        machine.apply(DigitizerEvent(normalizedX: 0.5, normalizedY: 0.5, pressure: nil, active: true, touching: nil, tool: nil)),
        []
    )
    checkEqual("T37 start session emits no actions when idle", machine.startSession(absSession), [])
    check("T37 machine session active", machine.isSessionActive)
    let hover = machine.apply(DigitizerEvent(normalizedX: 0.25, normalizedY: 0.25, pressure: nil, active: true, touching: nil, tool: nil))
    checkEqual(
        "T37 hover emits hover action",
        hover,
        [.hover(DigitizerPoint(normalizedX: 0.25, normalizedY: 0.25), pressure: nil)]
    )
    let down = machine.apply(DigitizerEvent(normalizedX: nil, normalizedY: nil, pressure: 0.4, active: nil, touching: true, tool: .pen))
    checkEqual(
        "T37 touch emits penDown",
        down,
        [.penDown(DigitizerPoint(normalizedX: 0.25, normalizedY: 0.25), pressure: 0.4)]
    )
    check("T37 machine touching", machine.isTouching)
    let drag = machine.apply(DigitizerEvent(normalizedX: 0.5, normalizedY: 0.5, pressure: 0.7, active: nil, touching: nil, tool: nil))
    checkEqual(
        "T37 drag emits penDrag",
        drag,
        [.penDrag(DigitizerPoint(normalizedX: 0.5, normalizedY: 0.5), pressure: 0.7)]
    )
    let lift = machine.apply(DigitizerEvent(normalizedX: nil, normalizedY: nil, pressure: nil, active: nil, touching: false, tool: nil))
    checkEqual(
        "T37 lift emits penUp",
        lift,
        [.penUp(DigitizerPoint(normalizedX: 0.5, normalizedY: 0.5), pressure: 0.7)]
    )
    check("T37 machine not touching after lift", !machine.isTouching)
    let secondLift = machine.apply(DigitizerEvent(normalizedX: nil, normalizedY: nil, pressure: nil, active: nil, touching: false, tool: nil))
    checkEqual("T37 repeated lift does not duplicate penUp", secondLift, [])
    let rubberHover = machine.apply(DigitizerEvent(normalizedX: 0.1, normalizedY: 0.2, pressure: nil, active: true, touching: nil, tool: .rubber))
    check("T37 rubber tool hover", rubberHover.count == 1 && machine.tool == .rubber)
    _ = machine.apply(DigitizerEvent(normalizedX: 0.2, normalizedY: 0.2, pressure: 0.5, active: true, touching: true, tool: nil))
    let ended = machine.endSession()
    check("T37 end session releases active stroke", ended.count == 1)
    if case .penUp = ended.first {
        check("T37 end session release is penUp", true)
    } else {
        check("T37 end session release is penUp", false, "\(ended)")
    }
    check("T37 end session clears session", !machine.isSessionActive && !machine.isTouching)

    _ = machine.startSession(absSession)
    _ = machine.apply(DigitizerEvent(normalizedX: 0.3, normalizedY: 0.3, pressure: 1.0, active: true, touching: true, tool: nil))
    let restartActions = machine.startSession(absSession)
    check("T37 restart while touching releases old stroke", restartActions.count == 1)
    if case .penUp = restartActions.first {
        check("T37 restart release is penUp", true)
    } else {
        check("T37 restart release is penUp", false, "\(restartActions)")
    }
    _ = machine.apply(DigitizerEvent(normalizedX: 0.4, normalizedY: 0.4, pressure: 0.5, active: true, touching: true, tool: nil))
    let hoverOut = machine.apply(DigitizerEvent(normalizedX: nil, normalizedY: nil, pressure: nil, active: false, touching: nil, tool: nil))
    check("T37 active false lifts active stroke", hoverOut.count == 1 && !machine.isTouching && !machine.isToolActive)

    var machineA = DigitizerStateMachine()
    var machineB = DigitizerStateMachine()
    _ = machineA.startSession(absSession)
    _ = machineA.apply(DigitizerEvent(normalizedX: 0.5, normalizedY: 0.5, pressure: 1, active: true, touching: true, tool: nil))
    check("T37 devices keep independent digitizer sessions", machineA.isTouching && !machineB.isSessionActive)
}

// MARK: - T38 (US-23): input capture permission, encoding and kill-switch state

private func testInputCapturePolicyAndEncoding() {
    print("\nT38 — input capture permission, encoding and kill-switch state (US-23)")
    checkEqual(
        "T38 granted accessibility + listen grants capture",
        InputCapturePermissionPolicy.evaluate(accessibility: .granted, listenAccess: true, listenRequested: false),
        .granted
    )
    checkEqual(
        "T38 missing accessibility reports required",
        InputCapturePermissionPolicy.evaluate(accessibility: .denied, listenAccess: true, listenRequested: true),
        .accessibilityRequired(.denied)
    )
    checkEqual(
        "T38 notDetermined accessibility reports required",
        InputCapturePermissionPolicy.evaluate(accessibility: .notDetermined, listenAccess: true, listenRequested: false),
        .accessibilityRequired(.notDetermined)
    )
    checkEqual(
        "T38 missing listen access reports actionable required",
        InputCapturePermissionPolicy.evaluate(accessibility: .granted, listenAccess: false, listenRequested: false),
        .listenAccessRequired
    )
    checkEqual(
        "T38 denied listen access after request reports denied",
        InputCapturePermissionPolicy.evaluate(accessibility: .granted, listenAccess: false, listenRequested: true),
        .denied
    )
    check(
        "T38 only granted permits capture",
        InputCapturePermission.granted.canCapture
            && !InputCapturePermission.listenAccessRequired.canCapture
            && !InputCapturePermission.denied.canCapture
            && !InputCapturePermission.accessibilityRequired(.denied).canCapture
    )
    check(
        "T38 listen access message is actionable",
        InputCapturePermission.listenAccessRequired.message.contains("System Settings")
            && InputCapturePermission.listenAccessRequired.message.contains("Input Monitoring")
    )
    check(
        "T38 denied message is actionable",
        InputCapturePermission.denied.message.contains("System Settings")
    )

    let move = InputCaptureEncoder.encode(.mouseMove(dx: 12.5, dy: -4.25))
    checkEqual("T38 mouse move type", move?.type, "kdeconnect.mousepad.request")
    checkEqual("T38 mouse move dx", move?.body["dx"], .number(12.5))
    checkEqual("T38 mouse move dy", move?.body["dy"], .number(-4.25))
    let clampedMove = InputCaptureEncoder.encode(.mouseMove(dx: 99_999, dy: -99_999))
    checkEqual("T38 oversized move clamps dx", clampedMove?.body["dx"], .number(4096))
    checkEqual("T38 oversized move clamps dy", clampedMove?.body["dy"], .number(-4096))
    check("T38 non-finite move rejected", InputCaptureEncoder.encode(.mouseMove(dx: .nan, dy: 1)) == nil)
    check("T38 infinite move rejected", InputCaptureEncoder.encode(.mouseMove(dx: 1, dy: -.infinity)) == nil)
    check("T38 zero move rejected", InputCaptureEncoder.encode(.mouseMove(dx: 0, dy: 0)) == nil)

    let hold = InputCaptureEncoder.encode(.mouseButton(.left, down: true))
    let release = InputCaptureEncoder.encode(.mouseButton(.left, down: false))
    checkEqual("T38 left down is singlehold", hold?.body["singlehold"], .bool(true))
    checkEqual("T38 left up is singlerelease", release?.body["singlerelease"], .bool(true))
    checkEqual("T38 right down is rightclick", InputCaptureEncoder.encode(.mouseButton(.right, down: true))?.body["rightclick"], .bool(true))
    check("T38 right up emits no packet", InputCaptureEncoder.encode(.mouseButton(.right, down: false)) == nil)
    checkEqual("T38 middle down is middleclick", InputCaptureEncoder.encode(.mouseButton(.middle, down: true))?.body["middleclick"], .bool(true))
    check("T38 middle up emits no packet", InputCaptureEncoder.encode(.mouseButton(.middle, down: false)) == nil)

    let scroll = InputCaptureEncoder.encode(.scroll(horizontal: 2.5, vertical: -3))
    checkEqual("T38 scroll flag", scroll?.body["scroll"], .bool(true))
    checkEqual("T38 scroll horizontal", scroll?.body["dx"], .number(2.5))
    checkEqual("T38 scroll vertical", scroll?.body["dy"], .number(-3))
    let clampedScroll = InputCaptureEncoder.encode(.scroll(horizontal: 100, vertical: -100))
    checkEqual("T38 scroll clamps horizontal", clampedScroll?.body["dx"], .number(32))
    checkEqual("T38 scroll clamps vertical", clampedScroll?.body["dy"], .number(-32))
    check("T38 zero scroll rejected", InputCaptureEncoder.encode(.scroll(horizontal: 0, vertical: 0)) == nil)
    check("T38 non-finite scroll rejected", InputCaptureEncoder.encode(.scroll(horizontal: .nan, vertical: 1)) == nil)

    let key = InputCaptureEncoder.encode(.key(text: "a", specialKey: nil, modifiers: [.shift, .command]))
    checkEqual("T38 key text", key?.body["key"], .string("a"))
    checkEqual("T38 key shift modifier", key?.body["shift"], .bool(true))
    checkEqual("T38 key ctrl modifier", key?.body["ctrl"], .bool(false))
    checkEqual("T38 key alt modifier", key?.body["alt"], .bool(false))
    checkEqual("T38 key super modifier", key?.body["super"], .bool(true))
    let special = InputCaptureEncoder.encode(.key(text: nil, specialKey: .backspace, modifiers: []))
    checkEqual("T38 special key code", special?.body["specialKey"], .integer(1))
    checkEqual("T38 special key has no text", special?.body["key"], nil)
    let spaceSpecial = InputCaptureEncoder.encode(.key(text: nil, specialKey: .space, modifiers: []))
    checkEqual("T38 space special key renders text space", spaceSpecial?.body["key"], .string(" "))
    checkEqual("T38 space has no specialKey code", spaceSpecial?.body["specialKey"], nil)
    check("T38 empty key rejected", InputCaptureEncoder.encode(.key(text: "", specialKey: nil, modifiers: [])) == nil)
    check("T38 missing key payload rejected", InputCaptureEncoder.encode(.key(text: nil, specialKey: nil, modifiers: [])) == nil)
    check(
        "T38 control characters rejected",
        InputCaptureEncoder.encode(.key(text: "a\nb", specialKey: nil, modifiers: [])) == nil
            && InputCaptureEncoder.encode(.key(text: "a\u{0}b", specialKey: nil, modifiers: [])) == nil
    )
    check(
        "T38 oversized text rejected",
        InputCaptureEncoder.encode(.key(text: String(repeating: "a", count: 257), specialKey: nil, modifiers: [])) == nil
    )
    checkEqual(
        "T38 256-byte text accepted",
        InputCaptureEncoder.encode(.key(text: String(repeating: "a", count: 256), specialKey: nil, modifiers: []))?.body["key"],
        .string(String(repeating: "a", count: 256))
    )

    let expectedCodes: [(RemoteSpecialKey, Int)] = [
        (.backspace, 1), (.tab, 2), (.left, 4), (.up, 5), (.right, 6), (.down, 7),
        (.pageUp, 8), (.pageDown, 9), (.home, 10), (.end, 11), (.returnKey, 12),
        (.deleteForward, 13), (.escape, 14),
        (.f1, 21), (.f2, 22), (.f3, 23), (.f4, 24), (.f5, 25), (.f6, 26),
        (.f7, 27), (.f8, 28), (.f9, 29), (.f10, 30), (.f11, 31), (.f12, 32)
    ]
    check("T38 special key codes match KDE map", expectedCodes.allSatisfy { InputCaptureKeyMap.kdeSpecialKeyCode(for: $0.0) == $0.1 })
    check(
        "T38 space and letter B have no KDE special code",
        InputCaptureKeyMap.kdeSpecialKeyCode(for: .space) == nil
            && InputCaptureKeyMap.kdeSpecialKeyCode(for: .keyB) == nil
    )
    checkEqual("T38 virtual key backspace maps", InputCaptureKeyMap.specialKey(forVirtualKeyCode: 0x33), .backspace)
    checkEqual("T38 virtual key up arrow maps", InputCaptureKeyMap.specialKey(forVirtualKeyCode: 0x7E), .up)
    checkEqual("T38 virtual key space maps", InputCaptureKeyMap.specialKey(forVirtualKeyCode: 0x31), .space)
    check("T38 virtual key B is not special", InputCaptureKeyMap.specialKey(forVirtualKeyCode: 0x0B) == nil)
    check("T38 virtual key A is not special", InputCaptureKeyMap.specialKey(forVirtualKeyCode: 0x00) == nil)
    var flags = InputCaptureModifierFlags()
    flags.shift = true
    flags.option = true
    checkEqual("T38 modifier flags map to remote modifiers", flags.remoteModifiers, [.shift, .option])

    var state = InputCaptureState()
    check("T38 initial capture inactive", !state.isCapturing)
    check("T38 start activates capture", state.start())
    check("T38 start is idempotent", state.start() && state.isCapturing)
    state.recordForwarded(hold!)
    checkEqual("T38 forwarded events counted", state.forwardedEventCount, 1)
    check("T38 left hold is tracked", state.heldLeftButton)
    state.recordForwarded(scroll!)
    checkEqual("T38 second forwarded event counted", state.forwardedEventCount, 2)
    let releasedOnStop = state.stop()
    check("T38 stop clears capturing", !state.isCapturing && !state.heldLeftButton)
    checkEqual("T38 stop releases held left button", releasedOnStop.count, 1)
    checkEqual("T38 stop release is singlerelease", releasedOnStop.first?.body["singlerelease"], .bool(true))
    checkEqual("T38 second stop emits no releases", state.stop(), [])
    state.recordForwarded(hold!)
    checkEqual("T38 packets ignored after stop", state.forwardedEventCount, 2)
    state.noteTapReenabled()
    state.recordDropped()
    check("T38 tap reenable and drop counters", state.tapReenableCount == 1 && state.droppedEventCount == 1)
}

// MARK: - T39 (US-23): input sharing protocol, policy and lifecycle

private func testInputSharingProtocolAndPolicy() {
    print("\nT39 — input sharing protocol, policy and lifecycle (US-23)")
    checkEqual(
        "T39 paired enabled granted starts capture",
        InputSharingPolicy.decision(isPaired: true, isPluginEnabled: true, permission: .granted),
        .startCapture
    )
    checkEqual(
        "T39 unpaired rejected even with permission",
        InputSharingPolicy.decision(isPaired: false, isPluginEnabled: true, permission: .granted),
        .rejectUnpaired
    )
    checkEqual(
        "T39 unpaired wins over disabled and permission",
        InputSharingPolicy.decision(isPaired: false, isPluginEnabled: false, permission: .denied),
        .rejectUnpaired
    )
    checkEqual(
        "T39 disabled plugin rejected even with permission",
        InputSharingPolicy.decision(isPaired: true, isPluginEnabled: false, permission: .granted),
        .rejectDisabled
    )
    checkEqual(
        "T39 missing accessibility reports permission required",
        InputSharingPolicy.decision(
            isPaired: true,
            isPluginEnabled: true,
            permission: .accessibilityRequired(.notDetermined)
        ),
        .permissionRequired(.accessibilityRequired(.notDetermined))
    )
    checkEqual(
        "T39 missing listen access reports permission required",
        InputSharingPolicy.decision(isPaired: true, isPluginEnabled: true, permission: .listenAccessRequired),
        .permissionRequired(.listenAccessRequired)
    )
    checkEqual(
        "T39 denied permission reports permission required",
        InputSharingPolicy.decision(isPaired: true, isPluginEnabled: true, permission: .denied),
        .permissionRequired(.denied)
    )

    var lifecycle = InputSharingLifecycle()
    check(
        "T39 lifecycle initially off",
        !lifecycle.wantsSharing && !lifecycle.isSharingEnabled && !lifecycle.isRemoteControlActive
    )
    check(
        "T39 unpaired enable does not start",
        !lifecycle.setUserEnabled(true, decision: .rejectUnpaired)
            && !lifecycle.isSharingEnabled && !lifecycle.wantsSharing
    )
    check(
        "T39 permission-required enable does not start",
        !lifecycle.setUserEnabled(true, decision: .permissionRequired(.denied))
            && !lifecycle.isSharingEnabled
    )
    check(
        "T39 granted enable starts sharing",
        lifecycle.setUserEnabled(true, decision: .startCapture)
            && lifecycle.wantsSharing && lifecycle.isSharingEnabled
    )
    check(
        "T39 remote enable is no-op when already sharing",
        !lifecycle.incomingEnable(decision: .startCapture)
    )
    check(
        "T39 local disable stops sharing",
        !lifecycle.setUserEnabled(false, decision: .stopCapture)
            && !lifecycle.wantsSharing && !lifecycle.isSharingEnabled
    )
    check(
        "T39 remote enable cannot start without local opt-in",
        !lifecycle.incomingEnable(decision: .startCapture) && !lifecycle.isSharingEnabled
    )
    check(
        "T39 remote disable clears inactive state",
        lifecycle.incomingDisable() == false && !lifecycle.isSharingEnabled
    )
    _ = lifecycle.setUserEnabled(true, decision: .startCapture)
    lifecycle.setRemoteControlActive(true)
    check(
        "T39 remote disable clears active sharing and control",
        lifecycle.incomingDisable() && !lifecycle.isSharingEnabled && !lifecycle.isRemoteControlActive
    )
    _ = lifecycle.setUserEnabled(true, decision: .startCapture)
    check(
        "T39 teardown clears active sharing",
        lifecycle.teardown() && !lifecycle.wantsSharing
            && !lifecycle.isSharingEnabled && !lifecycle.isRemoteControlActive
    )
    _ = lifecycle.setUserEnabled(true, decision: .startCapture)
    check(
        "T39 permission revoke stops active sharing",
        lifecycle.permissionRevoked() && !lifecycle.isSharingEnabled && !lifecycle.wantsSharing
    )
    check("T39 second permission revoke is no-op", !lifecycle.permissionRevoked())

    var deviceA = InputSharingLifecycle()
    var deviceB = InputSharingLifecycle()
    _ = deviceA.setUserEnabled(true, decision: .startCapture)
    check(
        "T39 device lifecycles are isolated",
        deviceA.isSharingEnabled && !deviceB.isSharingEnabled && !deviceB.wantsSharing
    )

    checkEqual(
        "T39 release packet parsed",
        InputSharingProtocol.parse(
            type: "kdeconnect.shareinputdevices",
            body: ["releaseDeltax": 10, "releaseDeltay": -5.5]
        ),
        .release(deltaX: 10, deltaY: -5.5)
    )
    checkEqual(
        "T39 partial release delta parsed",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices", body: ["releaseDeltax": 3]),
        .release(deltaX: 3, deltaY: nil)
    )
    checkEqual(
        "T39 malformed release delta rejected",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices", body: ["releaseDeltax": "abc"]),
        .ignored(.malformed)
    )
    checkEqual(
        "T39 non-finite release delta rejected",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices", body: ["releaseDeltay": Double.nan]),
        .ignored(.nonFinite)
    )
    checkEqual(
        "T39 oversized release delta rejected",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices", body: ["releaseDeltax": 2_000_000]),
        .ignored(.outOfRange)
    )
    checkEqual(
        "T39 disable flag parsed from share packet",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices", body: ["enabled": false]),
        .disableRequested
    )
    checkEqual(
        "T39 stop action parsed from share packet",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices", body: ["action": "stop"]),
        .disableRequested
    )
    checkEqual(
        "T39 enable flag parsed from share packet",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices", body: ["enabled": true]),
        .enableRequested
    )
    checkEqual(
        "T39 start action parsed from request",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices.request", body: ["action": "start"]),
        .enableRequested
    )
    checkEqual(
        "T39 disable request parsed from request",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices.request", body: ["enabled": false]),
        .disableRequested
    )
    checkEqual(
        "T39 stop flag wins over edge",
        InputSharingProtocol.parse(
            type: "kdeconnect.shareinputdevices.request",
            body: ["stop": true, "exitEdge": 4]
        ),
        .disableRequested
    )
    checkEqual(
        "T39 unknown action rejected",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices.request", body: ["action": "explode"]),
        .ignored(.invalidState)
    )
    checkEqual(
        "T39 malformed state flag rejected",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices.request", body: ["enabled": "maybe"]),
        .ignored(.invalidState)
    )
    checkEqual(
        "T39 empty packet ignored",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices.request", body: [:]),
        .ignored(.empty)
    )
    checkEqual(
        "T39 unsupported packet type ignored",
        InputSharingProtocol.parse(type: "kdeconnect.ping", body: [:]),
        .ignored(.unsupportedType)
    )

    checkEqual(
        "T39 right exit edge entry parsed",
        InputSharingProtocol.parse(
            type: "kdeconnect.shareinputdevices.request",
            body: ["exitEdge": 4, "deltax": 120, "deltay": 300]
        ),
        .edgeEntry(InputSharingEntryPoint(edge: .right, deltaX: 120, deltaY: 300))
    )
    checkEqual(
        "T39 startEdge alias parses top edge",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices.request", body: ["startEdge": 1]),
        .edgeEntry(InputSharingEntryPoint(edge: .top, deltaX: 0, deltaY: 0))
    )
    checkEqual(
        "T39 numeric string edge tolerated",
        InputSharingProtocol.parse(
            type: "kdeconnect.shareinputdevices.request",
            body: ["exitEdge": "8", "deltax": "50"]
        ),
        .edgeEntry(InputSharingEntryPoint(edge: .bottom, deltaX: 50, deltaY: 0))
    )
    checkEqual(
        "T39 invalid edge value rejected",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices.request", body: ["exitEdge": 3]),
        .ignored(.unknownEdge)
    )
    checkEqual(
        "T39 zero edge rejected",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices.request", body: ["exitEdge": 0]),
        .ignored(.unknownEdge)
    )
    checkEqual(
        "T39 fractional edge rejected",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices.request", body: ["exitEdge": 2.5]),
        .ignored(.unknownEdge)
    )
    checkEqual(
        "T39 malformed edge rejected",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices.request", body: ["exitEdge": "left"]),
        .ignored(.malformed)
    )
    checkEqual(
        "T39 non-finite edge delta rejected",
        InputSharingProtocol.parse(
            type: "kdeconnect.shareinputdevices.request",
            body: ["exitEdge": 2, "deltax": Double.infinity]
        ),
        .ignored(.nonFinite)
    )
    checkEqual(
        "T39 oversized edge delta rejected",
        InputSharingProtocol.parse(
            type: "kdeconnect.shareinputdevices.request",
            body: ["exitEdge": 2, "deltay": -2_000_000]
        ),
        .ignored(.outOfRange)
    )
    checkEqual(
        "T39 nested malformed values rejected safely",
        InputSharingProtocol.parse(
            type: "kdeconnect.shareinputdevices.request",
            body: ["exitEdge": ["x": 1], "deltax": [1, 2], "enabled": NSNull()]
        ),
        .ignored(.malformed)
    )

    let pointerMove = InputSharingProtocol.parse(
        type: "kdeconnect.shareinputdevices.request",
        body: ["dx": 12, "dy": -8]
    )
    if case .pointer(let request) = pointerMove {
        checkEqual("T39 pointer fallback parses movement", request.movement, PointerDelta(dx: 12, dy: -8))
    } else {
        check("T39 pointer fallback parses movement", false, "got \(pointerMove)")
    }
    let pointerClick = InputSharingProtocol.parse(
        type: "kdeconnect.shareinputdevices",
        body: ["singleclick": true]
    )
    if case .pointer(let request) = pointerClick {
        checkEqual("T39 pointer fallback parses click", request.buttonEvents, [.click(.left, count: 1)])
    } else {
        check("T39 pointer fallback parses click", false, "got \(pointerClick)")
    }
    checkEqual(
        "T39 malformed pointer fields ignored safely",
        InputSharingProtocol.parse(
            type: "kdeconnect.shareinputdevices.request",
            body: ["dx": "abc", "dy": true]
        ),
        .ignored(.empty)
    )
    checkEqual(
        "T39 numeric non-finite pointer field ignored safely",
        InputSharingProtocol.parse(type: "kdeconnect.shareinputdevices.request", body: ["dx": Double.nan]),
        .ignored(.empty)
    )
    checkEqual(
        "T39 session enable encoding",
        InputSharingProtocol.encodeSessionState(enabled: true),
        InputCapturePacket(type: "kdeconnect.shareinputdevices.request", body: ["enabled": .bool(true)])
    )
    checkEqual(
        "T39 session disable encoding",
        InputSharingProtocol.encodeSessionState(enabled: false),
        InputCapturePacket(type: "kdeconnect.shareinputdevices.request", body: ["enabled": .bool(false)])
    )

    let bounds = RemotePointerBounds(x: 0, y: 0, width: 1000, height: 500)
    checkEqual(
        "T39 bottom exit enters top edge",
        InputSharingMath.entryPoint(exitEdge: .bottom, deltaX: 50, deltaY: 999, in: bounds),
        RemotePointerPoint(x: 50, y: 0)
    )
    checkEqual(
        "T39 top exit enters bottom edge",
        InputSharingMath.entryPoint(exitEdge: .top, deltaX: 50, deltaY: 999, in: bounds),
        RemotePointerPoint(x: 50, y: 500)
    )
    checkEqual(
        "T39 right exit enters left edge",
        InputSharingMath.entryPoint(exitEdge: .right, deltaX: 999, deltaY: 100, in: bounds),
        RemotePointerPoint(x: 0, y: 100)
    )
    checkEqual(
        "T39 left exit enters right edge",
        InputSharingMath.entryPoint(exitEdge: .left, deltaX: 999, deltaY: 100, in: bounds),
        RemotePointerPoint(x: 1000, y: 100)
    )
    checkEqual(
        "T39 entry point clamps offsets",
        InputSharingMath.entryPoint(exitEdge: .bottom, deltaX: 5000, deltaY: 0, in: bounds),
        RemotePointerPoint(x: 1000, y: 0)
    )
    check(
        "T39 entry point rejects invalid bounds",
        InputSharingMath.entryPoint(
            exitEdge: .left,
            deltaX: 0,
            deltaY: 0,
            in: RemotePointerBounds(x: 0, y: 0, width: 0, height: 10)
        ) == nil
    )
    check(
        "T39 entry point rejects non-finite delta",
        InputSharingMath.entryPoint(exitEdge: .left, deltaX: 0, deltaY: .nan, in: bounds) == nil
    )
}

// MARK: - T40/T41 (US-19): SFTP packet parsing, confinement and paired-only policy

private func testSFTPProtocolAndPolicy() {
    print("\nT40 — SFTP packet parsing, validation, confinement and policy (US-19)")

    check("T40 sftp request type is handled", SFTPProtocol.handledTypes.contains("kdeconnect.sftp.request"))
    check("T40 sftp response type is handled", SFTPProtocol.handledTypes.contains("kdeconnect.sftp"))
    checkEqual("T40 sftp outgoing types are exact", SFTPProtocol.outgoingTypes, ["kdeconnect.sftp.request"])
    let browseBody = SFTPProtocol.browseRequestBody()
    checkEqual("T40 browse request asks startBrowsing", browseBody["startBrowsing"] as? Bool, true)

    checkEqual(
        "T40 startBrowsing request parsed",
        SFTPPacketParser.parse(type: "kdeconnect.sftp.request", body: ["startBrowsing": true]),
        .startBrowsingRequest
    )
    checkEqual(
        "T40 missing startBrowsing tolerated as request",
        SFTPPacketParser.parse(type: "kdeconnect.sftp.request", body: [:]),
        .startBrowsingRequest
    )
    checkEqual(
        "T40 request extra fields tolerated",
        SFTPPacketParser.parse(type: "kdeconnect.sftp.request", body: ["startBrowsing": "true", "extra": 42]),
        .startBrowsingRequest
    )
    checkEqual(
        "T40 connection details tolerated in request packet shape",
        SFTPPacketParser.parse(
            type: "kdeconnect.sftp.request",
            body: ["host": "192.168.1.9", "port": 2222, "user": "u", "password": "p", "path": "/sdcard"]
        ),
        .session(SFTPConnectionInfo(
            host: "192.168.1.9",
            port: 2222,
            user: "u",
            password: "p",
            remotePath: "/sdcard"
        ))
    )
    checkEqual(
        "T40 startBrowsing flag tolerated in response packet shape",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["startBrowsing": true]),
        .startBrowsingRequest
    )

    let validSession = SFTPPacketParser.parse(
        type: "kdeconnect.sftp",
        body: [
            "ip": " 192.168.1.8 ",
            "port": "2222",
            "user": "kde",
            "password": "secret",
            "path": "/storage/emulated/0",
            "unexpected": ["nested": true]
        ]
    )
    guard case .session(let validInfo) = validSession else {
        check("T40 valid response session parses", false, "got \(validSession)")
        return
    }
    check("T40 valid response session parses", true)
    checkEqual("T40 host ip alias trimmed", validInfo.host, "192.168.1.8")
    checkEqual("T40 numeric string port parsed", validInfo.port, 2222)
    checkEqual("T40 user parsed", validInfo.user, "kde")
    checkEqual("T40 password kept in memory", validInfo.password, "secret")
    checkEqual("T40 remote path parsed", validInfo.remotePath, "/storage/emulated/0")

    checkEqual(
        "T40 host alias and missing optional fields tolerated",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "tablet.local"]),
        .session(SFTPConnectionInfo(host: "tablet.local"))
    )
    checkEqual(
        "T40 username alias tolerated",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["ip": "10.0.0.4", "username": "alice"]),
        .session(SFTPConnectionInfo(host: "10.0.0.4", user: "alice"))
    )
    guard case .session(let aliasInfo) = SFTPPacketParser.parse(
        type: "kdeconnect.sftp",
        body: ["ip": "10.0.0.5", "host": "ignored.local"]
    ) else {
        check("T40 ip takes precedence over host", false)
        return
    }
    checkEqual("T40 ip takes precedence over host", aliasInfo.host, "10.0.0.5")

    checkEqual(
        "T40 missing host rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["port": 22]),
        .malformed(.missingHost)
    )
    checkEqual(
        "T40 empty response rejected as missing host",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: [:]),
        .malformed(.missingHost)
    )
    checkEqual(
        "T40 non-string host rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": 42]),
        .malformed(.invalidHost)
    )
    checkEqual(
        "T40 shell-like host rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2; rm -rf /"]),
        .malformed(.invalidHost)
    )
    checkEqual(
        "T40 option-like host rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "-oProxyCommand=evil"]),
        .malformed(.invalidHost)
    )
    checkEqual(
        "T40 traversal host rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "host..evil"]),
        .malformed(.invalidHost)
    )
    checkEqual(
        "T40 port zero rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "port": 0]),
        .malformed(.invalidPort)
    )
    checkEqual(
        "T40 port above 65535 rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "port": 65536]),
        .malformed(.invalidPort)
    )
    checkEqual(
        "T40 fractional port rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "port": 22.5]),
        .malformed(.invalidPort)
    )
    checkEqual(
        "T40 boolean port rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "port": true]),
        .malformed(.invalidPort)
    )
    checkEqual(
        "T40 malformed port string rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "port": "abc"]),
        .malformed(.invalidPort)
    )
    checkEqual(
        "T40 user with whitespace rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "user": "bad user"]),
        .malformed(.invalidUser)
    )
    checkEqual(
        "T40 option-like user rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "user": "-root"]),
        .malformed(.invalidUser)
    )
    checkEqual(
        "T40 non-string user rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "user": 7]),
        .malformed(.invalidUser)
    )
    checkEqual(
        "T40 newline in password rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "password": "bad\npw"]),
        .malformed(.invalidPassword)
    )
    checkEqual(
        "T40 non-string password rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "password": 123]),
        .malformed(.invalidPassword)
    )
    checkEqual(
        "T40 relative remote path rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "path": "sdcard"]),
        .malformed(.invalidPath)
    )
    checkEqual(
        "T40 remote traversal path rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "path": "/../etc"]),
        .malformed(.invalidPath)
    )
    checkEqual(
        "T40 NUL in remote path rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "path": "/ok\0bad"]),
        .malformed(.invalidPath)
    )
    checkEqual(
        "T40 non-string path rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp", body: ["host": "10.0.0.2", "path": 5]),
        .malformed(.invalidPath)
    )
    checkEqual(
        "T40 malformed startBrowsing value rejected",
        SFTPPacketParser.parse(type: "kdeconnect.sftp.request", body: ["startBrowsing": ["bad": true]]),
        .malformed(.malformed)
    )
    checkEqual(
        "T40 unsupported packet type ignored",
        SFTPPacketParser.parse(type: "kdeconnect.ping", body: ["host": "10.0.0.2"]),
        .unsupportedType
    )

    let secret = "sup3r-secret-pw"
    let secretInfo = SFTPConnectionInfo(
        host: "192.168.1.8",
        port: 2222,
        user: "kde",
        password: secret,
        remotePath: "/sdcard"
    )
    let described = String(describing: secretInfo)
    let reflected = String(reflecting: secretInfo)
    check("T40 description redacts password", !described.contains(secret) && described.contains("<redacted>"))
    check("T40 debug description redacts password", !reflected.contains(secret) && reflected.contains("<redacted>"))
    let noPasswordInfo = SFTPConnectionInfo(host: "192.168.1.8")
    check(
        "T40 description marks missing password",
        !String(describing: noPasswordInfo).contains(secret) && String(describing: noPasswordInfo).contains("<none>")
    )
    let redacted = SFTPRedactor.redact("failed connecting using \(secret) on host", secrets: [secret, ""])
    check("T40 redactor removes secret", !redacted.contains(secret) && redacted.contains(SFTPRedactor.placeholder))
    let longRedacted = SFTPRedactor.redact(
        String(repeating: "a", count: 50) + secret + String(repeating: "b", count: 2000),
        secrets: [secret],
        maxLength: 128
    )
    check("T40 redactor bounds output and removes secret", longRedacted.utf8.count <= 128 && !longRedacted.contains(secret))
    checkEqual("T40 redactor ignores empty secrets", SFTPRedactor.redact("abc", secrets: [""]), "abc")

    let root = URL(fileURLWithPath: "/tmp/apfel-test-support", isDirectory: true)
    let sanitized = SFTPPathPolicy.sanitizedDeviceId("../../etc/passwd")
    check("T40 sanitized device id has no separators", !sanitized.contains("/") && !sanitized.contains("\\") && !sanitized.contains(":"))
    check("T40 sanitized device id has no dots", !sanitized.contains(".") && !sanitized.contains(".."))
    checkEqual("T40 empty device id falls back", SFTPPathPolicy.sanitizedDeviceId(""), SFTPPathPolicy.invalidDeviceId)
    let uuid = "12345678-ABCD-4321-9876-abcdefabcdef"
    checkEqual("T40 uuid device id preserved", SFTPPathPolicy.sanitizedDeviceId(uuid), uuid)
    check(
        "T40 long device id truncated",
        SFTPPathPolicy.sanitizedDeviceId(String(repeating: "x", count: 500)).utf8.count <= SFTPPathPolicy.maxDeviceIdBytes
    )
    check(
        "T40 unicode/control device id sanitized to ASCII",
        SFTPPathPolicy.sanitizedDeviceId("telefono/\0\n😀").unicodeScalars.allSatisfy { $0.isASCII }
    )
    let mountDirectory = SFTPPathPolicy.mountDirectory(for: "../../etc/passwd", appSupportRoot: root)
    let base = SFTPPathPolicy.sftpBaseDirectory(appSupportRoot: root)
    check("T40 mount directory is confined under SFTP base", SFTPPathPolicy.isConfined(mountDirectory, under: base))
    checkEqual(
        "T40 mount directory parent is SFTP base",
        mountDirectory.deletingLastPathComponent().standardizedFileURL.path,
        base.standardizedFileURL.path
    )
    check("T40 mount directory path uses Apfelbindung/SFTP", mountDirectory.path.contains("/Apfelbindung/SFTP/"))
    check("T40 base itself is not confined", !SFTPPathPolicy.isConfined(base, under: base))
    check(
        "T40 sibling prefix does not escape confinement check",
        !SFTPPathPolicy.isConfined(URL(fileURLWithPath: base.path + "evil/x"), under: base)
    )
    check(
        "T40 parent traversal URL fails confinement",
        !SFTPPathPolicy.isConfined(base.appendingPathComponent("../evil"), under: base)
    )
    check(
        "T40 dot component fails confinement",
        !SFTPPathPolicy.isConfined(base.appendingPathComponent("."), under: base)
    )

    checkEqual(
        "T40 sshfs standard paths are exact",
        SSHFSLocator.standardPaths,
        ["/opt/homebrew/bin/sshfs", "/usr/local/bin/sshfs", "/usr/bin/sshfs"]
    )
    check("T40 missing sshfs returns nil", SSHFSLocator.locate(isExecutable: { _ in false }) == nil)
    checkEqual(
        "T40 sshfs found in /usr/local/bin",
        SSHFSLocator.locate(isExecutable: { $0 == "/usr/local/bin/sshfs" }),
        "/usr/local/bin/sshfs"
    )
    checkEqual(
        "T40 sshfs prefers /opt/homebrew/bin",
        SSHFSLocator.locate(isExecutable: { $0.hasSuffix("/sshfs") }),
        "/opt/homebrew/bin/sshfs"
    )

    var missingLifecycle = SFTPLifecycle(sshfsPath: nil)
    checkEqual(
        "T40 missing sshfs lifecycle is unavailable",
        missingLifecycle.state,
        .unavailable(reason: SFTPMessages.sshfsMissing)
    )
    missingLifecycle.acceptSession(secretInfo)
    checkEqual(
        "T40 missing sshfs remains unavailable after session",
        missingLifecycle.state,
        .unavailable(reason: SFTPMessages.sshfsMissing)
    )
    check("T40 missing sshfs beginMount fails", !missingLifecycle.beginMount(at: mountDirectory))
    missingLifecycle.refreshAvailability(sshfsPath: "/usr/local/bin/sshfs")
    checkEqual("T40 lifecycle becomes ready when sshfs appears", missingLifecycle.state, .ready)

    let validIncoming = SFTPIncoming.session(secretInfo)
    checkEqual(
        "T40 unpaired session ignored",
        SFTPPolicy.incomingDecision(for: validIncoming, isPaired: false, isPluginEnabled: true),
        .ignoreUnpaired
    )
    checkEqual(
        "T40 disabled session ignored",
        SFTPPolicy.incomingDecision(for: validIncoming, isPaired: true, isPluginEnabled: false),
        .ignoreDisabled
    )
    checkEqual(
        "T40 paired enabled session stored as pending (no auto-mount)",
        SFTPPolicy.incomingDecision(for: validIncoming, isPaired: true, isPluginEnabled: true),
        .storeSession
    )
    checkEqual(
        "T40 paired incoming server request is unsupported",
        SFTPPolicy.incomingDecision(for: .startBrowsingRequest, isPaired: true, isPluginEnabled: true),
        .unsupportedServerRequest
    )
    checkEqual(
        "T40 unpaired incoming request ignored",
        SFTPPolicy.incomingDecision(for: .startBrowsingRequest, isPaired: false, isPluginEnabled: true),
        .ignoreUnpaired
    )
    checkEqual(
        "T40 malformed decision preserves reason",
        SFTPPolicy.incomingDecision(for: .malformed(.invalidPort), isPaired: true, isPluginEnabled: true),
        .rejectMalformed(.invalidPort)
    )
    checkEqual(
        "T40 unsupported type ignored by policy",
        SFTPPolicy.incomingDecision(for: .unsupportedType, isPaired: true, isPluginEnabled: true),
        .ignoreUnsupportedType
    )
    checkEqual(
        "T40 unpaired browse request ignored",
        SFTPPolicy.requestBrowsingDecision(isPaired: false, isPluginEnabled: true, sshfsPath: "/usr/local/bin/sshfs"),
        .ignoreUnpaired
    )
    checkEqual(
        "T40 disabled browse request ignored",
        SFTPPolicy.requestBrowsingDecision(isPaired: true, isPluginEnabled: false, sshfsPath: "/usr/local/bin/sshfs"),
        .ignoreDisabled
    )
    checkEqual(
        "T40 missing sshfs browse request unavailable",
        SFTPPolicy.requestBrowsingDecision(isPaired: true, isPluginEnabled: true, sshfsPath: nil),
        .unavailable(reason: SFTPMessages.sshfsMissing)
    )
    checkEqual(
        "T40 browse request allowed when paired and ready",
        SFTPPolicy.requestBrowsingDecision(isPaired: true, isPluginEnabled: true, sshfsPath: "/usr/local/bin/sshfs"),
        .sendBrowseRequest
    )
    checkEqual(
        "T40 unpaired mount ignored",
        SFTPPolicy.mountDecision(
            isPaired: false,
            isPluginEnabled: true,
            sshfsPath: "/usr/local/bin/sshfs",
            hasSession: true
        ),
        .ignoreUnpaired
    )
    checkEqual(
        "T40 disabled mount ignored",
        SFTPPolicy.mountDecision(
            isPaired: true,
            isPluginEnabled: false,
            sshfsPath: "/usr/local/bin/sshfs",
            hasSession: true
        ),
        .ignoreDisabled
    )
    checkEqual(
        "T40 missing sshfs mount unavailable",
        SFTPPolicy.mountDecision(isPaired: true, isPluginEnabled: true, sshfsPath: nil, hasSession: true),
        .unavailable(reason: SFTPMessages.sshfsMissing)
    )
    checkEqual(
        "T40 missing session mount unavailable",
        SFTPPolicy.mountDecision(
            isPaired: true,
            isPluginEnabled: true,
            sshfsPath: "/usr/local/bin/sshfs",
            hasSession: false
        ),
        .unavailable(reason: SFTPMessages.noSession)
    )
    checkEqual(
        "T40 valid mount allowed",
        SFTPPolicy.mountDecision(
            isPaired: true,
            isPluginEnabled: true,
            sshfsPath: "/usr/local/bin/sshfs",
            hasSession: true
        ),
        .mount
    )
}

// MARK: - T41 (US-19): SFTP mount arguments, password handling and cleanup state

private func testSFTPMountCommandAndCleanupState() {
    print("\nT41 — SFTP mount arguments, password handling and cleanup state (US-19)")

    let secret = "p@ss word!secret"
    let info = SFTPConnectionInfo(
        host: "192.168.1.8",
        port: 2222,
        user: "kde",
        password: secret,
        remotePath: "/storage/emulated/0"
    )
    let mountPoint = URL(fileURLWithPath: "/tmp/support/Apfelbindung/SFTP/device-1", isDirectory: true)
    guard let command = SSHFSCommandBuilder.build(
        info: info,
        mountPoint: mountPoint,
        sshfsPath: "/opt/homebrew/bin/sshfs"
    ) else {
        check("T41 valid mount command builds", false)
        return
    }
    checkEqual("T41 mount executable is sshfs path", command.executablePath, "/opt/homebrew/bin/sshfs")
    checkEqual(
        "T41 mount source argument uses user@host:path",
        command.arguments.first,
        "kde@192.168.1.8:/storage/emulated/0"
    )
    checkEqual("T41 mount target argument is confined path", command.arguments.dropFirst().first, mountPoint.path)
    check("T41 mount arguments include password_stdin option", command.arguments.contains("password_stdin"))
    check("T41 password never appears in arguments", !command.arguments.contains { $0.contains(secret) })
    check(
        "T41 no shell invocation is constructed",
        !command.arguments.contains("/bin/sh")
            && !command.arguments.contains("/bin/bash")
            && !command.arguments.contains("-c")
    )
    check("T41 usesPasswordStdin flag set", command.usesPasswordStdin)
    checkEqual(
        "T41 password stdin data is newline terminated",
        SSHFSCommandBuilder.passwordStdinData(for: info),
        Data((secret + "\n").utf8)
    )

    let noPassword = SFTPConnectionInfo(
        host: "2001:db8::1",
        port: 22,
        user: "",
        password: nil,
        remotePath: "/"
    )
    let noPasswordCommand = SSHFSCommandBuilder.build(
        info: noPassword,
        mountPoint: mountPoint,
        sshfsPath: "/usr/local/bin/sshfs"
    )
    check("T41 no-password command builds", noPasswordCommand != nil)
    if let noPasswordCommand {
        checkEqual("T41 IPv6 host bracketed without user", noPasswordCommand.arguments.first, "[2001:db8::1]:/")
        check("T41 no-password command omits password_stdin", !noPasswordCommand.arguments.contains("password_stdin"))
        check("T41 no-password does not use stdin", !noPasswordCommand.usesPasswordStdin)
        check("T41 no-password stdin data is nil", SSHFSCommandBuilder.passwordStdinData(for: noPassword) == nil)
    }

    check(
        "T41 builder rejects option-like host",
        SSHFSCommandBuilder.build(
            info: SFTPConnectionInfo(host: "-oProxyCommand=evil", password: "x"),
            mountPoint: mountPoint,
            sshfsPath: "/usr/local/bin/sshfs"
        ) == nil
    )
    check(
        "T41 builder rejects relative remote path",
        SSHFSCommandBuilder.build(
            info: SFTPConnectionInfo(host: "10.0.0.2", remotePath: "relative"),
            mountPoint: mountPoint,
            sshfsPath: "/usr/local/bin/sshfs"
        ) == nil
    )
    check(
        "T41 builder rejects relative sshfs path",
        SSHFSCommandBuilder.build(info: info, mountPoint: mountPoint, sshfsPath: "sshfs") == nil
    )
    check(
        "T41 builder rejects relative mount point",
        SSHFSCommandBuilder.build(
            info: info,
            mountPoint: URL(string: "relative/mount")!,
            sshfsPath: "/usr/local/bin/sshfs"
        ) == nil
    )
    check(
        "T41 builder rejects control character in password",
        SSHFSCommandBuilder.build(
            info: SFTPConnectionInfo(host: "10.0.0.2", password: "bad\npw"),
            mountPoint: mountPoint,
            sshfsPath: "/usr/local/bin/sshfs"
        ) == nil
    )

    guard let unmount = SFTPUnmountCommandBuilder.build(mountPoint: mountPoint) else {
        check("T41 unmount command builds", false)
        return
    }
    checkEqual("T41 unmount executable is /sbin/umount", unmount.executablePath, "/sbin/umount")
    checkEqual("T41 unmount arguments contain only mount path", unmount.arguments, [mountPoint.path])
    check(
        "T41 unmount rejects relative path",
        SFTPUnmountCommandBuilder.build(mountPoint: URL(string: "relative/mount")!) == nil
    )

    var lifecycle = SFTPLifecycle(sshfsPath: "/opt/homebrew/bin/sshfs")
    checkEqual("T41 lifecycle starts ready with sshfs", lifecycle.state, .ready)
    lifecycle.acceptSession(info)
    check("T41 lifecycle stores session in memory", lifecycle.hasSession && lifecycle.session?.password == secret)
    check("T41 lifecycle beginMount succeeds", lifecycle.beginMount(at: mountPoint))
    checkEqual("T41 lifecycle mounting state", lifecycle.state, .mounting)
    lifecycle.markMounted(path: mountPoint.path)
    checkEqual("T41 lifecycle mounted state carries path", lifecycle.state, .mounted(path: mountPoint.path))
    check("T41 mounted state reports mounted", lifecycle.state.isMounted)
    _ = lifecycle.cleanup()
    checkEqual("T41 cleanup resets state to ready", lifecycle.state, .ready)
    check("T41 cleanup clears credentials from memory", lifecycle.session == nil && !lifecycle.hasSession)
    check("T41 cleanup clears mount path", lifecycle.mountPath == nil)

    var failedLifecycle = SFTPLifecycle(sshfsPath: "/usr/local/bin/sshfs")
    failedLifecycle.acceptSession(info)
    _ = failedLifecycle.beginMount(at: mountPoint)
    failedLifecycle.markMountFailed(reason: "boom")
    checkEqual("T41 mount failure state", failedLifecycle.state, .failed(reason: "boom"))
    check("T41 failure clears mount path", failedLifecycle.mountPath == nil)
    _ = failedLifecycle.cleanup()
    check("T41 cleanup after failure clears session", failedLifecycle.session == nil)

    var noSessionLifecycle = SFTPLifecycle(sshfsPath: "/usr/local/bin/sshfs")
    check("T41 beginMount without session fails", !noSessionLifecycle.beginMount(at: mountPoint))
    checkEqual(
        "T41 beginMount without session reports failure",
        noSessionLifecycle.state,
        .failed(reason: SFTPMessages.noSession)
    )

    var unsupportedLifecycle = SFTPLifecycle(sshfsPath: "/usr/local/bin/sshfs")
    let unsupportedState = unsupportedLifecycle.markUnsupportedServerRequest()
    checkEqual(
        "T41 unsupported server request surfaces unavailable state",
        unsupportedState,
        .unavailable(reason: SFTPMessages.incomingServerUnsupported)
    )
    check(
        "T41 unsupported message is explicit",
        SFTPMessages.incomingServerUnsupported.contains("cannot act as an SFTP server")
    )
}

// MARK: - T42 (US-21): outgoing notification codec, opt-in policy and loop guard

private func testOutgoingNotificationsCodecAndPolicy() {
    print("\nT42 — outgoing notification codec, opt-in policy and loop guard (US-21)")

    checkEqual("T42 notification type is kdeconnect.notification", SendNotificationsProtocol.notificationType, "kdeconnect.notification")
    checkEqual("T42 outgoing types exact", SendNotificationsProtocol.outgoingTypes, ["kdeconnect.notification"])
    checkEqual("T42 notifications are disabled by default", SendNotificationsDefaults.defaultEnabled, false)
    checkEqual("T42 notifications are marked experimental", SendNotificationsDefaults.experimental, true)
    checkEqual("T42 experimental label is explicit", OutgoingNotificationCodec.experimentalLabel, "Experimental")
    check(
        "T42 supported sources explanation names supported and excluded sources",
        OutgoingNotificationCodec.supportedSourcesExplanation.contains("explicitly generated")
            && OutgoingNotificationCodec.supportedSourcesExplanation.contains("does not read")
    )
    check(
        "T42 disabled explanation names experimental and disabled",
        OutgoingNotificationCodec.disabledExplanation.lowercased().contains("experimental")
            && OutgoingNotificationCodec.disabledExplanation.lowercased().contains("disabled")
    )

    checkEqual(
        "T42 default off rejects test send",
        SendNotificationsPolicy.decision(
            isPaired: true,
            isPluginEnabled: false,
            isExperimentalEnabled: false,
            source: .testNotification
        ),
        .rejectDisabled
    )
    checkEqual(
        "T42 plugin enabled without experimental opt-in is disabled",
        SendNotificationsPolicy.decision(
            isPaired: true,
            isPluginEnabled: true,
            isExperimentalEnabled: false,
            source: .testNotification
        ),
        .rejectDisabled
    )
    checkEqual(
        "T42 experimental opt-in without plugin is disabled",
        SendNotificationsPolicy.decision(
            isPaired: true,
            isPluginEnabled: false,
            isExperimentalEnabled: true,
            source: .testNotification
        ),
        .rejectDisabled
    )
    checkEqual(
        "T42 unpaired rejects send",
        SendNotificationsPolicy.decision(
            isPaired: false,
            isPluginEnabled: true,
            isExperimentalEnabled: true,
            source: .testNotification
        ),
        .rejectUnpaired
    )
    checkEqual(
        "T42 paired enabled allows test notification",
        SendNotificationsPolicy.decision(
            isPaired: true,
            isPluginEnabled: true,
            isExperimentalEnabled: true,
            source: .testNotification
        ),
        .allow
    )
    checkEqual(
        "T42 paired enabled allows local API notification",
        SendNotificationsPolicy.decision(
            isPaired: true,
            isPluginEnabled: true,
            isExperimentalEnabled: true,
            source: .localAPI
        ),
        .allow
    )
    checkEqual(
        "T42 incoming echo source is always rejected",
        SendNotificationsPolicy.decision(
            isPaired: true,
            isPluginEnabled: true,
            isExperimentalEnabled: true,
            source: .incomingRemoteEcho
        ),
        .rejectIncomingEcho
    )
    check(
        "T42 shouldSend false when disabled",
        !SendNotificationsPolicy.shouldSend(
            isPaired: true,
            isPluginEnabled: false,
            isExperimentalEnabled: false,
            source: .localAPI
        )
    )
    check(
        "T42 shouldSend true when paired and enabled",
        SendNotificationsPolicy.shouldSend(
            isPaired: true,
            isPluginEnabled: true,
            isExperimentalEnabled: true,
            source: .localAPI
        )
    )

    let makeResult = OutgoingNotificationCodec.make(
        id: "sample-1",
        appName: "Apfelbindung",
        title: "Title",
        text: "Body"
    )
    guard case .success(let packet) = makeResult else {
        check("T42 valid notification encodes", false)
        return
    }
    checkEqual("T42 outgoing id is namespaced", packet.id, "apfelbindung:sample-1")
    checkEqual(
        "T42 outgoing body keys are exact",
        Set(packet.body().keys),
        ["id", "appName", "title", "text", "ticker", "isClearable", "silent"]
    )
    checkEqual("T42 outgoing body appName", packet.body()["appName"] as? String, "Apfelbindung")
    checkEqual("T42 outgoing body title", packet.body()["title"] as? String, "Title")
    checkEqual("T42 outgoing body text", packet.body()["text"] as? String, "Body")
    checkEqual("T42 outgoing ticker defaults to text", packet.ticker, "Body")
    checkEqual("T42 outgoing body isClearable", packet.body()["isClearable"] as? Bool, true)
    checkEqual("T42 outgoing body silent", packet.body()["silent"] as? Bool, false)
    checkEqual(
        "T42 already namespaced id is preserved",
        OutgoingNotificationCodec.outgoingID(forRawID: "apfelbindung:x"),
        "apfelbindung:x"
    )
    check(
        "T42 packet description does not leak content",
        !String(describing: packet).contains("Body") && !String(describing: packet).contains("Title")
    )

    if case .failure(let reason) = OutgoingNotificationCodec.make(id: "  ", appName: "A", title: "T", text: "X") {
        checkEqual("T42 empty id rejected", reason, .emptyID)
    } else {
        check("T42 empty id rejected", false)
    }
    if case .failure(let reason) = OutgoingNotificationCodec.make(id: "bad\nid", appName: "A", title: "T", text: "X") {
        checkEqual("T42 control character id rejected", reason, .invalidID)
    } else {
        check("T42 control character id rejected", false)
    }
    if case .failure(let reason) = OutgoingNotificationCodec.make(
        id: String(repeating: "i", count: 300),
        appName: "A",
        title: "T",
        text: "X"
    ) {
        checkEqual("T42 oversized id rejected", reason, .tooLong(field: "id"))
    } else {
        check("T42 oversized id rejected", false)
    }
    if case .failure(let reason) = OutgoingNotificationCodec.make(id: "id", appName: " ", title: "T", text: "X") {
        checkEqual("T42 empty app name rejected", reason, .emptyAppName)
    } else {
        check("T42 empty app name rejected", false)
    }
    if case .failure(let reason) = OutgoingNotificationCodec.make(id: "id", appName: "A", title: " ", text: "  ") {
        checkEqual("T42 empty content rejected", reason, .emptyContent)
    } else {
        check("T42 empty content rejected", false)
    }

    let hugeTitle = String(repeating: "t", count: 2000)
    let hugeText = String(repeating: "x", count: 6000) + "\0" + String(repeating: "y", count: 500)
    let hugeAppName = String(repeating: "n", count: 300)
    let boundedResult = OutgoingNotificationCodec.make(
        id: "bounded-1",
        appName: hugeAppName,
        title: hugeTitle,
        text: hugeText
    )
    if case .success(let bounded) = boundedResult {
        check("T42 app name is bounded", bounded.appName.utf8.count <= OutgoingNotificationCodec.maxAppNameBytes)
        check("T42 title is bounded", bounded.title.utf8.count <= OutgoingNotificationCodec.maxTitleBytes)
        check("T42 text is bounded", bounded.text.utf8.count <= OutgoingNotificationCodec.maxTextBytes)
        check("T42 ticker is bounded", bounded.ticker.utf8.count <= OutgoingNotificationCodec.maxTickerBytes)
        check("T42 bounded text removes NUL", !bounded.text.contains("\0"))
    } else {
        check("T42 oversized content is truncated and accepted", false)
    }

    guard let testNotification = OutgoingNotificationCodec.makeTestNotification(uniqueID: "unit-1") else {
        check("T42 test notification builds", false)
        return
    }
    checkEqual("T42 test notification app name", testNotification.appName, "Apfelbindung")
    checkEqual(
        "T42 test notification id is deterministic and namespaced",
        testNotification.id,
        "apfelbindung:test-unit-1"
    )
    checkEqual("T42 test notification title is fixed", testNotification.title, OutgoingNotificationCodec.testTitle)
    checkEqual("T42 test notification text is fixed", testNotification.text, OutgoingNotificationCodec.testText)
    check(
        "T42 test notification content is bounded",
        testNotification.title.utf8.count <= OutgoingNotificationCodec.maxTitleBytes
            && testNotification.text.utf8.count <= OutgoingNotificationCodec.maxTextBytes
            && testNotification.ticker.utf8.count <= OutgoingNotificationCodec.maxTickerBytes
    )
    check(
        "T42 test notification has no secrets or local paths",
        !testNotification.text.contains("password")
            && !testNotification.title.contains("password")
            && !testNotification.text.contains("/Users/")
            && !testNotification.text.contains("token")
    )
    if let sanitizedTest = OutgoingNotificationCodec.makeTestNotification(uniqueID: "bad\nid") {
        check(
            "T42 test unique id sanitizes control characters",
            !sanitizedTest.id.contains("\n") && sanitizedTest.id.hasPrefix("apfelbindung:test-")
        )
    } else {
        check("T42 test unique id sanitizes control characters", false)
    }

    var loopGuard = NotificationLoopGuard()
    check("T42 fresh outgoing id allowed", loopGuard.allowsOutgoingNotification(id: "apfelbindung:test-1"))
    loopGuard.recordIncomingRemoteNotification(id: "phone-notification-1")
    check(
        "T42 incoming raw id blocked from outgoing",
        !loopGuard.allowsOutgoingNotification(id: "phone-notification-1")
    )
    check(
        "T42 incoming namespaced id blocked from outgoing",
        !loopGuard.allowsOutgoingNotification(id: "apfelbindung:phone-notification-1")
    )
    check(
        "T42 unrelated outgoing id still allowed",
        loopGuard.allowsOutgoingNotification(id: "apfelbindung:local-1")
    )
    loopGuard.recordDeliveredNotification(id: "apfelbindung:local-1")
    check(
        "T42 delivered outgoing id is deduplicated",
        !loopGuard.allowsOutgoingNotification(id: "apfelbindung:local-1")
    )
    var boundedGuard = NotificationLoopGuard(capacity: 3)
    for index in 0..<5 {
        boundedGuard.recordDeliveredNotification(id: "id-\(index)")
    }
    check("T42 loop guard history is bounded", boundedGuard.seenIDs.count <= 3)
    check("T42 loop guard drops oldest id", boundedGuard.allowsOutgoingNotification(id: "id-0"))
    loopGuard.reset()
    check(
        "T42 loop guard reset clears history",
        loopGuard.allowsOutgoingNotification(id: "phone-notification-1")
    )
    check("T42 empty id is never allowed", !NotificationLoopGuard().allowsOutgoingNotification(id: "  "))
}

// MARK: - Shared helpers for S11 update/log tests

private final class LogicTestUpdateTransport: UpdateTransport, @unchecked Sendable {
    enum SendMode {
        case response(UpdateHTTPResponse)
        case failure(Error)
        case sequence([Result<UpdateHTTPResponse, Error>])
    }

    enum DownloadMode {
        case none
        case failure(Error)
        case write(Data?, statusCode: Int, headers: [String: String], progress: [(Int64, Int64)])
        case writeThenFail(Data, Error)
    }

    private let lock = NSLock()
    private var sendMode: SendMode
    private var downloadMode: DownloadMode = .none
    private var sendIndex = 0
    private var recordedSendRequests: [URLRequest] = []
    private var recordedDownloadRequests: [URLRequest] = []

    init(send: SendMode) {
        self.sendMode = send
    }

    func setDownloadMode(_ mode: DownloadMode) {
        lock.lock()
        downloadMode = mode
        lock.unlock()
    }

    func sentRequests() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedSendRequests
    }

    func downloadRequests() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedDownloadRequests
    }

    private func nextSend(request: URLRequest) -> (SendMode, Int) {
        lock.lock()
        defer { lock.unlock() }
        recordedSendRequests.append(request)
        let mode = sendMode
        let index = sendIndex
        sendIndex += 1
        return (mode, index)
    }

    private func nextDownload(request: URLRequest) -> DownloadMode {
        lock.lock()
        defer { lock.unlock() }
        recordedDownloadRequests.append(request)
        return downloadMode
    }

    func send(_ request: URLRequest) async throws -> UpdateHTTPResponse {
        let (mode, index) = nextSend(request: request)
        switch mode {
        case .response(let response):
            return response
        case .failure(let error):
            throw error
        case .sequence(let results):
            guard !results.isEmpty else { throw URLError(.badServerResponse) }
            let result = index < results.count ? results[index] : results[results.count - 1]
            return try result.get()
        }
    }

    func download(
        _ request: URLRequest,
        to destination: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> UpdateHTTPResponse {
        let mode = nextDownload(request: request)
        switch mode {
        case .none:
            throw URLError(.badServerResponse)
        case .failure(let error):
            throw error
        case .write(let data, let statusCode, let headers, let progress):
            for step in progress {
                onProgress(step.0, step.1)
            }
            if let data, (200..<300).contains(statusCode) {
                try FileManager.default.createDirectory(
                    at: destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: destination, options: .atomic)
            }
            return UpdateHTTPResponse(statusCode: statusCode, headers: headers)
        case .writeThenFail(let data, let error):
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: destination, options: .atomic)
            throw error
        }
    }
}

private final class LogicTestLogCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [String] = []

    func append(_ message: String) {
        lock.lock()
        messages.append(message)
        lock.unlock()
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return messages
    }
}

private final class LogicTestProgressCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(Int64, Int64)] = []

    func append(_ received: Int64, _ expected: Int64) {
        lock.lock()
        values.append((received, expected))
        lock.unlock()
    }

    func last() -> (Int64, Int64)? {
        lock.lock()
        defer { lock.unlock() }
        return values.last
    }

    func count() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return values.count
    }
}

private final class LogicTestBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T?

    func store(_ value: T) {
        lock.lock()
        self.value = value
        lock.unlock()
    }

    func load() -> T? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private func awaitLogicResult<T>(_ operation: @escaping @Sendable () async -> T) -> T? {
    let semaphore = DispatchSemaphore(value: 0)
    let box = LogicTestBox<T>()
    Task.detached {
        let value = await operation()
        box.store(value)
        semaphore.signal()
    }
    guard semaphore.wait(timeout: .now() + 10) == .success else { return nil }
    return box.load()
}

private func makeTempLogicDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("apfelbindung-logic-tests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func makeReleaseJSONData(
    tag: String = "v4.0.0",
    htmlURL: String = "https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0",
    body: String = "Release notes",
    publishedAt: String? = "2026-12-14T12:00:00Z",
    assets: [[String: Any]]
) -> Data {
    var object: [String: Any] = [
        "tag_name": tag,
        "html_url": htmlURL,
        "body": body,
        "assets": assets
    ]
    if let publishedAt {
        object["published_at"] = publishedAt
    }
    return (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
}

private func makeAssetJSON(
    name: String,
    url: String,
    size: Int64 = 1024,
    contentType: String = "application/octet-stream"
) -> [String: Any] {
    [
        "name": name,
        "browser_download_url": url,
        "size": size,
        "content_type": contentType
    ]
}

private func makeSymbolicHash(for text: String) -> String {
    UpdateSHA256Hasher.hash(data: Data(text.utf8))
}

private func makeUpdateInfo(
    packageName: String = "Apfelbindung-4.0.0.pkg",
    packageURL: URL? = nil,
    size: Int64 = 3,
    checksumName: String? = "Apfelbindung-4.0.0.pkg.sha256",
    checksumURL: URL? = nil
) -> UpdateInfo {
    let defaultPackageURL = URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/Apfelbindung-4.0.0.pkg")
    let package = packageURL ?? defaultPackageURL
    let packageAsset: GitHubReleaseAsset? = package.map {
        GitHubReleaseAsset(name: packageName, downloadURL: $0, size: size, contentType: "application/octet-stream")
    }
    let checksumAsset: GitHubReleaseAsset?
    if let checksumName {
        let url = checksumURL ?? URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/Apfelbindung-4.0.0.pkg.sha256")
        checksumAsset = url.map {
            GitHubReleaseAsset(name: checksumName, downloadURL: $0, size: 80, contentType: "text/plain")
        }
    } else {
        checksumAsset = nil
    }
    return UpdateInfo(
        version: SemanticVersion.parse("4.0.0")!,
        tagName: "v4.0.0",
        htmlURL: URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0")!,
        body: "Release notes",
        publishedAt: Date(timeIntervalSince1970: 1_797_000_000),
        packageAsset: packageAsset,
        checksumAsset: checksumAsset
    )
}

// MARK: - T43 (US-31): GitHub Releases updater

private func testUpdateChecker() {
    print("\nT43 — GitHub Releases updater: semver, assets, states, errors and downloads (US-31)")

    // MARK: Semver parsing and precedence
    if let parsed = SemanticVersion.parse("v4.0.0") {
        checkEqual("T43 v-prefixed semver parses major", parsed.major, 4)
        checkEqual("T43 v-prefixed semver parses minor", parsed.minor, 0)
        checkEqual("T43 v-prefixed semver parses patch", parsed.patch, 0)
        checkEqual("T43 v-prefixed semver description", parsed.description, "4.0.0")
    } else {
        check("T43 v-prefixed semver parses", false)
    }
    checkEqual("T43 v and plain tags are equal", SemanticVersion.parse("v4.0.0"), SemanticVersion.parse("4.0.0"))
    checkEqual("T43 uppercase V prefix allowed", SemanticVersion.parse("V4.1.2"), SemanticVersion.parse("4.1.2"))
    checkEqual(
        "T43 build metadata is ignored for equality",
        SemanticVersion.parse("4.0.0+build.7"),
        SemanticVersion.parse("4.0.0")
    )
    checkEqual(
        "T43 prerelease description preserved",
        SemanticVersion.parse("v4.0.0-beta.2")?.description,
        "4.0.0-beta.2"
    )

    let invalidSemverSamples = [
        "", "v", "4.0", "4.0.0.0", "4.0.x", "v4.0.0-", "04.0.0",
        "4.0.0-01", "4.0.0-beta..1", "4.0.0+bad..meta", "4.0.0 ", "nightly"
    ]
    for (index, sample) in invalidSemverSamples.enumerated() {
        check("T43 invalid semver rejected #\(index)", SemanticVersion.parse(sample) == nil)
    }

    let orderedTags = [
        "4.0.0-alpha", "4.0.0-alpha.1", "4.0.0-alpha.beta",
        "4.0.0-beta", "4.0.0-beta.2", "4.0.0-beta.11",
        "4.0.0-rc.1", "4.0.0"
    ]
    let orderedVersions = orderedTags.compactMap(SemanticVersion.parse)
    checkEqual("T43 precedence sequence parses", orderedVersions.count, orderedTags.count)
    if orderedVersions.count == orderedTags.count {
        for index in 0..<(orderedVersions.count - 1) {
            check("T43 semver precedence \(index)", orderedVersions[index] < orderedVersions[index + 1])
            check("T43 semver precedence reverse \(index)", !(orderedVersions[index + 1] < orderedVersions[index]))
        }
    }
    if let numericPre = SemanticVersion.parse("1.0.0-1"),
       let alphaPre = SemanticVersion.parse("1.0.0-alpha") {
        check("T43 numeric prerelease sorts before alphanumeric", numericPre < alphaPre)
    } else {
        check("T43 numeric prerelease parse", false)
    }
    if let rc = SemanticVersion.parse("4.0.0-rc.1"), let release = SemanticVersion.parse("4.0.0") {
        check("T43 release sorts after prerelease", rc < release)
        check("T43 rc is not newer than release", !(rc > release))
    } else {
        check("T43 release/prerelease parse", false)
    }
    if let newer = SemanticVersion.parse("4.1.0"), let older = SemanticVersion.parse("4.0.9") {
        check("T43 minor bump beats patch", older < newer)
    } else {
        check("T43 minor/patch parse", false)
    }

    // MARK: HTTPS URL validation and request shape
    checkEqual(
        "T43 releases endpoint is exact",
        UpdateCheckerConstants.latestReleaseURL.absoluteString,
        "https://api.github.com/repos/rockmadehome/Apfelbindung/releases/latest"
    )
    check("T43 releases endpoint is https", UpdateURLPolicy.isSecureHTTPS(UpdateCheckerConstants.latestReleaseURL))
    check(
        "T43 https asset URL allowed",
        UpdateURLPolicy.isSecureHTTPS(URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/a.pkg"))
    )
    check("T43 http URL rejected", !UpdateURLPolicy.isSecureHTTPS(URL(string: "http://github.com/a.pkg")))
    check("T43 file URL rejected", !UpdateURLPolicy.isSecureHTTPS(URL(fileURLWithPath: "/tmp/a.pkg")))
    check("T43 javascript URL rejected", !UpdateURLPolicy.isSecureHTTPS(URL(string: "javascript:alert(1)")))
    check(
        "T43 credentials in URL rejected",
        !UpdateURLPolicy.isSecureHTTPS(URL(string: "https://user:pass@example.com/a.pkg"))
    )
    check("T43 nil URL rejected", !UpdateURLPolicy.isSecureHTTPS(nil))
    check(
        "T43 trusted GitHub release asset URL allowed",
        UpdateURLPolicy.isTrustedAssetURL(URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/a.pkg"))
    )
    check(
        "T43 GitHub redirect asset hosts allowed",
        UpdateURLPolicy.isTrustedAssetURL(URL(string: "https://objects.githubusercontent.com/github-production-release-asset/x"))
            && UpdateURLPolicy.isTrustedAssetURL(URL(string: "https://release-assets.githubusercontent.com/x"))
    )
    check(
        "T43 API repository URL allowed for checks",
        UpdateURLPolicy.isTrustedGitHubURL(UpdateCheckerConstants.latestReleaseURL)
    )
    check(
        "T43 arbitrary https host rejected for assets",
        !UpdateURLPolicy.isTrustedAssetURL(URL(string: "https://example.com/rockmadehome/Apfelbindung/releases/download/a.pkg"))
    )
    check(
        "T43 other GitHub repository rejected",
        !UpdateURLPolicy.isTrustedAssetURL(URL(string: "https://github.com/other/Apfelbindung/releases/download/v4.0.0/a.pkg"))
            && !UpdateURLPolicy.isTrustedGitHubURL(URL(string: "https://github.com/other/Apfelbindung/releases/tag/v4.0.0"))
    )
    check(
        "T43 GitHub non-release-download path rejected for assets",
        !UpdateURLPolicy.isTrustedAssetURL(URL(string: "https://github.com/rockmadehome/Apfelbindung/raw/main/a.pkg"))
    )
    check(
        "T43 redirects restricted to trusted GitHub hosts",
        UpdateURLPolicy.allowsRedirect(to: URLRequest(url: URL(string: "https://release-assets.githubusercontent.com/x")!))
            && UpdateURLPolicy.allowsRedirect(to: URLRequest(url: URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/a.pkg")!))
            && !UpdateURLPolicy.allowsRedirect(to: URLRequest(url: URL(string: "https://example.com/x")!))
            && !UpdateURLPolicy.allowsRedirect(to: URLRequest(url: URL(string: "http://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/a.pkg")!))
    )

    let releaseRequest = UpdateRequestFactory.releaseRequest(currentVersion: SemanticVersion.parse("3.1.1"))
    checkEqual("T43 request URL", releaseRequest.url, UpdateCheckerConstants.latestReleaseURL)
    checkEqual("T43 request method", releaseRequest.httpMethod, "GET")
    check("T43 request has no Authorization header", releaseRequest.value(forHTTPHeaderField: "Authorization") == nil)
    checkEqual("T43 request Accept header", releaseRequest.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
    check(
        "T43 request User-Agent names Apfelbindung",
        (releaseRequest.value(forHTTPHeaderField: "User-Agent") ?? "").hasPrefix("Apfelbindung/")
    )
    check("T43 request timeout bounded", releaseRequest.timeoutInterval > 0 && releaseRequest.timeoutInterval <= 30)
    if let assetURL = URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/a.pkg") {
        let assetRequest = UpdateRequestFactory.assetRequest(url: assetURL, accept: "application/octet-stream", timeout: 30)
        check("T43 asset request is https", UpdateURLPolicy.isSecureHTTPS(assetRequest.url))
        check("T43 asset request has no Authorization header", assetRequest.value(forHTTPHeaderField: "Authorization") == nil)
    } else {
        check("T43 asset request URL builds", false)
    }

    // MARK: Release JSON decoding and asset selection
    let packageName = "Apfelbindung-4.0.0.pkg"
    let packageURLString = "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/Apfelbindung-4.0.0.pkg"
    let checksumName = packageName + ".sha256"
    let checksumURLString = "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/Apfelbindung-4.0.0.pkg.sha256"
    let releaseJSON = makeReleaseJSONData(assets: [
        makeAssetJSON(name: "Apfelbindung-4.0.0.dmg", url: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/Apfelbindung-4.0.0.dmg"),
        makeAssetJSON(name: packageName, url: packageURLString, size: 12345),
        makeAssetJSON(name: checksumName, url: checksumURLString, size: 80, contentType: "text/plain"),
        makeAssetJSON(name: "notes.txt", url: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/notes.txt", size: 12, contentType: "text/plain")
    ])

    var parsedRelease: GitHubRelease?
    switch GitHubReleaseParser.parse(releaseJSON) {
    case .success(let release):
        parsedRelease = release
    case .failure:
        parsedRelease = nil
    }
    if let release = parsedRelease {
        checkEqual("T43 release version decoded", release.version.description, "4.0.0")
        checkEqual("T43 release tag decoded", release.tagName, "v4.0.0")
        checkEqual(
            "T43 release html_url decoded",
            release.htmlURL.absoluteString,
            "https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0"
        )
        checkEqual("T43 release body decoded", release.body, "Release notes")
        check("T43 release publishedAt decoded", release.publishedAt != nil)
        checkEqual("T43 release assets decoded", release.assets.count, 4)

        let selection = UpdateAssetSelector.select(assets: release.assets, version: release.version)
        checkEqual("T43 selects pkg asset", selection.package?.name, packageName)
        checkEqual("T43 selects matching sha256 asset", selection.checksum?.name, checksumName)
        check(
            "T43 selected asset URLs are https",
            UpdateURLPolicy.isSecureHTTPS(selection.package?.downloadURL)
                && UpdateURLPolicy.isSecureHTTPS(selection.checksum?.downloadURL)
        )
    } else {
        check("T43 release JSON decodes", false)
    }

    if let pkgURL = URL(string: packageURLString) {
        let pkgOnly = GitHubReleaseAsset(name: packageName, downloadURL: pkgURL, size: 1, contentType: nil)
        guard let version = SemanticVersion.parse("4.0.0") else {
            check("T43 version parse for asset selection", false)
            return
        }
        let noPkg = UpdateAssetSelector.select(assets: [], version: version)
        check("T43 empty assets select no package", noPkg.package == nil && noPkg.checksum == nil)

        let insecureAsset = GitHubReleaseAsset(
            name: "evil.pkg",
            downloadURL: URL(string: "http://example.com/evil.pkg") ?? pkgURL,
            size: 1,
            contentType: nil
        )
        let insecureSelection = UpdateAssetSelector.select(assets: [insecureAsset], version: version)
        check("T43 http asset URL is not selectable", insecureSelection.package == nil)

        let unrelated = GitHubReleaseAsset(
            name: "Apfelbindung-4.0.0.dmg.sha256",
            downloadURL: URL(string: "https://github.com/rockmadehome/Apfelbindung/releases/download/v4.0.0/Apfelbindung-4.0.0.dmg.sha256") ?? pkgURL,
            size: 1,
            contentType: "text/plain"
        )
        let untrustedAsset = GitHubReleaseAsset(
            name: packageName,
            downloadURL: URL(string: "https://example.com/Apfelbindung-4.0.0.pkg") ?? pkgURL,
            size: 1,
            contentType: nil
        )
        check(
            "T43 untrusted https asset host is not selectable",
            UpdateAssetSelector.select(assets: [untrustedAsset], version: version).package == nil
        )
        let exact = GitHubReleaseAsset(
            name: packageName + ".sha256",
            downloadURL: URL(string: checksumURLString) ?? pkgURL,
            size: 1,
            contentType: "text/plain"
        )
        let preferred = UpdateAssetSelector.select(assets: [pkgOnly, unrelated, exact], version: version)
        checkEqual("T43 exact checksum preferred over unrelated sha256", preferred.checksum?.name, packageName + ".sha256")
        let unrelatedOnly = UpdateAssetSelector.select(assets: [pkgOnly, unrelated], version: version)
        check("T43 unrelated sha256 is not selected as checksum", unrelatedOnly.checksum == nil)
    }

    let invalidReleaseSamples: [(String, Data, UpdateParseError)] = [
        ("empty response", Data(), .emptyResponse),
        ("malformed json", Data("{not-json".utf8), .malformedJSON),
        ("missing tag", makeReleaseJSONDataWithMissingTag(), .missingTag),
        ("invalid tag version", makeReleaseJSONData(tag: "nightly", assets: []), .invalidVersion),
        (
            "http html url",
            makeReleaseJSONData(htmlURL: "http://example.com/release", assets: []),
            .invalidHTMLURL
        ),
        (
            "http asset url",
            makeReleaseJSONData(assets: [
                makeAssetJSON(name: packageName, url: "http://example.com/Apfelbindung-4.0.0.pkg")
            ]),
            .invalidAssetURL
        ),
        (
            "untrusted html host",
            makeReleaseJSONData(htmlURL: "https://example.com/release", assets: []),
            .untrustedHTMLURL
        ),
        (
            "untrusted https asset host",
            makeReleaseJSONData(assets: [
                makeAssetJSON(name: packageName, url: "https://example.com/Apfelbindung-4.0.0.pkg")
            ]),
            .untrustedAssetURL
        ),
        (
            "other GitHub repository asset",
            makeReleaseJSONData(assets: [
                makeAssetJSON(name: packageName, url: "https://github.com/other/Apfelbindung/releases/download/v4.0.0/Apfelbindung-4.0.0.pkg")
            ]),
            .untrustedAssetURL
        ),
        (
            "oversized response",
            Data(count: UpdateCheckerConstants.maxReleaseJSONBytes + 1),
            .responseTooLarge
        )
    ]
    for (label, data, expected) in invalidReleaseSamples {
        switch GitHubReleaseParser.parse(data) {
        case .success:
            check("T43 rejects \(label)", false)
        case .failure(let error):
            checkEqual("T43 rejects \(label)", error, expected)
        }
    }

    // MARK: Version state decisions
    if let release = parsedRelease, let currentOld = SemanticVersion.parse("3.1.1") {
        let state = UpdateVersionEvaluator.evaluate(release: release, currentVersion: currentOld)
        if case .updateAvailable(let info) = state {
            checkEqual("T43 newer release reports available version", info.version.description, "4.0.0")
            checkEqual("T43 available info keeps body", info.body, "Release notes")
            checkEqual("T43 available info selects package", info.packageAsset?.name, packageName)
            checkEqual("T43 available info selects checksum", info.checksumAsset?.name, checksumName)
            check("T43 available info has package", info.packageAvailable)
            checkEqual(
                "T43 available info keeps release page",
                info.htmlURL.absoluteString,
                "https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0"
            )
        } else {
            check("T43 newer release reports updateAvailable", false)
        }
    } else {
        check("T43 release available for state tests", false)
    }
    if let release = parsedRelease, let currentSame = SemanticVersion.parse("4.0.0") {
        checkEqual(
            "T43 same version is up to date",
            UpdateVersionEvaluator.evaluate(release: release, currentVersion: currentSame),
            .upToDate
        )
    }
    if let release = parsedRelease, let currentNewer = SemanticVersion.parse("4.1.0") {
        checkEqual(
            "T43 newer local version is up to date",
            UpdateVersionEvaluator.evaluate(release: release, currentVersion: currentNewer),
            .upToDate
        )
    }
    let prereleaseJSON = makeReleaseJSONData(tag: "v4.0.0-rc.1", assets: [])
    if let prerelease = try? GitHubReleaseParser.parse(prereleaseJSON).get(),
       let currentRelease = SemanticVersion.parse("4.0.0"),
       let currentBeta = SemanticVersion.parse("4.0.0-beta.2"),
       let currentRC = SemanticVersion.parse("4.0.0-rc.1") {
        checkEqual(
            "T43 local release beats prerelease",
            UpdateVersionEvaluator.evaluate(release: prerelease, currentVersion: currentRelease),
            .upToDate
        )
        let betaState = UpdateVersionEvaluator.evaluate(release: prerelease, currentVersion: currentBeta)
        if case .updateAvailable(let betaInfo) = betaState {
            checkEqual("T43 newer prerelease is offered", betaInfo.version.description, "4.0.0-rc.1")
        } else {
            check("T43 newer prerelease is offered", false)
        }
        checkEqual(
            "T43 equal prerelease is up to date",
            UpdateVersionEvaluator.evaluate(release: prerelease, currentVersion: currentRC),
            .upToDate
        )
        if let currentNewerRC = SemanticVersion.parse("4.0.0-rc.2") {
            checkEqual(
                "T43 newer local prerelease is up to date",
                UpdateVersionEvaluator.evaluate(release: prerelease, currentVersion: currentNewerRC),
                .upToDate
            )
        } else {
            check("T43 newer prerelease parse", false)
        }
    } else {
        check("T43 prerelease release parsing", false)
    }
    let stableJSON = makeReleaseJSONData(tag: "v4.0.0", assets: [])
    if let stable = try? GitHubReleaseParser.parse(stableJSON).get(),
       let currentRC = SemanticVersion.parse("4.0.0-rc.1") {
        let state = UpdateVersionEvaluator.evaluate(release: stable, currentVersion: currentRC)
        if case .updateAvailable = state {
            check("T43 stable release updates prerelease", true)
        } else {
            check("T43 stable release updates prerelease", false)
        }
    }

    // MARK: Error mapping
    checkEqual("T43 offline maps to network message", UpdateErrorMapper.message(for: URLError(.notConnectedToInternet)), UpdateMessages.networkUnavailable)
    checkEqual("T43 host failure maps to network message", UpdateErrorMapper.message(for: URLError(.cannotFindHost)), UpdateMessages.networkUnavailable)
    checkEqual("T43 timeout maps to timeout message", UpdateErrorMapper.message(for: URLError(.timedOut)), UpdateMessages.timeout)
    checkEqual("T43 cancellation detected", UpdateErrorMapper.message(for: URLError(.cancelled)), UpdateMessages.cancelled)
    checkEqual(
        "T43 403 rate limit maps to rate limit message",
        UpdateErrorMapper.message(forStatusCode: 403, headers: ["X-RateLimit-Remaining": "0"]),
        UpdateMessages.rateLimited
    )
    checkEqual(
        "T43 429 maps to rate limit message",
        UpdateErrorMapper.message(forStatusCode: 429),
        UpdateMessages.rateLimited
    )
    checkEqual(
        "T43 404 maps to not found message",
        UpdateErrorMapper.message(forStatusCode: 404),
        UpdateMessages.notFound
    )
    check(
        "T43 500 maps to controlled server message",
        UpdateErrorMapper.message(forStatusCode: 500).contains("HTTP 500")
    )
    check(
        "T43 unexpected status maps to controlled message",
        UpdateErrorMapper.message(forStatusCode: 418).contains("HTTP 418")
    )
    checkEqual(
        "T43 malformed JSON error maps to invalid response",
        UpdateErrorMapper.message(for: UpdateParseError.malformedJSON),
        UpdateMessages.invalidResponse
    )
    checkEqual(
        "T43 invalid asset URL error maps to invalid URL",
        UpdateErrorMapper.message(for: UpdateParseError.invalidAssetURL),
        UpdateMessages.invalidURL
    )
    checkEqual(
        "T43 untrusted asset URL error maps to untrusted message",
        UpdateErrorMapper.message(for: UpdateParseError.untrustedAssetURL),
        UpdateMessages.untrustedURL
    )
    checkEqual(
        "T43 untrusted html URL error maps to untrusted message",
        UpdateErrorMapper.message(for: UpdateParseError.untrustedHTMLURL),
        UpdateMessages.untrustedURL
    )
    checkEqual(
        "T43 untrusted redirect transport error maps to untrusted redirect message",
        UpdateErrorMapper.message(for: UpdateTransportError.untrustedRedirect),
        UpdateMessages.untrustedRedirect
    )
    checkEqual(
        "T43 oversized actual package error maps to packageTooLarge",
        UpdateErrorMapper.message(for: UpdateTransportError.packageTooLarge),
        UpdateMessages.packageTooLarge
    )
    check(
        "T43 download limit policy catches written/expected/content-length overflow",
        UpdateDownloadLimitPolicy.exceedsLimit(written: 11, maxBytes: 10)
            && UpdateDownloadLimitPolicy.exceedsLimit(written: 1, expected: 11, maxBytes: 10)
            && UpdateDownloadLimitPolicy.exceedsLimit(written: 1, contentLength: 11, maxBytes: 10)
            && !UpdateDownloadLimitPolicy.exceedsLimit(written: 10, expected: 10, contentLength: 10, maxBytes: 10)
            && !UpdateDownloadLimitPolicy.exceedsLimit(written: 1, expected: -1, maxBytes: 10)
    )

    // MARK: Core check() with injected transport
    let successTransport = LogicTestUpdateTransport(
        send: .response(UpdateHTTPResponse(data: releaseJSON, statusCode: 200))
    )
    let successLogs = LogicTestLogCapture()
    let successCore = UpdateCheckerCore(
        transport: successTransport,
        currentVersion: SemanticVersion.parse("3.1.1"),
        downloadDirectory: makeTempLogicDirectory(),
        log: { message, _ in successLogs.append(message) }
    )
    if let state = awaitLogicResult({ await successCore.check() }) {
        if case .updateAvailable(let info) = state {
            checkEqual("T43 core check reports version", info.version.description, "4.0.0")
            checkEqual("T43 core check selects package", info.packageAsset?.name, packageName)
        } else {
            check("T43 core check reports updateAvailable", false)
        }
    } else {
        check("T43 core check completes", false)
    }
    checkEqual("T43 core check sends one request", successTransport.sentRequests().count, 1)
    if let request = successTransport.sentRequests().first {
        checkEqual("T43 core check request URL", request.url, UpdateCheckerConstants.latestReleaseURL)
        check("T43 core check request has no Authorization", request.value(forHTTPHeaderField: "Authorization") == nil)
    }
    check(
        "T43 core check logs contain version, not release body",
        successLogs.snapshot().joined(separator: "\n").contains("4.0.0")
            && !successLogs.snapshot().joined(separator: "\n").contains("Release notes")
    )

    let upToDateTransport = LogicTestUpdateTransport(
        send: .response(UpdateHTTPResponse(data: releaseJSON, statusCode: 200))
    )
    let upToDateCore = UpdateCheckerCore(
        transport: upToDateTransport,
        currentVersion: SemanticVersion.parse("4.0.0"),
        downloadDirectory: makeTempLogicDirectory(),
        log: { _, _ in }
    )
    if let state = awaitLogicResult({ await upToDateCore.check() }) {
        checkEqual("T43 core check reports up to date", state, .upToDate)
    } else {
        check("T43 up-to-date core check completes", false)
    }

    let invalidVersionCore = UpdateCheckerCore(
        transport: LogicTestUpdateTransport(send: .response(UpdateHTTPResponse(data: releaseJSON, statusCode: 200))),
        currentVersion: nil,
        downloadDirectory: makeTempLogicDirectory(),
        log: { _, _ in }
    )
    let invalidVersionTransport = invalidVersionCore.transport as? LogicTestUpdateTransport
    if let state = awaitLogicResult({ await invalidVersionCore.check() }) {
        checkEqual("T43 unknown current version fails safely", state, .failed(message: UpdateMessages.currentVersionUnknown))
    } else {
        check("T43 unknown current version check completes", false)
    }
    checkEqual("T43 unknown current version does not call network", invalidVersionTransport?.sentRequests().count ?? -1, 0)

    let errorScenarios: [(String, LogicTestUpdateTransport.SendMode, UpdateState)] = [
        ("offline", .failure(URLError(.notConnectedToInternet)), .failed(message: UpdateMessages.networkUnavailable)),
        ("timeout", .failure(URLError(.timedOut)), .failed(message: UpdateMessages.timeout)),
        ("rate limit", .response(UpdateHTTPResponse(data: Data(), statusCode: 403, headers: ["X-RateLimit-Remaining": "0"])), .failed(message: UpdateMessages.rateLimited)),
        ("not found", .response(UpdateHTTPResponse(data: Data(), statusCode: 404)), .failed(message: UpdateMessages.notFound)),
        ("server error", .response(UpdateHTTPResponse(statusCode: 500)), .failed(message: "GitHub is temporarily unavailable (HTTP 500). Please try again later.")),
        ("malformed json", .response(UpdateHTTPResponse(data: Data("{broken".utf8), statusCode: 200)), .failed(message: UpdateMessages.invalidResponse)),
        ("cancelled", .failure(URLError(.cancelled)), .idle)
    ]
    for (label, mode, expected) in errorScenarios {
        let core = UpdateCheckerCore(
            transport: LogicTestUpdateTransport(send: mode),
            currentVersion: SemanticVersion.parse("3.1.1"),
            downloadDirectory: makeTempLogicDirectory(),
            log: { _, _ in }
        )
        if let state = awaitLogicResult({ await core.check() }) {
            checkEqual("T43 core handles \(label)", state, expected)
        } else {
            check("T43 core handles \(label)", false)
        }
    }

    let secretLikeToken = "ghp_SyntheticToken0123456789abcdef"
    let leakyMalformedBody = Data("{\"leak\":\"\(secretLikeToken)\"".utf8)
    let leakLogs = LogicTestLogCapture()
    let leakCore = UpdateCheckerCore(
        transport: LogicTestUpdateTransport(send: .response(UpdateHTTPResponse(data: leakyMalformedBody, statusCode: 200))),
        currentVersion: SemanticVersion.parse("3.1.1"),
        downloadDirectory: makeTempLogicDirectory(),
        log: { message, _ in leakLogs.append(message) }
    )
    if let state = awaitLogicResult({ await leakCore.check() }) {
        if case .failed(let message) = state {
            check("T43 malformed response does not expose response content", !message.contains(secretLikeToken))
        } else {
            check("T43 malformed response fails", false)
        }
    } else {
        check("T43 leak check completes", false)
    }
    check(
        "T43 check logs never include tokens or response payloads",
        !leakLogs.snapshot().joined(separator: "\n").contains(secretLikeToken)
    )

    // MARK: Progress and checksum pure helpers
    let half = UpdateDownloadProgress(receivedBytes: 50, expectedBytes: 100)
    checkEqual("T43 progress fraction half", half.fractionCompleted, 0.5)
    checkEqual(
        "T43 progress clamps above expected",
        UpdateDownloadProgress(receivedBytes: 150, expectedBytes: 100).fractionCompleted,
        1.0
    )
    checkEqual(
        "T43 progress zero expected is zero",
        UpdateDownloadProgress(receivedBytes: 50, expectedBytes: 0).fractionCompleted,
        0.0
    )
    check("T43 unknown expected length is indeterminate", UpdateDownloadProgress(receivedBytes: 50, expectedBytes: -1).isIndeterminate)
    checkEqual(
        "T43 progress clamps negative bytes",
        UpdateDownloadProgress(receivedBytes: -5, expectedBytes: 10).receivedBytes,
        0
    )

    let abcHash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    checkEqual("T43 SHA256 known vector", makeSymbolicHash(for: "abc"), abcHash)
    let checksumData = Data("\(abcHash.uppercased())  \(packageName)\n".utf8)
    switch UpdateChecksumParser.parse(data: checksumData, packageName: packageName) {
    case .success(let value):
        checkEqual("T43 checksum parser normalizes hash", value, abcHash)
    case .failure:
        check("T43 checksum parser accepts checksum file", false)
    }
    switch UpdateChecksumParser.parse(data: Data(abcHash.utf8), packageName: nil) {
    case .success(let value):
        checkEqual("T43 checksum parser accepts bare hash", value, abcHash)
    case .failure:
        check("T43 checksum parser accepts bare hash", false)
    }
    let multiChecksumData = Data("\(String(repeating: "0", count: 64))  other.pkg\n\(abcHash)  \(packageName)\n".utf8)
    switch UpdateChecksumParser.parse(data: multiChecksumData, packageName: packageName) {
    case .success(let value):
        checkEqual("T43 checksum parser selects matching filename", value, abcHash)
    case .failure:
        check("T43 checksum parser selects matching filename", false)
    }
    check("T43 checksum parser rejects empty", (try? UpdateChecksumParser.parse(data: Data()).get()) == nil)
    check("T43 checksum parser rejects malformed", (try? UpdateChecksumParser.parse(data: Data("not-a-hash".utf8)).get()) == nil)
    check("T43 checksum parser rejects short hash", (try? UpdateChecksumParser.parse(data: Data("abc".utf8)).get()) == nil)
    checkEqual(
        "T43 checksum policy matches ignoring case",
        UpdateChecksumPolicy.decide(expected: abcHash.uppercased(), actual: abcHash),
        .verified
    )
    checkEqual(
        "T43 checksum policy detects mismatch",
        UpdateChecksumPolicy.decide(expected: abcHash, actual: makeSymbolicHash(for: "abd")),
        .mismatch
    )
    checkEqual(
        "T43 checksum policy rejects malformed",
        UpdateChecksumPolicy.decide(expected: "short", actual: abcHash),
        .malformed
    )

    checkEqual(
        "T43 filename sanitizer keeps safe pkg name",
        UpdateFilenameSanitizer.safePackageName("Apfelbindung-4.0.0.pkg"),
        "Apfelbindung-4.0.0.pkg"
    )
    check("T43 filename sanitizer rejects traversal", UpdateFilenameSanitizer.safePackageName("../evil.pkg") == nil)
    check("T43 filename sanitizer rejects subdirectory", UpdateFilenameSanitizer.safePackageName("dir/evil.pkg") == nil)
    check("T43 filename sanitizer rejects non-pkg", UpdateFilenameSanitizer.safePackageName("evil.sh") == nil)
    check("T43 filename sanitizer rejects empty", UpdateFilenameSanitizer.safePackageName("") == nil)

    // MARK: Core download with progress, checksum verification and cleanup
    let downloadDir1 = makeTempLogicDirectory()
    defer { try? FileManager.default.removeItem(at: downloadDir1) }
    let payload = Data("abc".utf8)
    let infoWithChecksum = makeUpdateInfo(size: Int64(payload.count))
    let downloadTransport1 = LogicTestUpdateTransport(
        send: .sequence([
            .success(UpdateHTTPResponse(data: Data("\(abcHash)  \(packageName)\n".utf8), statusCode: 200))
        ])
    )
    downloadTransport1.setDownloadMode(.write(payload, statusCode: 200, headers: [:], progress: [(1, 3), (3, 3)]))
    let progressCapture = LogicTestProgressCapture()
    let downloadCore1 = UpdateCheckerCore(
        transport: downloadTransport1,
        currentVersion: SemanticVersion.parse("3.1.1"),
        downloadDirectory: downloadDir1,
        log: { _, _ in }
    )
    if let state = awaitLogicResult({
        await downloadCore1.download(info: infoWithChecksum) { received, expected in
            progressCapture.append(received, expected)
        }
    }) {
        if case .downloaded(let result) = state {
            check("T43 verified download succeeds", result.verified)
            checkEqual("T43 verified download sha256", result.sha256, abcHash)
            checkEqual("T43 verified download package name", result.packageName, packageName)
            check("T43 verified download file exists", FileManager.default.fileExists(atPath: result.fileURL.path))
            check("T43 verified download stays inside updates directory", result.fileURL.standardizedFileURL.path.hasPrefix(downloadDir1.standardizedFileURL.path + "/"))
        } else {
            check("T43 verified download returns downloaded state", false)
        }
    } else {
        check("T43 verified download completes", false)
    }
    check("T43 download reports progress", progressCapture.count() == 2)
    if let lastProgress = progressCapture.last() {
        checkEqual("T43 last progress received", lastProgress.0, 3)
        checkEqual("T43 last progress expected", lastProgress.1, 3)
    } else {
        check("T43 last progress available", false)
    }
    checkEqual("T43 download sends one asset request", downloadTransport1.downloadRequests().count, 1)
    if let request = downloadTransport1.downloadRequests().first {
        check("T43 download asset request is https", UpdateURLPolicy.isSecureHTTPS(request.url))
        check("T43 download asset request has no Authorization", request.value(forHTTPHeaderField: "Authorization") == nil)
    }
    checkEqual("T43 download fetches one checksum asset", downloadTransport1.sentRequests().count, 1)
    if let checksumRequest = downloadTransport1.sentRequests().first {
        check("T43 checksum request is https", UpdateURLPolicy.isSecureHTTPS(checksumRequest.url))
    }

    let downloadDir2 = makeTempLogicDirectory()
    defer { try? FileManager.default.removeItem(at: downloadDir2) }
    let mismatchHash = makeSymbolicHash(for: "abd")
    let mismatchTransport = LogicTestUpdateTransport(
        send: .sequence([
            .success(UpdateHTTPResponse(data: Data("\(mismatchHash)  \(packageName)\n".utf8), statusCode: 200))
        ])
    )
    mismatchTransport.setDownloadMode(.write(payload, statusCode: 200, headers: [:], progress: []))
    let mismatchCore = UpdateCheckerCore(
        transport: mismatchTransport,
        currentVersion: SemanticVersion.parse("3.1.1"),
        downloadDirectory: downloadDir2,
        log: { _, _ in }
    )
    if let state = awaitLogicResult({ await mismatchCore.download(info: infoWithChecksum) }) {
        checkEqual("T43 checksum mismatch fails", state, .failed(message: UpdateMessages.checksumMismatch))
    } else {
        check("T43 checksum mismatch completes", false)
    }
    check(
        "T43 checksum mismatch removes downloaded package",
        !FileManager.default.fileExists(atPath: downloadDir2.appendingPathComponent(packageName).path)
    )

    let downloadDir3 = makeTempLogicDirectory()
    defer { try? FileManager.default.removeItem(at: downloadDir3) }
    let noChecksumInfo = makeUpdateInfo(checksumName: nil)
    let noChecksumTransport = LogicTestUpdateTransport(send: .failure(URLError(.badServerResponse)))
    noChecksumTransport.setDownloadMode(.write(payload, statusCode: 200, headers: [:], progress: []))
    let noChecksumCore = UpdateCheckerCore(
        transport: noChecksumTransport,
        currentVersion: SemanticVersion.parse("3.1.1"),
        downloadDirectory: downloadDir3,
        log: { _, _ in }
    )
    if let state = awaitLogicResult({ await noChecksumCore.download(info: noChecksumInfo) }) {
        checkEqual("T43 missing checksum fails closed before download", state, .failed(message: UpdateMessages.checksumRequired))
    } else {
        check("T43 no checksum download completes", false)
    }
    check(
        "T43 missing checksum writes no package",
        !FileManager.default.fileExists(atPath: downloadDir3.appendingPathComponent(packageName).path)
    )
    checkEqual("T43 missing checksum avoids package download request", noChecksumTransport.downloadRequests().count, 0)
    checkEqual("T43 missing checksum avoids checksum fetch", noChecksumTransport.sentRequests().count, 0)

    let untrustedPackageDir = makeTempLogicDirectory()
    defer { try? FileManager.default.removeItem(at: untrustedPackageDir) }
    let untrustedPackageInfo = makeUpdateInfo(packageURL: URL(string: "https://example.com/Apfelbindung-4.0.0.pkg"))
    let untrustedPackageTransport = LogicTestUpdateTransport(send: .failure(URLError(.badServerResponse)))
    let untrustedPackageCore = UpdateCheckerCore(
        transport: untrustedPackageTransport,
        currentVersion: SemanticVersion.parse("3.1.1"),
        downloadDirectory: untrustedPackageDir,
        log: { _, _ in }
    )
    if let state = awaitLogicResult({ await untrustedPackageCore.download(info: untrustedPackageInfo) }) {
        checkEqual("T43 untrusted package host rejected", state, .failed(message: UpdateMessages.untrustedURL))
    } else {
        check("T43 untrusted package host check completes", false)
    }
    checkEqual("T43 untrusted package host never calls transport", untrustedPackageTransport.downloadRequests().count, 0)

    let untrustedChecksumDir = makeTempLogicDirectory()
    defer { try? FileManager.default.removeItem(at: untrustedChecksumDir) }
    let untrustedChecksumInfo = makeUpdateInfo(checksumURL: URL(string: "https://example.com/Apfelbindung-4.0.0.pkg.sha256"))
    let untrustedChecksumTransport = LogicTestUpdateTransport(send: .failure(URLError(.badServerResponse)))
    let untrustedChecksumCore = UpdateCheckerCore(
        transport: untrustedChecksumTransport,
        currentVersion: SemanticVersion.parse("3.1.1"),
        downloadDirectory: untrustedChecksumDir,
        log: { _, _ in }
    )
    if let state = awaitLogicResult({ await untrustedChecksumCore.download(info: untrustedChecksumInfo) }) {
        checkEqual("T43 untrusted checksum host rejected", state, .failed(message: UpdateMessages.untrustedURL))
    } else {
        check("T43 untrusted checksum host check completes", false)
    }
    checkEqual("T43 untrusted checksum host never calls transport", untrustedChecksumTransport.downloadRequests().count, 0)

    let oversizedActualDir = makeTempLogicDirectory()
    defer { try? FileManager.default.removeItem(at: oversizedActualDir) }
    let oversizedActualTransport = LogicTestUpdateTransport(send: .failure(URLError(.badServerResponse)))
    oversizedActualTransport.setDownloadMode(.write(payload, statusCode: 200, headers: [:], progress: []))
    let oversizedActualCore = UpdateCheckerCore(
        transport: oversizedActualTransport,
        currentVersion: SemanticVersion.parse("3.1.1"),
        downloadDirectory: oversizedActualDir,
        maxPackageBytes: Int64(payload.count - 1),
        log: { _, _ in }
    )
    if let state = awaitLogicResult({ await oversizedActualCore.download(info: infoWithChecksum) }) {
        checkEqual("T43 oversized received package fails safely", state, .failed(message: UpdateMessages.packageTooLarge))
    } else {
        check("T43 oversized received package check completes", false)
    }
    check(
        "T43 oversized received package is removed",
        !FileManager.default.fileExists(atPath: oversizedActualDir.appendingPathComponent(packageName).path)
    )
    checkEqual("T43 oversized received package skips checksum fetch", oversizedActualTransport.sentRequests().count, 0)

    let cleanupCases: [(String, LogicTestUpdateTransport.DownloadMode, UpdateDownloadState)] = [
        (
            "rate-limited download",
            .write(nil, statusCode: 403, headers: ["X-RateLimit-Remaining": "0"], progress: []),
            .failed(message: UpdateMessages.rateLimited)
        ),
        (
            "offline download",
            .writeThenFail(payload, URLError(.notConnectedToInternet)),
            .failed(message: UpdateMessages.networkUnavailable)
        ),
        (
            "cancelled download",
            .writeThenFail(payload, URLError(.cancelled)),
            .cancelled
        )
    ]
    for (label, downloadMode, expected) in cleanupCases {
        let dir = makeTempLogicDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let transport = LogicTestUpdateTransport(send: .failure(URLError(.badServerResponse)))
        transport.setDownloadMode(downloadMode)
        let core = UpdateCheckerCore(
            transport: transport,
            currentVersion: SemanticVersion.parse("3.1.1"),
            downloadDirectory: dir,
            log: { _, _ in }
        )
        if let state = awaitLogicResult({ await core.download(info: infoWithChecksum) }) {
            checkEqual("T43 handles \(label)", state, expected)
        } else {
            check("T43 handles \(label)", false)
        }
        check(
            "T43 \(label) leaves no partial package",
            !FileManager.default.fileExists(atPath: dir.appendingPathComponent(packageName).path)
        )
    }

    let checksumStatusDir = makeTempLogicDirectory()
    defer { try? FileManager.default.removeItem(at: checksumStatusDir) }
    let checksumStatusTransport = LogicTestUpdateTransport(
        send: .response(UpdateHTTPResponse(statusCode: 404))
    )
    checksumStatusTransport.setDownloadMode(.write(payload, statusCode: 200, headers: [:], progress: []))
    let checksumStatusCore = UpdateCheckerCore(
        transport: checksumStatusTransport,
        currentVersion: SemanticVersion.parse("3.1.1"),
        downloadDirectory: checksumStatusDir,
        log: { _, _ in }
    )
    if let state = awaitLogicResult({ await checksumStatusCore.download(info: infoWithChecksum) }) {
        checkEqual("T43 checksum fetch failure fails safely", state, .failed(message: UpdateMessages.notFound))
    } else {
        check("T43 checksum fetch failure completes", false)
    }
    check(
        "T43 checksum fetch failure removes package",
        !FileManager.default.fileExists(atPath: checksumStatusDir.appendingPathComponent(packageName).path)
    )

    let malformedChecksumDir = makeTempLogicDirectory()
    defer { try? FileManager.default.removeItem(at: malformedChecksumDir) }
    let malformedChecksumTransport = LogicTestUpdateTransport(
        send: .response(UpdateHTTPResponse(data: Data("not-a-checksum".utf8), statusCode: 200))
    )
    malformedChecksumTransport.setDownloadMode(.write(payload, statusCode: 200, headers: [:], progress: []))
    let malformedChecksumCore = UpdateCheckerCore(
        transport: malformedChecksumTransport,
        currentVersion: SemanticVersion.parse("3.1.1"),
        downloadDirectory: malformedChecksumDir,
        log: { _, _ in }
    )
    if let state = awaitLogicResult({ await malformedChecksumCore.download(info: infoWithChecksum) }) {
        checkEqual("T43 malformed checksum fails safely", state, .failed(message: UpdateMessages.checksumMalformed))
    } else {
        check("T43 malformed checksum completes", false)
    }
    check(
        "T43 malformed checksum removes package",
        !FileManager.default.fileExists(atPath: malformedChecksumDir.appendingPathComponent(packageName).path)
    )

    let invalidPackageDir = makeTempLogicDirectory()
    defer { try? FileManager.default.removeItem(at: invalidPackageDir) }
    let insecureInfo = makeUpdateInfo(
        packageURL: URL(string: "http://example.com/Apfelbindung-4.0.0.pkg")
    )
    let insecureDownloadTransport = LogicTestUpdateTransport(send: .failure(URLError(.badServerResponse)))
    let insecureDownloadCore = UpdateCheckerCore(
        transport: insecureDownloadTransport,
        currentVersion: SemanticVersion.parse("3.1.1"),
        downloadDirectory: invalidPackageDir,
        log: { _, _ in }
    )
    if let state = awaitLogicResult({ await insecureDownloadCore.download(info: insecureInfo) }) {
        checkEqual("T43 insecure package URL rejected", state, .failed(message: UpdateMessages.invalidURL))
    } else {
        check("T43 insecure package URL check completes", false)
    }
    checkEqual("T43 insecure package URL never calls transport", insecureDownloadTransport.downloadRequests().count, 0)

    let missingPackageInfo = makeUpdateInfo(checksumName: nil)
    let missingPackageCore = UpdateCheckerCore(
        transport: LogicTestUpdateTransport(send: .failure(URLError(.badServerResponse))),
        currentVersion: SemanticVersion.parse("3.1.1"),
        downloadDirectory: makeTempLogicDirectory(),
        log: { _, _ in }
    )
    if let state = awaitLogicResult({ await missingPackageCore.download(info: UpdateInfo(version: missingPackageInfo.version, tagName: missingPackageInfo.tagName, htmlURL: missingPackageInfo.htmlURL, body: missingPackageInfo.body, publishedAt: missingPackageInfo.publishedAt, packageAsset: nil, checksumAsset: nil)) }) {
        checkEqual("T43 release without pkg fails safely", state, .failed(message: UpdateMessages.missingPackage))
    } else {
        check("T43 release without pkg check completes", false)
    }

    let hasherDir = makeTempLogicDirectory()
    defer { try? FileManager.default.removeItem(at: hasherDir) }
    let hashFileURL = hasherDir.appendingPathComponent("sample.bin")
    do {
        try payload.write(to: hashFileURL)
        checkEqual("T43 file SHA256 matches known vector", UpdateSHA256Hasher.hash(fileAt: hashFileURL), abcHash)
    } catch {
        check("T43 file SHA256 test writes sample", false)
    }
    check("T43 missing file hash returns nil", UpdateSHA256Hasher.hash(fileAt: hasherDir.appendingPathComponent("missing.bin")) == nil)
}

private func makeReleaseJSONDataWithMissingTag() -> Data {
    let object: [String: Any] = [
        "html_url": "https://github.com/rockmadehome/Apfelbindung/releases/tag/v4.0.0",
        "assets": []
    ]
    return (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
}

// MARK: - T44 (US-35): privacy-safe log redaction

private func checkLogRedaction(
    _ name: String,
    _ input: String,
    forbidden: [String],
    required: [String] = ["<redacted>"]
) {
    let output = LogRedactor.redact(input)
    let absent = forbidden.allSatisfy { !output.contains($0) }
    let present = required.allSatisfy { output.contains($0) }
    check(name, absent && present, "redaction expectation failed")
}

private func testLogRedactor() {
    print("\nT44 — centralized log redaction: OTP, notifications, SMS, clipboard, contacts and secrets (US-35)")

    checkLogRedaction("T44 OTP key=value redacted", "otp=123456", forbidden: ["123456"])
    checkLogRedaction("T44 verification_code snake case redacted", "verification_code: 654321", forbidden: ["654321"])
    checkLogRedaction("T44 verification code phrase redacted", "Your verification code is 482913", forbidden: ["482913"])
    checkLogRedaction("T44 bracketed OTP redacted", "[OTP] 771234", forbidden: ["771234"])
    checkLogRedaction("T44 code key redacted", "code=908172", forbidden: ["908172"])
    checkLogRedaction("T44 OTP in free text redacted", "OTP: 559901", forbidden: ["559901"])

    checkLogRedaction(
        "T44 notification quoted title and text redacted",
        "title=\"Synthetic title\" text=\"Synthetic body\" id=42",
        forbidden: ["Synthetic title", "Synthetic body"],
        required: ["<redacted>", "id=42"]
    )
    checkLogRedaction(
        "T44 notification phrase title redacted",
        "notification title: Synthetic title",
        forbidden: ["Synthetic title"]
    )
    checkLogRedaction(
        "T44 unquoted body redacted up to separator",
        "body=Synthetic message; id=42",
        forbidden: ["Synthetic message"],
        required: ["<redacted>", "id=42"]
    )
    checkLogRedaction(
        "T44 JSON title and text redacted",
        "{\"id\":\"safe-1\",\"title\":\"Synthetic title\",\"text\":\"Synthetic body\"}",
        forbidden: ["Synthetic title", "Synthetic body"],
        required: ["<redacted>", "safe-1"]
    )
    checkLogRedaction(
        "T44 posting notification phrase redacted",
        "[Telephony] Posting notification: Synthetic caller title — id-42",
        forbidden: ["Synthetic caller title"]
    )

    checkLogRedaction(
        "T44 SMS camelCase body redacted",
        "smsBody=Synthetic sms content",
        forbidden: ["Synthetic sms content"]
    )
    checkLogRedaction(
        "T44 SMS body phrase redacted",
        "SMS body: Synthetic sms content",
        forbidden: ["Synthetic sms content"]
    )
    checkLogRedaction(
        "T44 SMS snake case body redacted",
        "sms_body=\"Synthetic sms content\"",
        forbidden: ["Synthetic sms content"]
    )

    checkLogRedaction(
        "T44 clipboard key redacted",
        "clipboard=Synthetic clipboard secret",
        forbidden: ["Synthetic clipboard secret"]
    )
    checkLogRedaction(
        "T44 clipboard text redacted",
        "clipboardText=\"Synthetic clipboard secret\"",
        forbidden: ["Synthetic clipboard secret"]
    )
    checkLogRedaction(
        "T44 clipboard content phrase redacted",
        "clipboard_content: Synthetic clipboard secret",
        forbidden: ["Synthetic clipboard secret"]
    )

    checkLogRedaction(
        "T44 contact name redacted",
        "contactName=Synthetic Person",
        forbidden: ["Synthetic Person"]
    )
    checkLogRedaction(
        "T44 name key redacted",
        "name=Synthetic Person",
        forbidden: ["Synthetic Person"]
    )
    checkLogRedaction(
        "T44 contact phone key redacted",
        "phone=+15550101234",
        forbidden: ["15550101234"]
    )
    checkLogRedaction(
        "T44 phoneNumber key redacted",
        "phoneNumber=555-010-1234",
        forbidden: ["555-010-1234"]
    )
    checkLogRedaction(
        "T44 address key redacted",
        "address=123 Synthetic Street",
        forbidden: ["Synthetic Street"]
    )
    checkLogRedaction(
        "T44 email address in free text redacted",
        "Reach synthetic.person@example.test for details",
        forbidden: ["synthetic.person@example.test"],
        required: ["<redacted-email>"]
    )
    checkLogRedaction(
        "T44 international phone in free text redacted",
        "Call +34 600 123 456 now",
        forbidden: ["600 123 456"],
        required: ["<redacted-phone>"]
    )
    checkLogRedaction(
        "T44 local phone in free text redacted",
        "Call 555-010-1234 now",
        forbidden: ["555-010-1234"],
        required: ["<redacted-phone>"]
    )

    checkLogRedaction("T44 password key redacted", "password=SyntheticPass123", forbidden: ["SyntheticPass123"])
    checkLogRedaction("T44 token key redacted", "token=abc123synthetic", forbidden: ["abc123synthetic"])
    checkLogRedaction("T44 secret key redacted", "secret: SyntheticSecret", forbidden: ["SyntheticSecret"])
    checkLogRedaction(
        "T44 authorization bearer redacted",
        "Authorization: Bearer SyntheticBearerToken123456",
        forbidden: ["SyntheticBearerToken123456"]
    )
    checkLogRedaction(
        "T44 GitHub token in free text redacted",
        "leaked ghp_SyntheticToken0123456789abcdef",
        forbidden: ["ghp_SyntheticToken0123456789abcdef"]
    )
    checkLogRedaction(
        "T44 JWT in free text redacted",
        "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SyntheticSignature123456",
        forbidden: ["SyntheticSignature123456", "eyJhbGciOiJIUzI1NiJ9"]
    )
    checkLogRedaction(
        "T44 generic mixed token redacted",
        "unexpected A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6 value",
        forbidden: ["A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6"]
    )
    checkLogRedaction(
        "T44 private key block redacted",
        "-----BEGIN PRIVATE KEY-----\nSyntheticPrivateKeyMaterial\n-----END PRIVATE KEY-----",
        forbidden: ["SyntheticPrivateKeyMaterial", "BEGIN PRIVATE KEY"],
        required: ["<redacted-private-key>"]
    )
    checkLogRedaction(
        "T44 certificate block redacted",
        "-----BEGIN CERTIFICATE-----\nSyntheticCertificateMaterial\n-----END CERTIFICATE-----",
        forbidden: ["SyntheticCertificateMaterial", "BEGIN CERTIFICATE"],
        required: ["<redacted-certificate>"]
    )
    checkLogRedaction(
        "T44 payload key redacted",
        "payload=Synthetic raw payload",
        forbidden: ["Synthetic raw payload"]
    )
    checkLogRedaction(
        "T44 vCard block redacted",
        "BEGIN:VCARD\nVERSION:3.0\nFN:Synthetic Person\nTEL:+15550101234\nEMAIL:synthetic.person@example.test\nEND:VCARD",
        forbidden: ["Synthetic Person", "15550101234", "synthetic.person@example.test"],
        required: ["<redacted-vcard>"]
    )

    let sensitiveKeys = [
        "body", "text", "title", "content", "password", "token", "code", "otp",
        "phone", "address", "vcard", "notificationTitle", "smsBody",
        "clipboardText", "contactName", "phoneNumber", "privateKey",
        "certificateData", "accessToken"
    ]
    check(
        "T44 sensitive key matcher recognizes sensitive keys",
        sensitiveKeys.allSatisfy { LogRedactor.isSensitiveKey($0) }
    )
    let benignKeys = [
        "contentBytes", "bodyBytes", "payloadSize", "deviceId", "packetType",
        "bytes", "count", "appName", "fileName", "packageName", "deviceName", "id"
    ]
    check(
        "T44 sensitive key matcher preserves benign keys",
        benignKeys.allSatisfy { !LogRedactor.isSensitiveKey($0) }
    )

    let benignLogLines = [
        "[Packet] kdeconnect.notification from com.example.app id=abc123 isCancel=false",
        "[Packet] Rejected oversized packet: 131073 bytes",
        "[Link] Finalized connection to Pixel 8 (01234567-89ab-cdef-0123-456789abcdef)",
        "[Transfer] Sent file report.pdf (2048 bytes) progress=100%",
        "[Update] Update available: 4.0.0",
        "HTTP status=500 server error",
        "[Pairing] Received pair=true from Pixel 8 (isPaired=false, pending=true)",
        "[Notification] contentBytes=512 payloadSize=128 packetType=kdeconnect.notification deviceId=abc123"
    ]
    for (index, line) in benignLogLines.enumerated() {
        checkEqual("T44 benign log preserved #\(index)", LogRedactor.redact(line), line)
    }

    let once = LogRedactor.redact(
        "otp=123456 password=SyntheticPass123 body=Synthetic body; id=42"
    )
    let twice = LogRedactor.redact(once)
    checkEqual("T44 redaction is idempotent", twice, once)

    let longLine = String(repeating: "a", count: LogRedactor.maxMessageBytes + 256)
    let bounded = LogRedactor.redact(longLine)
    check("T44 long log line is bounded", bounded.utf8.count <= LogRedactor.maxMessageBytes)
    check("T44 truncated log line is flagged", bounded.contains("<truncated>"))
    let multiline = LogRedactor.redact("first line\nsecond line")
    check("T44 line breaks are escaped", !multiline.contains("\n") && multiline.contains("\\n"))
}

// MARK: - T45 (F-01/F-02/QA-F-03): connection admission, pairing binding and port parsing

private func testConnectionAdmissionAndPairingBinding() {
    print("\nT45 — connection admission gate, pairing certificate binding and discovery port (F-01/F-02/QA-F-03)")

    let pinnedCert = Data([0x30, 0x82, 0x01, 0x02])
    let attackerCert = Data([0x30, 0x82, 0x09, 0x09])

    checkEqual(
        "T45 paired pinned certificate authorizes paired session",
        ConnectionAdmissionPolicy.decision(
            peerCertificate: pinnedCert,
            deviceId: "phone",
            localDeviceId: "mac",
            isPaired: true,
            storedCertificate: pinnedCert
        ),
        .authorizedPaired(deviceId: "phone")
    )
    checkEqual(
        "T45 paired mismatched certificate is rejected",
        ConnectionAdmissionPolicy.decision(
            peerCertificate: attackerCert,
            deviceId: "phone",
            localDeviceId: "mac",
            isPaired: true,
            storedCertificate: pinnedCert
        ),
        .rejected(.certificateMismatch)
    )
    checkEqual(
        "T45 paired missing stored certificate is rejected",
        ConnectionAdmissionPolicy.decision(
            peerCertificate: attackerCert,
            deviceId: "phone",
            localDeviceId: "mac",
            isPaired: true,
            storedCertificate: nil
        ),
        .rejected(.missingStoredCertificate)
    )
    checkEqual(
        "T45 missing peer certificate is rejected",
        ConnectionAdmissionPolicy.decision(
            peerCertificate: nil,
            deviceId: "phone",
            localDeviceId: "mac",
            isPaired: false,
            storedCertificate: nil
        ),
        .rejected(.missingPeerCertificate)
    )
    checkEqual(
        "T45 self identity is rejected",
        ConnectionAdmissionPolicy.decision(
            peerCertificate: pinnedCert,
            deviceId: "mac",
            localDeviceId: "mac",
            isPaired: false,
            storedCertificate: nil
        ),
        .rejected(.selfIdentity)
    )
    checkEqual(
        "T45 unpaired peer with certificate is authorized for pairing flow only",
        ConnectionAdmissionPolicy.decision(
            peerCertificate: pinnedCert,
            deviceId: "phone",
            localDeviceId: "mac",
            isPaired: false,
            storedCertificate: nil
        ),
        .authorizedUnpaired(deviceId: "phone")
    )
    checkEqual(
        "T45 missing identity awaits TLS identity",
        ConnectionAdmissionPolicy.decision(
            peerCertificate: pinnedCert,
            deviceId: nil,
            localDeviceId: "mac",
            isPaired: false,
            storedCertificate: nil
        ),
        .awaitIdentity
    )

    // Bounded hold queue: non-identity packets are held while auth is pending.
    var gate = ConnectionAdmissionGate<String>()
    checkEqual("T45 gate starts pending", gate.state, .pending)
    checkEqual("T45 pending non-identity packet is held", gate.admitNonIdentity("share"), .hold)
    checkEqual("T45 held packet count", gate.heldPackets.count, 1)
    let flushed = gate.authorize(.authorizedPaired(deviceId: "phone"))
    checkEqual("T45 authorization flushes held packets", flushed, ["share"])
    checkEqual("T45 authorized gate delivers packets", gate.admitNonIdentity("ping"), .deliver)
    checkEqual("T45 paired trust state", gate.state, .authorizedPaired(deviceId: "phone"))

    var rejectingGate = ConnectionAdmissionGate<String>()
    _ = rejectingGate.admitNonIdentity("stale")
    rejectingGate.reject(.certificateMismatch)
    checkEqual("T45 rejected gate drops packets", rejectingGate.admitNonIdentity("share"), .dropRejected)
    check("T45 rejected gate clears held packets", rejectingGate.heldPackets.isEmpty)
    checkEqual("T45 rejected state cannot be overwritten by authorization", rejectingGate.authorize(.authorizedPaired(deviceId: "phone")), [])
    checkEqual("T45 rejected state remains rejected", rejectingGate.state, .rejected(.certificateMismatch))

    var overflowGate = ConnectionAdmissionGate<Int>()
    var overflowHit = false
    for i in 0..<ConnectionAdmissionGate<Int>.maxHeldPackets {
        if overflowGate.admitNonIdentity(i) != .hold { overflowHit = true }
    }
    check("T45 packets up to capacity are held", !overflowHit)
    checkEqual(
        "T45 packet beyond capacity overflows",
        overflowGate.admitNonIdentity(999),
        .dropOverflow
    )

    var upgradeGate = ConnectionAdmissionGate<String>()
    _ = upgradeGate.admitNonIdentity("early")
    let unpairedFlushed = upgradeGate.authorize(.authorizedUnpaired(deviceId: "phone"))
    checkEqual("T45 unpaired authorization flushes held packets", unpairedFlushed, ["early"])
    checkEqual("T45 unpaired state", upgradeGate.state, .authorizedUnpaired(deviceId: "phone"))
    _ = upgradeGate.authorize(.authorizedPaired(deviceId: "other"))
    checkEqual("T45 other-device upgrade is ignored", upgradeGate.state, .authorizedUnpaired(deviceId: "phone"))
    let pairedFlushed = upgradeGate.authorize(.authorizedPaired(deviceId: "phone"))
    check("T45 same-device upgrade emits no old packets", pairedFlushed.isEmpty)
    checkEqual("T45 upgrade to paired trust", upgradeGate.state, .authorizedPaired(deviceId: "phone"))
    _ = upgradeGate.authorize(.authorizedUnpaired(deviceId: "phone"))
    checkEqual("T45 downgrade is ignored", upgradeGate.state, .authorizedPaired(deviceId: "phone"))

    // Packet dispatch policy: verified current paired connection required.
    checkEqual(
        "T45 packet before TLS is dropped",
        ConnectionAdmissionPolicy.packetDecision(
            packetType: "kdeconnect.share.request",
            connectionState: .authorizedPaired(deviceId: "phone"),
            connectionDeviceId: "phone",
            connectionIsCurrent: true,
            tlsEstablished: false,
            deviceIsPaired: true
        ),
        .dropNotTLS
    )
    checkEqual(
        "T45 stale connection is dropped",
        ConnectionAdmissionPolicy.packetDecision(
            packetType: "kdeconnect.share.request",
            connectionState: .authorizedPaired(deviceId: "phone"),
            connectionDeviceId: "phone",
            connectionIsCurrent: false,
            tlsEstablished: true,
            deviceIsPaired: true
        ),
        .dropStaleConnection
    )
    checkEqual(
        "T45 pending connection cannot deliver plugin packets",
        ConnectionAdmissionPolicy.packetDecision(
            packetType: "kdeconnect.share.request",
            connectionState: .pending,
            connectionDeviceId: "phone",
            connectionIsCurrent: true,
            tlsEstablished: true,
            deviceIsPaired: true
        ),
        .dropNotAuthorized
    )
    checkEqual(
        "T45 unpaired-authorized connection cannot deliver packets to paired device",
        ConnectionAdmissionPolicy.packetDecision(
            packetType: "kdeconnect.share.request",
            connectionState: .authorizedUnpaired(deviceId: "phone"),
            connectionDeviceId: "phone",
            connectionIsCurrent: true,
            tlsEstablished: true,
            deviceIsPaired: true
        ),
        .dropNotAuthorized
    )
    checkEqual(
        "T45 unpaired-authorized connection cannot send pair=false for paired device",
        ConnectionAdmissionPolicy.packetDecision(
            packetType: "kdeconnect.pair",
            connectionState: .authorizedUnpaired(deviceId: "phone"),
            connectionDeviceId: "phone",
            connectionIsCurrent: true,
            tlsEstablished: true,
            deviceIsPaired: true
        ),
        .dropNotAuthorized
    )
    checkEqual(
        "T45 authorization for another device cannot deliver packets",
        ConnectionAdmissionPolicy.packetDecision(
            packetType: "kdeconnect.share.request",
            connectionState: .authorizedPaired(deviceId: "other"),
            connectionDeviceId: "phone",
            connectionIsCurrent: true,
            tlsEstablished: true,
            deviceIsPaired: true
        ),
        .dropNotAuthorized
    )
    checkEqual(
        "T45 pinned current paired connection delivers plugin packets",
        ConnectionAdmissionPolicy.packetDecision(
            packetType: "kdeconnect.share.request",
            connectionState: .authorizedPaired(deviceId: "phone"),
            connectionDeviceId: "phone",
            connectionIsCurrent: true,
            tlsEstablished: true,
            deviceIsPaired: true
        ),
        .deliver
    )
    checkEqual(
        "T45 pinned current paired connection may receive pair=false",
        ConnectionAdmissionPolicy.packetDecision(
            packetType: "kdeconnect.pair",
            connectionState: .authorizedPaired(deviceId: "phone"),
            connectionDeviceId: "phone",
            connectionIsCurrent: true,
            tlsEstablished: true,
            deviceIsPaired: true
        ),
        .deliver
    )
    checkEqual(
        "T45 unpaired device may complete pairing flow",
        ConnectionAdmissionPolicy.packetDecision(
            packetType: "kdeconnect.pair",
            connectionState: .authorizedUnpaired(deviceId: "phone"),
            connectionDeviceId: "phone",
            connectionIsCurrent: true,
            tlsEstablished: true,
            deviceIsPaired: false
        ),
        .deliver
    )
    checkEqual(
        "T45 unpaired device cannot send plugin packets",
        ConnectionAdmissionPolicy.packetDecision(
            packetType: "kdeconnect.notification",
            connectionState: .authorizedUnpaired(deviceId: "phone"),
            connectionDeviceId: "phone",
            connectionIsCurrent: true,
            tlsEstablished: true,
            deviceIsPaired: false
        ),
        .dropUnpairedPacket
    )

    // Pairing confirmation certificate binding (dialog and outgoing request).
    check("T45 certificate binding matches exact DER", PairingCertificatePolicy.matches(confirmed: pinnedCert, active: pinnedCert))
    check("T45 certificate binding rejects changed DER", !PairingCertificatePolicy.matches(confirmed: pinnedCert, active: attackerCert))
    check("T45 certificate binding rejects missing DER", !PairingCertificatePolicy.matches(confirmed: pinnedCert, active: nil))
    check("T45 certificate binding rejects empty DER", !PairingCertificatePolicy.matches(confirmed: Data([0x01]), active: Data([0x01])))

    let now = Date(timeIntervalSince1970: 1_800_000_500)
    var pairing = PairingState()
    let request = pairing.beginOutgoingRequest(
        deviceId: "phone",
        now: now,
        timestamp: 1_800_000_500,
        confirmedCertificate: pinnedCert
    )
    checkEqual(
        "T45 outgoing acceptance matches timestamp and captured cert",
        pairing.evaluateOutgoingAcceptance(
            deviceId: "phone",
            remoteTimestamp: request.timestamp,
            activeCertificate: pinnedCert
        ),
        .accept(timestamp: request.timestamp)
    )
    checkEqual(
        "T45 outgoing acceptance rejects different cert",
        pairing.evaluateOutgoingAcceptance(
            deviceId: "phone",
            remoteTimestamp: request.timestamp,
            activeCertificate: attackerCert
        ),
        .rejectCertificateMismatch
    )
    checkEqual(
        "T45 outgoing acceptance rejects missing cert",
        pairing.evaluateOutgoingAcceptance(
            deviceId: "phone",
            remoteTimestamp: request.timestamp,
            activeCertificate: nil
        ),
        .rejectCertificateMismatch
    )
    check(
        "T45 outgoing certificate can be recorded for re-send",
        pairing.recordOutgoingCertificate(deviceId: "phone", certificate: attackerCert)
    )
    checkEqual(
        "T45 updated outgoing cert is required on acceptance",
        pairing.evaluateOutgoingAcceptance(
            deviceId: "phone",
            remoteTimestamp: request.timestamp,
            activeCertificate: pinnedCert
        ),
        .rejectCertificateMismatch
    )
    checkEqual(
        "T45 updated outgoing cert acceptance succeeds",
        pairing.evaluateOutgoingAcceptance(
            deviceId: "phone",
            remoteTimestamp: request.timestamp,
            activeCertificate: attackerCert
        ),
        .accept(timestamp: request.timestamp)
    )
    var noCertPairing = PairingState()
    let noCertRequest = noCertPairing.beginOutgoingRequest(deviceId: "phone", now: now, timestamp: 1_800_000_600)
    checkEqual(
        "T45 outgoing request without captured cert rejects acceptance",
        noCertPairing.evaluateOutgoingAcceptance(
            deviceId: "phone",
            remoteTimestamp: noCertRequest.timestamp,
            activeCertificate: pinnedCert
        ),
        .rejectCertificateMismatch
    )

    // Discovery tcpPort parsing from AnyCodable-shaped values.
    checkEqual("T45 tcpPort Int64 parsed", IdentityFieldParser.parsePort(Int64(1717)), 1717)
    checkEqual("T45 tcpPort Int parsed", IdentityFieldParser.parsePort(1718), 1718)
    checkEqual("T45 tcpPort Double parsed", IdentityFieldParser.parsePort(Double(1719)), 1719)
    checkEqual("T45 tcpPort String parsed", IdentityFieldParser.parsePort(" 1720 "), 1720)
    checkEqual("T45 tcpPort UInt16 parsed", IdentityFieldParser.parsePort(UInt16(1721)), 1721)
    check("T45 non-integral Double rejected", IdentityFieldParser.parsePort(1719.5) == nil)
    check("T45 bool port rejected", IdentityFieldParser.parsePort(true) == nil)
    check("T45 negative port rejected", IdentityFieldParser.parsePort(Int64(-1)) == nil)
    check("T45 non-numeric string rejected", IdentityFieldParser.parsePort("abc") == nil)
    check("T45 oversized port rejected", IdentityFieldParser.parsePort(Int64(70_000)) == nil)
    check("T45 nil port rejected", IdentityFieldParser.parsePort(nil) == nil)
}

// MARK: - T46 (QA-F-07): SMS attachment matcher rejects ambiguous/mismatched metadata

private func testSMSAttachmentMatching() {
    print("\nT46 — SMS attachment request matching (QA-F-07)")
    let base = Date(timeIntervalSince1970: 1_700_000_000)
    let pending = [
        SMSPendingAttachmentMatch(index: 0, threadId: 1, messageId: 10, attachmentId: "a", partId: 100, uniqueIdentifier: "a.jpg", createdAt: base, attachmentNames: ["a.jpg", "a"]),
        SMSPendingAttachmentMatch(index: 1, threadId: 1, messageId: 11, attachmentId: "b", partId: 101, uniqueIdentifier: "b.jpg", createdAt: base.addingTimeInterval(1), attachmentNames: ["b.jpg", "b"]),
        SMSPendingAttachmentMatch(index: 2, threadId: 2, messageId: 12, attachmentId: "c", partId: 102, uniqueIdentifier: "c.jpg", createdAt: base.addingTimeInterval(2), attachmentNames: ["c.jpg", "c"])
    ]
    checkEqual(
        "T46 exact part+unique matches",
        SMSAttachmentRequestMatcher.match(pending: pending, partId: 100, uniqueIdentifier: "a.jpg", threadId: nil, filename: "a.jpg"),
        0
    )
    checkEqual(
        "T46 exact part matches",
        SMSAttachmentRequestMatcher.match(pending: pending, partId: 101, uniqueIdentifier: nil, threadId: nil, filename: nil),
        1
    )
    checkEqual(
        "T46 exact unique identifier matches",
        SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: "c.jpg", threadId: nil, filename: nil),
        2
    )
    checkEqual(
        "T46 unique thread matches",
        SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: nil, threadId: 2, filename: nil),
        2
    )
    checkEqual(
        "T46 ambiguous thread narrowed by filename",
        SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: nil, threadId: 1, filename: "b.jpg"),
        1
    )
    check(
        "T46 ambiguous thread without filename is rejected",
        SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: nil, threadId: 1, filename: nil) == nil
    )
    check(
        "T46 metadata missing on multiple pending is rejected (no oldest fallback)",
        SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: nil, threadId: nil, filename: nil) == nil
    )
    check(
        "T46 mismatched part id is rejected instead of falling back",
        SMSAttachmentRequestMatcher.match(pending: pending, partId: 999, uniqueIdentifier: nil, threadId: nil, filename: nil) == nil
    )
    check(
        "T46 conflicting part and unique identifiers are rejected",
        SMSAttachmentRequestMatcher.match(pending: pending, partId: 100, uniqueIdentifier: "b.jpg", threadId: nil, filename: "a.jpg") == nil
    )
    check(
        "T46 conflicting thread id is rejected",
        SMSAttachmentRequestMatcher.match(pending: pending, partId: 100, uniqueIdentifier: nil, threadId: 2, filename: nil) == nil
    )
    check(
        "T46 unknown filename is rejected",
        SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: nil, threadId: 1, filename: "unknown.jpg") == nil
    )
    checkEqual(
        "T46 exact filename match resolves single pending",
        SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: nil, threadId: nil, filename: "a.jpg"),
        0
    )
    checkEqual(
        "T46 legacy single pending without metadata still matches",
        SMSAttachmentRequestMatcher.match(pending: [pending[0]], partId: nil, uniqueIdentifier: nil, threadId: nil, filename: nil),
        0
    )
    check(
        "T46 no pending requests returns nil",
        SMSAttachmentRequestMatcher.match(pending: [], partId: 1, uniqueIdentifier: nil, threadId: nil, filename: "a.jpg") == nil
    )
}

// MARK: - T47: language resolution, fallback and display names

private func testLocalizationResolutionAndDisplayNames() {
    print("\nT47 — localization resolution and fallback")
    checkEqual("T47 language code pt-BR", AppLanguage.languageCode(from: "pt-BR"), "pt")
    checkEqual("T47 language code zh-Hans-CN", AppLanguage.languageCode(from: "zh-Hans-CN"), "zh")
    checkEqual("T47 language code es_419", AppLanguage.languageCode(from: "es_419"), "es")
    checkEqual("T47 language code trimmed uppercase", AppLanguage.languageCode(from: "  FR-ca "), "fr")
    checkEqual("T47 language code empty", AppLanguage.languageCode(from: "   "), "")

    let mappings: [(String, AppLanguage)] = [
        ("es-ES", .es), ("es-MX", .es),
        ("en-US", .en), ("en-GB", .en),
        ("fr-FR", .fr), ("de-DE", .de),
        ("pt-BR", .pt), ("pt-PT", .pt),
        ("it-IT", .it), ("ja-JP", .ja),
        ("zh-Hans-CN", .zhHans), ("zh-Hant-TW", .zhHans), ("zh_CN", .zhHans),
        ("PT-br", .pt)
    ]
    for (identifier, expected) in mappings {
        checkEqual("T47 resolve \(identifier)", AppLanguage.resolvedSystemLanguage(preferredLanguages: [identifier]), expected)
    }
    checkEqual("T47 empty preferences fall back to English", AppLanguage.resolvedSystemLanguage(preferredLanguages: []), .en)
    checkEqual("T47 unsupported language falls back to English", AppLanguage.resolvedSystemLanguage(preferredLanguages: ["ru-RU", "uk-UA"]), .en)
    checkEqual("T47 first supported preferred language wins", AppLanguage.resolvedSystemLanguage(preferredLanguages: ["ru-RU", "es-ES", "en-US"]), .es)
    checkEqual("T47 later supported language used after unsupported", AppLanguage.resolvedSystemLanguage(preferredLanguages: ["nl-NL", "fr-CA", "de-DE"]), .fr)

    checkEqual("T47 system selection uses preferred language", AppLanguage.effectiveLanguage(selection: .system, preferredLanguages: ["es-MX"]), .es)
    checkEqual("T47 explicit selection overrides system", AppLanguage.effectiveLanguage(selection: .ja, preferredLanguages: ["es-MX"]), .ja)
    checkEqual("T47 system selection fallback is deterministic", AppLanguage.effectiveLanguage(selection: .system, preferredLanguages: ["ru-RU"]), .en)

    checkEqual("T47 nil selection defaults to system", AppLanguage.normalizedSelection(nil), .system)
    checkEqual("T47 empty selection defaults to system", AppLanguage.normalizedSelection(" "), .system)
    checkEqual("T47 unknown persisted selection defaults to system", AppLanguage.normalizedSelection("klingon"), .system)
    checkEqual("T47 system persisted selection normalized", AppLanguage.normalizedSelection("SYSTEM"), .system)
    checkEqual("T47 language persisted selection normalized", AppLanguage.normalizedSelection("FR"), .fr)
    checkEqual("T47 zh-Hans persisted selection normalized", AppLanguage.normalizedSelection("zh-hans"), .zhHans)

    checkEqual("T47 nine picker options count (system + 8)", AppLanguage.allCases.count, 9)
    checkEqual("T47 picker starts with system", AppLanguage.allCases.first, .system)
    checkEqual("T47 concrete language order", AppLanguage.concreteLanguages, [.es, .en, .fr, .de, .pt, .it, .ja, .zhHans])
    checkEqual("T47 native names", AppLanguage.concreteLanguages.map { $0.displayName(in: .en) }, ["Español", "English", "Français", "Deutsch", "Português", "Italiano", "日本語", "简体中文"])
    checkEqual("T47 system label English", AppLanguage.systemDisplayName(in: .en), "System")
    checkEqual("T47 system label Spanish", AppLanguage.systemDisplayName(in: .es), "Sistema")
    checkEqual("T47 system label French", AppLanguage.systemDisplayName(in: .fr), "Système")
    checkEqual("T47 system label Japanese", AppLanguage.systemDisplayName(in: .ja), "システム")
    checkEqual("T47 system label Chinese", AppLanguage.systemDisplayName(in: .zhHans), "系统")
    checkEqual("T47 picker label Spanish", AppLanguage.languageLabel(in: .es), "Idioma")
    checkEqual("T47 picker label German", AppLanguage.languageLabel(in: .de), "Sprache")
    checkEqual("T47 picker label Chinese", AppLanguage.languageLabel(in: .zhHans), "语言")
    check("T47 every concrete language has labels", AppLanguage.concreteLanguages.allSatisfy { !$0.displayName(in: .en).isEmpty && !AppLanguage.systemDisplayName(in: $0).isEmpty && !AppLanguage.languageLabel(in: $0).isEmpty })
}

// MARK: - T50: remote capability parsing and plugin compatibility matrix

private func testRemoteCapabilitiesAndCompatibility() {
    print("\nT50 — remote capability parsing and plugin compatibility")

    let unknown = RemoteCapabilities.parse(identityBody: [:])
    checkEqual("T50 identity without capability fields is unknown", unknown, .unknown)
    check("T50 unknown remote capabilities treat every plugin as supported",
          PluginCompatibility.isSupported(pluginId: "inputsharing", remote: unknown))

    let parsed = RemoteCapabilities.parse(identityBody: [
        "incomingCapabilities": ["kdeconnect.ping", "kdeconnect.runcommand", "kdeconnect.runcommand.output", "  ", 5, NSNull()],
        "outgoingCapabilities": ["kdeconnect.ping", "kdeconnect.runcommand.request", "kdeconnect.runcommand.request"],
        "deviceId": "peer"
    ])
    checkEqual("T50 incoming capabilities parse strings and ignore malformed entries", parsed.incoming, Set(["kdeconnect.ping", "kdeconnect.runcommand", "kdeconnect.runcommand.output"]))
    checkEqual("T50 outgoing capabilities parse and deduplicate", parsed.outgoing, Set(["kdeconnect.ping", "kdeconnect.runcommand.request"]))
    check("T50 identity with capability arrays is known", parsed.known)
    checkEqual("T50 malformed capability values produce empty known sets",
               RemoteCapabilities.parse(identityBody: ["incomingCapabilities": 42, "outgoingCapabilities": [true]]),
               RemoteCapabilities(incoming: [], outgoing: [], known: true))

    // Realistic KDE Connect Android 1.34+ capability sets (no shareinputdevices plugin).
    let androidIncoming: Set<String> = [
        "kdeconnect.pair", "kdeconnect.ping", "kdeconnect.battery.request",
        "kdeconnect.notification", "kdeconnect.notification.request",
        "kdeconnect.clipboard", "kdeconnect.clipboard.connect", "kdeconnect.clipboard.file",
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
    ]
    let androidOutgoing: Set<String> = [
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
    ]
    let android = RemoteCapabilities(incoming: androidIncoming, outgoing: androidOutgoing, known: true)
    check("T50 Android-like inputsharing is unsupported", !PluginCompatibility.isSupported(pluginId: "inputsharing", remote: android))
    for id in ["presenter", "mousepad", "remotekeyboard", "digitizer", "runcommand",
               "mpriscontrol", "mprisremote", "systemvolume", "notification", "clipboard",
               "sms", "contacts", "ping", "findmyphone", "share", "lockdevice", "battery"] {
        check("T50 Android-like \(id) is supported", PluginCompatibility.isSupported(pluginId: id, remote: android))
    }
    check("T50 Android notification receive supports sendnotifications",
          PluginCompatibility.isSupported(pluginId: "sendnotifications", remote: android))
    check("T50 absent remote incoming notification grays out sendnotifications",
          !PluginCompatibility.isSupported(
            pluginId: "sendnotifications",
            remote: RemoteCapabilities(incoming: ["kdeconnect.ping"], outgoing: ["kdeconnect.notification"], known: true)
          ))
    check("T50 sendnotifications only checks remote incoming notification",
          PluginCompatibility.isSupported(
            pluginId: "sendnotifications",
            remote: RemoteCapabilities(incoming: ["kdeconnect.notification"], outgoing: [], known: true)
          ))
    check("T50 mousepad outgoing-only plugin requires remote outgoing match",
          !PluginCompatibility.isSupported(
            pluginId: "mousepad",
            remote: RemoteCapabilities(incoming: ["kdeconnect.mousepad.request"], outgoing: [], known: true)
          ))
    check("T50 presenter requires remote outgoing presenter",
          !PluginCompatibility.isSupported(
            pluginId: "presenter",
            remote: RemoteCapabilities(incoming: ["kdeconnect.presenter"], outgoing: [], known: true)
          ))
    check("T50 remotesystemvolume delegates to systemvolume when supported",
          PluginCompatibility.isSupported(pluginId: "remotesystemvolume", remote: android))
    check("T50 remotesystemvolume delegates to systemvolume when unsupported",
          !PluginCompatibility.isSupported(
            pluginId: "remotesystemvolume",
            remote: RemoteCapabilities(incoming: ["kdeconnect.ping"], outgoing: ["kdeconnect.ping"], known: true)
          ))
    check("T50 screensaver-inhibit local-only is always supported",
          PluginCompatibility.isSupported(
            pluginId: "screensaver-inhibit",
            remote: RemoteCapabilities(incoming: [], outgoing: [], known: true)
          ))
    check("T50 inputsharing supported by desktop shareinputdevices either direction",
          PluginCompatibility.isSupported(
            pluginId: "inputsharing",
            remote: RemoteCapabilities(incoming: ["kdeconnect.shareinputdevices"], outgoing: [], known: true)
          )
            && PluginCompatibility.isSupported(
                pluginId: "inputsharing",
                remote: RemoteCapabilities(incoming: [], outgoing: ["kdeconnect.shareinputdevices.request"], known: true)
            ))
    check("T50 inputsharing not inferred from mousepad.request overlap",
          !PluginCompatibility.isSupported(
            pluginId: "inputsharing",
            remote: RemoteCapabilities(
                incoming: ["kdeconnect.mousepad.request"],
                outgoing: ["kdeconnect.mousepad.request"],
                known: true
            )
          ))
    check("T50 empty known remote capabilities gray out capability plugins",
          !PluginCompatibility.isSupported(
            pluginId: "ping",
            remote: RemoteCapabilities(incoming: [], outgoing: [], known: true)
          ))
    check("T50 unknown plugin id is not grayed out",
          PluginCompatibility.isSupported(
            pluginId: "custom-plugin",
            remote: RemoteCapabilities(incoming: [], outgoing: [], known: true)
          ))
    check("T50 unsupported message key is set",
          !PluginCompatibility.unsupportedMessageKey.isEmpty)
}

// MARK: - Run

testStaleAttemptTimeout()
testReconnectBackoff()
testDirectConnectPort()
testKeepAliveProfile()
testDirectConnectStatus()
testConnectionPacket()
testPluginManifests()
testPairingTimestampsAndDialogs()
testPairingAttemptTokens()
testUnpairPolicy()
testConnectionSecurityPolicy()
testPayloadValidation()
testPayloadTransferStateAndIntegrity()
testSMSAttachments()
testSMSDeliveryState()
testSMSIsolationPersistenceAndLegacyCache()
testContactsPhoneMatching()
testContactsSnapshotAndCodec()
testContactsPolicyAndEnrichment()
testConnectivityReport()
testLockDevicePolicy()
testFindDeviceRingState()
testScreensaverAssertionState()
testRunCommandStoreValidationAndPersistence()
testRunCommandProtocolPolicyAndConfirmation()
testRunCommandExecution()
testMediaRemoteController()
testMPRISCodecAndRemoteState()
testCoreAudioAndSystemVolume()
testTelephonyMediaPolicy()
testAccessibilityPermissionPolicy()
testRemoteInputMath()
testMousepadRequestParsing()
testRemoteKeyboardParsing()
testPresenterProtocol()
testRemoteInputActivityState()
testDigitizerProtocol()
testInputCapturePolicyAndEncoding()
testInputSharingProtocolAndPolicy()
testSFTPProtocolAndPolicy()
testSFTPMountCommandAndCleanupState()
testOutgoingNotificationsCodecAndPolicy()
testUpdateChecker()
testLogRedactor()
testConnectionAdmissionAndPairingBinding()
testSMSAttachmentMatching()
testLocalizationResolutionAndDisplayNames()
testPresenterPointerOverlayAndMousepadMapping()
testPreferencesCategories()
testRemoteCapabilitiesAndCompatibility()

print("\n\(checks - failures)/\(checks) checks passed")
if failures > 0 {
    print("RESULT: RED — \(failures) failing check(s)")
    exit(1)
}
print("RESULT: GREEN — all checks passed")
exit(0)
