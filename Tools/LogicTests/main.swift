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
//     Apfelbindung/Core/PluginManifest.swift \
//     Apfelbindung/Core/PairingPolicy.swift \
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
        "clipboard", "findmyphone", "share", "sms"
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
        "kdeconnect.findmyphone.request",
        "kdeconnect.share.request",
        "kdeconnect.sms.messages",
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
        "kdeconnect.findmyphone.request",
        "kdeconnect.share.request",
        "kdeconnect.sms.request",
        "kdeconnect.sms.request_conversations",
        "kdeconnect.sms.request_conversation",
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

    let expectedDefaults: Set<String> = [
        "ping", "battery", "notification", "telephony", "clipboard", "findmyphone", "share"
    ]
    checkEqual("T7 default enabled plugins preserve existing defaults", PluginManifests.defaultEnabledPluginIds, expectedDefaults)
    checkEqual("T7 SMS remains opt-in by default", manifests.first { $0.id == "sms" }?.defaultEnabled, false)

    for manifest in manifests {
        check(
            "T7 \(manifest.id) has display metadata",
            !manifest.displayName.isEmpty && !manifest.description.isEmpty && !manifest.iconName.isEmpty
        )
        check(
            "T7 \(manifest.id) declares at least one capability",
            !manifest.incomingCapabilities.isEmpty || !manifest.outgoingCapabilities.isEmpty
        )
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
    let request = state.beginOutgoingRequest(deviceId: "pending", now: now)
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
        "T8 pending acceptance with matching timestamp is allowed",
        state.evaluateOutgoingAcceptance(deviceId: "pending", remoteTimestamp: request.timestamp),
        .accept(timestamp: request.timestamp)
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

print("\n\(checks - failures)/\(checks) checks passed")
if failures > 0 {
    print("RESULT: RED — \(failures) failing check(s)")
    exit(1)
}
print("RESULT: GREEN — all checks passed")
exit(0)
