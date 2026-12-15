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
        let first = state.beginOutgoingRequest(deviceId: "device-a", now: now, timestamp: 1000)
        XCTAssertEqual(first.timestamp, 1000)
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
}
