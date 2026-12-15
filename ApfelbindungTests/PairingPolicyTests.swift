import XCTest

final class PairingPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private var nowSeconds: Int { Int(now.timeIntervalSince1970) }

    func testTimestampFreshnessWindowAndOverflow() {
        let now = 1_700_000_000
        XCTAssertFalse(PairingTimestampPolicy.isFresh(nil, now: now))
        XCTAssertTrue(PairingTimestampPolicy.isFresh(now, now: now))
        XCTAssertTrue(PairingTimestampPolicy.isFresh(now - 1800, now: now))
        XCTAssertTrue(PairingTimestampPolicy.isFresh(now + 1800, now: now))
        XCTAssertFalse(PairingTimestampPolicy.isFresh(now - 1801, now: now))
        XCTAssertFalse(PairingTimestampPolicy.isFresh(now + 1801, now: now))
        XCTAssertFalse(PairingTimestampPolicy.isFresh(Int.min, now: Int.max))
        XCTAssertFalse(PairingTimestampPolicy.isFresh(Int.max, now: Int.min))
        XCTAssertEqual(PairingTimestampPolicy.validityWindowSeconds, 1800)
    }

    func testOutgoingPairingRequestsAcceptanceAndTimeout() {
        var state = PairingState()
        let cert = Data([0x30, 0x82, 0x01, 0x02])
        let first = state.beginOutgoingRequest(
            deviceId: "device-a",
            now: now,
            timestamp: 1000,
            confirmedCertificate: cert
        )
        XCTAssertEqual(first.timestamp, 1000)
        XCTAssertEqual(first.confirmedCertificate, cert)
        XCTAssertTrue(state.hasPendingOutgoing("device-a"))
        XCTAssertEqual(state.pendingRequest(for: "device-a"), first)
        XCTAssertEqual(state.pendingRequest(for: "device-a", token: first.token), first)
        XCTAssertNil(state.pendingRequest(for: "device-a", token: UUID()))
        XCTAssertEqual(state.cachedPairTimestamp(for: "device-a"), 1000)
        XCTAssertEqual(state.pendingOutgoingDeviceIds, ["device-a"])

        let second = state.beginOutgoingRequest(deviceId: "device-a", now: now, timestamp: 1000)
        XCTAssertNotEqual(second.token, first.token)
        XCTAssertEqual(second.timestamp, 1001, "Reused timestamps must advance for a new attempt")
        XCTAssertEqual(state.cachedPairTimestamp(for: "device-a"), 1001)

        state.importConsumedTimestamps(deviceId: "device-a", timestamps: [1002])
        let third = state.beginOutgoingRequest(deviceId: "device-a", now: now, timestamp: 1001)
        XCTAssertEqual(third.timestamp, 1003, "Consumed timestamps must be skipped")

        XCTAssertNil(state.evaluateOutgoingAcceptance(deviceId: "unknown", remoteTimestamp: 1003))
        XCTAssertEqual(
            state.evaluateOutgoingAcceptance(deviceId: "device-a", remoteTimestamp: nil),
            .rejectMissingTimestamp(expected: 1003)
        )
        XCTAssertEqual(
            state.evaluateOutgoingAcceptance(deviceId: "device-a", remoteTimestamp: 999),
            .rejectTimestampMismatch(expected: 1003, received: 999)
        )
        XCTAssertEqual(
            state.evaluateOutgoingAcceptance(deviceId: "device-a", remoteTimestamp: 1003),
            .rejectCertificateMismatch,
            "Acceptance without the captured certificate must fail closed"
        )
        XCTAssertEqual(
            state.evaluateOutgoingAcceptance(
                deviceId: "device-a",
                remoteTimestamp: 1003,
                activeCertificate: Data([0x30, 0x82, 0x09, 0x09])
            ),
            .rejectCertificateMismatch
        )
        state.recordOutgoingCertificate(deviceId: "device-a", certificate: cert)
        XCTAssertEqual(
            state.evaluateOutgoingAcceptance(
                deviceId: "device-a",
                remoteTimestamp: 1003,
                activeCertificate: cert
            ),
            .accept(timestamp: 1003)
        )

        XCTAssertFalse(state.timeoutOutgoingRequest(deviceId: "device-a", token: first.token, now: now))
        XCTAssertTrue(state.hasPendingOutgoing("device-a"))
        XCTAssertTrue(state.timeoutOutgoingRequest(deviceId: "device-a", token: third.token, now: now))
        XCTAssertFalse(state.hasPendingOutgoing("device-a"))
        XCTAssertNil(state.cachedPairTimestamp(for: "device-a"))

        _ = state.beginOutgoingRequest(deviceId: "device-a", now: now, timestamp: 2000)
        state.cancelPairing(deviceId: "device-a")
        XCTAssertFalse(state.hasPendingOutgoing("device-a"))
    }

    func testIncomingRequestReplayProtectionAndDialogState() {
        var state = PairingState()
        let timestamp = nowSeconds

        XCTAssertEqual(
            state.evaluateIncomingRequest(deviceId: "device-a", isPaired: true, remoteTimestamp: timestamp, now: now),
            .confirmAlreadyPaired
        )
        XCTAssertEqual(
            state.evaluateIncomingRequest(deviceId: "device-a", isPaired: false, remoteTimestamp: nil, now: now),
            .rejectMissingTimestamp
        )
        XCTAssertEqual(
            state.evaluateIncomingRequest(deviceId: "device-a", isPaired: false, remoteTimestamp: nowSeconds - 1801, now: now),
            .rejectStaleTimestamp(timestamp: nowSeconds - 1801)
        )

        XCTAssertEqual(
            state.evaluateIncomingRequest(deviceId: "device-a", isPaired: false, remoteTimestamp: timestamp, now: now),
            .presentDialog(timestamp: timestamp)
        )
        XCTAssertTrue(state.isShowingIncomingDialog("device-a"))
        XCTAssertEqual(state.cachedPairTimestamp(for: "device-a"), timestamp)
        XCTAssertEqual(
            state.evaluateIncomingRequest(deviceId: "device-a", isPaired: false, remoteTimestamp: timestamp, now: now),
            .ignoreDuplicateDialog
        )

        // Pending outgoing requests take precedence over incoming dialogs.
        var outgoingState = PairingState()
        _ = outgoingState.beginOutgoingRequest(deviceId: "device-b", now: now, timestamp: timestamp)
        XCTAssertEqual(
            outgoingState.evaluateIncomingRequest(deviceId: "device-b", isPaired: false, remoteTimestamp: timestamp, now: now),
            .ignorePendingOutgoing
        )

        state.finishIncomingDialog(deviceId: "device-a")
        XCTAssertFalse(state.isShowingIncomingDialog("device-a"))
        XCTAssertNil(state.cachedPairTimestamp(for: "device-a"))

        state.markPaired(deviceId: "device-a", timestamp: timestamp, now: now)
        XCTAssertTrue(state.isTimestampConsumed(deviceId: "device-a", timestamp: timestamp))
        XCTAssertEqual(state.evaluateUnpair(deviceId: "device-a", isPaired: true, now: now.addingTimeInterval(1)), .ignoreGracePeriod)

        state.clearForUnpair(deviceId: "device-a")
        XCTAssertTrue(state.isTimestampConsumed(deviceId: "device-a", timestamp: timestamp), "Replay protection survives unpair")
        XCTAssertEqual(
            state.evaluateIncomingRequest(deviceId: "device-a", isPaired: false, remoteTimestamp: timestamp, now: now),
            .rejectReplayedTimestamp(timestamp: timestamp)
        )
        XCTAssertEqual(
            state.evaluateIncomingRequest(deviceId: "device-a", isPaired: false, remoteTimestamp: timestamp + 1, now: now),
            .presentDialog(timestamp: timestamp + 1)
        )
        state.clearPendingPairing(deviceId: "device-a")
        XCTAssertFalse(state.isShowingIncomingDialog("device-a"))

        state.importConsumedTimestamps(deviceId: "device-b", timestamps: [42, 43])
        XCTAssertTrue(state.isTimestampConsumed(deviceId: "device-b", timestamp: 41) == false)
        XCTAssertTrue(state.isTimestampConsumed(deviceId: "device-b", timestamp: 42))
    }

    func testUnpairGracePeriodPendingOutgoingAndPrune() {
        var state = PairingState()
        XCTAssertEqual(state.evaluateUnpair(deviceId: "device-a", isPaired: false, now: now), .ignoreNotPaired)

        let pending = state.beginOutgoingRequest(deviceId: "device-a", now: now, timestamp: 500)
        XCTAssertEqual(state.evaluateUnpair(deviceId: "device-a", isPaired: false, now: now), .keepPendingOutgoing)
        XCTAssertTrue(state.hasPendingOutgoing("device-a"))
        XCTAssertEqual(state.pendingRequest(for: "device-a")?.token, pending.token)

        state.clearForUnpair(deviceId: "device-a")
        state.markPaired(deviceId: "device-b", timestamp: 600, now: now)
        XCTAssertEqual(state.evaluateUnpair(deviceId: "device-b", isPaired: true, now: now.addingTimeInterval(9.99)), .ignoreGracePeriod)
        XCTAssertEqual(state.evaluateUnpair(deviceId: "device-b", isPaired: true, now: now.addingTimeInterval(10)), .unpair)

        state.markPaired(deviceId: "device-c", timestamp: 700, now: now)
        state.pruneRecentlyPaired(now: now.addingTimeInterval(31))
        XCTAssertEqual(state.evaluateUnpair(deviceId: "device-c", isPaired: true, now: now.addingTimeInterval(31)), .unpair)
    }

    func testConnectionSecurityPinningPolicy() {
        let stored = Data([0x30, 0x82, 0x01, 0x02])
        let peer = Data([0x30, 0x82, 0x09, 0x09])

        let unpaired = ConnectionSecurityPolicy.evaluate(isPaired: false, storedCertificate: nil, peerCertificate: nil)
        XCTAssertEqual(unpaired, .allowUnpaired)
        XCTAssertTrue(unpaired.isAllowed)
        XCTAssertFalse(unpaired.authorizesPairedSession)

        let missingStored = ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: nil, peerCertificate: peer)
        XCTAssertEqual(missingStored, .rejectMissingStoredCertificate)
        let tinyStored = ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: Data([0x00]), peerCertificate: peer)
        XCTAssertEqual(tinyStored, .rejectMissingStoredCertificate)
        let emptyStored = ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: Data(), peerCertificate: peer)
        XCTAssertEqual(emptyStored, .rejectMissingStoredCertificate)
        XCTAssertFalse(missingStored.isAllowed)

        let missingPeer = ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: stored, peerCertificate: nil)
        XCTAssertEqual(missingPeer, .rejectMissingPeerCertificate)
        let emptyPeer = ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: stored, peerCertificate: Data())
        XCTAssertEqual(emptyPeer, .rejectMissingPeerCertificate)
        XCTAssertFalse(emptyPeer.isAllowed)

        let mismatch = ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: stored, peerCertificate: peer)
        XCTAssertEqual(mismatch, .rejectCertificateMismatch)
        XCTAssertFalse(mismatch.isAllowed)
        XCTAssertFalse(mismatch.authorizesPairedSession)

        let pinned = ConnectionSecurityPolicy.evaluate(isPaired: true, storedCertificate: stored, peerCertificate: stored)
        XCTAssertEqual(pinned, .allowPairedCertificatePinned)
        XCTAssertTrue(pinned.isAllowed)
        XCTAssertTrue(pinned.authorizesPairedSession)
    }

    func testConnectionAdmissionGateAndPacketPolicy() {
        let pinned = Data([0x30, 0x82, 0x01, 0x02])
        let attacker = Data([0x30, 0x82, 0x09, 0x09])

        XCTAssertEqual(
            ConnectionAdmissionPolicy.decision(
                peerCertificate: pinned,
                deviceId: "phone",
                localDeviceId: "mac",
                isPaired: true,
                storedCertificate: pinned
            ),
            .authorizedPaired(deviceId: "phone")
        )
        XCTAssertEqual(
            ConnectionAdmissionPolicy.decision(
                peerCertificate: attacker,
                deviceId: "phone",
                localDeviceId: "mac",
                isPaired: true,
                storedCertificate: pinned
            ),
            .rejected(.certificateMismatch)
        )
        XCTAssertEqual(
            ConnectionAdmissionPolicy.decision(
                peerCertificate: nil,
                deviceId: "phone",
                localDeviceId: "mac",
                isPaired: false,
                storedCertificate: nil
            ),
            .rejected(.missingPeerCertificate)
        )
        XCTAssertEqual(
            ConnectionAdmissionPolicy.decision(
                peerCertificate: pinned,
                deviceId: "mac",
                localDeviceId: "mac",
                isPaired: false,
                storedCertificate: nil
            ),
            .rejected(.selfIdentity)
        )
        XCTAssertEqual(
            ConnectionAdmissionPolicy.decision(
                peerCertificate: pinned,
                deviceId: "phone",
                localDeviceId: "mac",
                isPaired: false,
                storedCertificate: nil
            ),
            .authorizedUnpaired(deviceId: "phone")
        )
        XCTAssertEqual(
            ConnectionAdmissionPolicy.decision(
                peerCertificate: pinned,
                deviceId: nil,
                localDeviceId: "mac",
                isPaired: false,
                storedCertificate: nil
            ),
            .awaitIdentity
        )

        var gate = ConnectionAdmissionGate<String>()
        XCTAssertEqual(gate.admitNonIdentity("share"), .hold)
        XCTAssertEqual(gate.heldPackets, ["share"])
        XCTAssertEqual(gate.authorize(.authorizedPaired(deviceId: "phone")), ["share"])
        XCTAssertEqual(gate.admitNonIdentity("ping"), .deliver)
        XCTAssertEqual(gate.state, .authorizedPaired(deviceId: "phone"))
        XCTAssertTrue(gate.authorize(.authorizedUnpaired(deviceId: "phone")).isEmpty)
        XCTAssertEqual(gate.state, .authorizedPaired(deviceId: "phone"))

        var rejectedGate = ConnectionAdmissionGate<String>()
        _ = rejectedGate.admitNonIdentity("stale")
        rejectedGate.reject(.certificateMismatch)
        XCTAssertEqual(rejectedGate.admitNonIdentity("share"), .dropRejected)
        XCTAssertTrue(rejectedGate.heldPackets.isEmpty)
        XCTAssertEqual(rejectedGate.authorize(.authorizedPaired(deviceId: "phone")), [])
        XCTAssertEqual(rejectedGate.state, .rejected(.certificateMismatch))

        var overflow = ConnectionAdmissionGate<Int>()
        for i in 0..<ConnectionAdmissionGate<Int>.maxHeldPackets {
            XCTAssertEqual(overflow.admitNonIdentity(i), .hold)
        }
        XCTAssertEqual(overflow.admitNonIdentity(999), .dropOverflow)

        var upgrade = ConnectionAdmissionGate<String>()
        _ = upgrade.admitNonIdentity("early")
        XCTAssertEqual(upgrade.authorize(.authorizedUnpaired(deviceId: "phone")), ["early"])
        XCTAssertEqual(upgrade.state, .authorizedUnpaired(deviceId: "phone"))
        XCTAssertTrue(upgrade.authorize(.authorizedPaired(deviceId: "other")).isEmpty)
        XCTAssertEqual(upgrade.state, .authorizedUnpaired(deviceId: "phone"))
        _ = upgrade.authorize(.authorizedPaired(deviceId: "phone"))
        XCTAssertEqual(upgrade.state, .authorizedPaired(deviceId: "phone"))

        XCTAssertEqual(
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
        XCTAssertEqual(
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
        XCTAssertEqual(
            ConnectionAdmissionPolicy.packetDecision(
                packetType: "kdeconnect.pair",
                connectionState: .authorizedUnpaired(deviceId: "phone"),
                connectionDeviceId: "phone",
                connectionIsCurrent: true,
                tlsEstablished: true,
                deviceIsPaired: true
            ),
            .dropNotAuthorized,
            "Unverified connection must not be able to unpair a paired device"
        )
        XCTAssertEqual(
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
        XCTAssertEqual(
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
        XCTAssertEqual(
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
        XCTAssertEqual(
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

        XCTAssertTrue(PairingCertificatePolicy.matches(confirmed: pinned, active: pinned))
        XCTAssertFalse(PairingCertificatePolicy.matches(confirmed: pinned, active: attacker))
        XCTAssertFalse(PairingCertificatePolicy.matches(confirmed: pinned, active: nil))
        XCTAssertFalse(PairingCertificatePolicy.matches(confirmed: Data([0x01]), active: Data([0x01])))
    }
}
