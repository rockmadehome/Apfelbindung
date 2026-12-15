import Foundation

/// Pure pairing policy and state machine used by `DeviceManager`.
///
/// Kept free of AppKit/Security so `Tools/LogicTests` can compile and exercise
/// every security decision without an app bundle, UI, or real peer.
enum PairingTimestampPolicy {
    /// v8 pair packets are valid only within ±30 minutes of local time.
    static let validityWindowSeconds: Int = 30 * 60

    static func isFresh(_ timestamp: Int?, now: Int) -> Bool {
        guard let timestamp = timestamp else { return false }
        let (delta, overflow) = now.subtractingReportingOverflow(timestamp)
        guard !overflow else { return false }
        return delta >= -validityWindowSeconds && delta <= validityWindowSeconds
    }
}

struct PairingPendingRequest: Equatable {
    let token: UUID
    let timestamp: Int
    /// DER certificate of the peer captured when our pair request was actually sent.
    /// Acceptance must arrive over a connection presenting this exact certificate.
    let confirmedCertificate: Data?
}

enum PairingOutgoingAcceptance: Equatable {
    case accept(timestamp: Int)
    case rejectMissingTimestamp(expected: Int)
    case rejectTimestampMismatch(expected: Int, received: Int)
    case rejectCertificateMismatch
}

/// Binds a pairing confirmation to the peer certificate shown/sent to the user.
enum PairingCertificatePolicy {
    static func matches(confirmed: Data?, active: Data?) -> Bool {
        guard let confirmed, let active,
              confirmed.count > 1, active.count > 1 else {
            return false
        }
        return confirmed == active
    }
}

enum PairingIncomingDecision: Equatable {
    case confirmAlreadyPaired
    case presentDialog(timestamp: Int)
    case ignoreDuplicateDialog
    case ignorePendingOutgoing
    case rejectMissingTimestamp
    case rejectStaleTimestamp(timestamp: Int)
    case rejectReplayedTimestamp(timestamp: Int)
}

enum PairingUnpairDecision: Equatable {
    case unpair
    case ignoreGracePeriod
    case keepPendingOutgoing
    case ignoreNotPaired
}

/// Certificate pinning decision for an incoming TLS connection.
enum ConnectionSecurityDecision: Equatable {
    case allowUnpaired
    case allowPairedCertificatePinned
    case rejectMissingStoredCertificate
    case rejectMissingPeerCertificate
    case rejectCertificateMismatch

    var isAllowed: Bool {
        switch self {
        case .allowUnpaired, .allowPairedCertificatePinned:
            return true
        case .rejectMissingStoredCertificate, .rejectMissingPeerCertificate, .rejectCertificateMismatch:
            return false
        }
    }

    /// True only when the peer proved possession of the pinned certificate.
    var authorizesPairedSession: Bool {
        self == .allowPairedCertificatePinned
    }
}

enum ConnectionSecurityPolicy {
    /// Decide whether a connection from `peerCertificate` may proceed.
    /// Paired devices must present the exact stored DER certificate; missing or
    /// corrupted stored certificates fail closed. Unpaired devices are allowed
    /// only as unpaired/discovered peers (no plugins, no paired state).
    static func evaluate(
        isPaired: Bool,
        storedCertificate: Data?,
        peerCertificate: Data?
    ) -> ConnectionSecurityDecision {
        guard isPaired else { return .allowUnpaired }
        guard let stored = storedCertificate, stored.count > 1 else {
            return .rejectMissingStoredCertificate
        }
        guard let peer = peerCertificate, !peer.isEmpty else {
            return .rejectMissingPeerCertificate
        }
        return stored == peer ? .allowPairedCertificatePinned : .rejectCertificateMismatch
    }
}

// MARK: - Connection trust boundary (F-01/F-02)

enum PeerAuthorizationRejectReason: Equatable {
    case selfIdentity
    case missingPeerCertificate
    case missingStoredCertificate
    case certificateMismatch
    case identityMismatch

    /// Generic label safe for logs (never certificate bytes or user content).
    var logLabel: String {
        switch self {
        case .selfIdentity: return "self-identity"
        case .missingPeerCertificate: return "missing-peer-certificate"
        case .missingStoredCertificate: return "missing-stored-certificate"
        case .certificateMismatch: return "certificate-mismatch"
        case .identityMismatch: return "identity-mismatch"
        }
    }
}

/// Trust state of a single connection. Only transitions to an authorized state
/// after the TLS peer certificate has been validated against the pin store.
enum PeerAuthorizationState: Equatable {
    case pending
    case authorizedPaired(deviceId: String)
    case authorizedUnpaired(deviceId: String)
    case rejected(PeerAuthorizationRejectReason)

    var isAuthorized: Bool {
        switch self {
        case .authorizedPaired, .authorizedUnpaired: return true
        case .pending, .rejected: return false
        }
    }

    var authorizedDeviceId: String? {
        switch self {
        case .authorizedPaired(let id), .authorizedUnpaired(let id): return id
        case .pending, .rejected: return nil
        }
    }

    var isPairedAuthorized: Bool {
        if case .authorizedPaired = self { return true }
        return false
    }

    /// True when this connection is authorized for `deviceId` (paired or unpaired).
    func authorizes(deviceId: String) -> Bool {
        switch self {
        case .authorizedPaired(let id), .authorizedUnpaired(let id):
            return id == deviceId
        case .pending, .rejected:
            return false
        }
    }

    /// True only when this connection proved possession of the pinned cert for `deviceId`.
    func authorizesPairedSession(deviceId: String) -> Bool {
        if case .authorizedPaired(let id) = self { return id == deviceId }
        return false
    }
}

/// Decision returned by the TLS-handshake/identity certificate verifier.
enum PeerAuthorizationDecision: Equatable {
    case authorizedPaired(deviceId: String)
    case authorizedUnpaired(deviceId: String)
    case awaitIdentity
    case rejected(PeerAuthorizationRejectReason)

    var state: PeerAuthorizationState {
        switch self {
        case .authorizedPaired(let id): return .authorizedPaired(deviceId: id)
        case .authorizedUnpaired(let id): return .authorizedUnpaired(deviceId: id)
        case .awaitIdentity: return .pending
        case .rejected(let reason): return .rejected(reason)
        }
    }
}

enum ConnectionPacketDecision: Equatable {
    case deliver
    case dropNotTLS
    case dropStaleConnection
    case dropNotAuthorized
    case dropUnpairedPacket
}

/// Pure admission policy applied at both the connection boundary and
/// `DeviceManager.handlePacket`. Never relies on pre-TLS/UDP identity.
enum ConnectionAdmissionPolicy {
    /// Evaluate a peer identity/certificate against the pin store.
    /// No device state is mutated here; callers must reject on non-authorized
    /// decisions before touching connections/devices/UserDefaults.
    static func decision(
        peerCertificate: Data?,
        deviceId: String?,
        localDeviceId: String?,
        isPaired: Bool,
        storedCertificate: Data?
    ) -> PeerAuthorizationDecision {
        guard let deviceId, !deviceId.isEmpty else { return .awaitIdentity }
        if let localDeviceId, !localDeviceId.isEmpty, deviceId == localDeviceId {
            return .rejected(.selfIdentity)
        }
        guard let peer = peerCertificate, !peer.isEmpty else {
            return .rejected(.missingPeerCertificate)
        }
        if isPaired {
            switch ConnectionSecurityPolicy.evaluate(
                isPaired: true,
                storedCertificate: storedCertificate,
                peerCertificate: peer
            ) {
            case .allowPairedCertificatePinned:
                return .authorizedPaired(deviceId: deviceId)
            case .rejectMissingStoredCertificate:
                return .rejected(.missingStoredCertificate)
            case .rejectCertificateMismatch:
                return .rejected(.certificateMismatch)
            case .rejectMissingPeerCertificate:
                return .rejected(.missingPeerCertificate)
            case .allowUnpaired:
                return .rejected(.certificateMismatch)
            }
        }
        return .authorizedUnpaired(deviceId: deviceId)
    }

    /// Decide whether a non-identity packet may be dispatched to a device.
    static func packetDecision(
        packetType: String,
        connectionState: PeerAuthorizationState,
        connectionDeviceId: String?,
        connectionIsCurrent: Bool,
        tlsEstablished: Bool,
        deviceIsPaired: Bool
    ) -> ConnectionPacketDecision {
        guard tlsEstablished else { return .dropNotTLS }
        guard connectionIsCurrent else { return .dropStaleConnection }
        guard let deviceId = connectionDeviceId, connectionState.authorizes(deviceId: deviceId) else {
            return .dropNotAuthorized
        }
        if packetType == "kdeconnect.pair" {
            if deviceIsPaired {
                return connectionState.authorizesPairedSession(deviceId: deviceId)
                    ? .deliver
                    : .dropNotAuthorized
            }
            if case .authorizedUnpaired = connectionState {
                return .deliver
            }
            return .dropNotAuthorized
        }
        guard deviceIsPaired else { return .dropUnpairedPacket }
        guard connectionState.authorizesPairedSession(deviceId: deviceId) else {
            return .dropNotAuthorized
        }
        return .deliver
    }
}

/// Bounded holding queue for non-identity packets received before the peer is
/// authenticated. Drops (and asks the caller to disconnect) on overflow.
struct ConnectionAdmissionGate<Packet> {
    static var maxHeldPackets: Int { 64 }

    enum NonIdentityAdmission: Equatable {
        case deliver
        case hold
        case dropOverflow
        case dropRejected
    }

    private(set) var state: PeerAuthorizationState = .pending
    private(set) var heldPackets: [Packet] = []

    var isAuthorized: Bool { state.isAuthorized }

    /// Apply an authorization decision. Allows upgrading `.authorizedUnpaired`
    /// to `.authorizedPaired` for the same device after pairing completes; never
    /// downgrades or overwrites an authorization for another device.
    mutating func authorize(_ newState: PeerAuthorizationState) -> [Packet] {
        switch newState {
        case .authorizedPaired(let id):
            switch state {
            case .authorizedPaired:
                return []
            case .authorizedUnpaired(let existing):
                guard existing == id else { return [] }
            case .pending:
                break
            case .rejected:
                return []
            }
            state = newState
            let flushed = heldPackets
            heldPackets.removeAll()
            return flushed
        case .authorizedUnpaired(let id):
            switch state {
            case .pending:
                state = newState
                let flushed = heldPackets
                heldPackets.removeAll()
                return flushed
            case .authorizedUnpaired(let existing):
                return existing == id ? [] : []
            case .authorizedPaired, .rejected:
                return []
            }
        case .pending:
            return []
        case .rejected:
            state = newState
            heldPackets.removeAll()
            return []
        }
    }

    mutating func reject(_ reason: PeerAuthorizationRejectReason) {
        _ = authorize(.rejected(reason))
    }

    mutating func admitNonIdentity(_ packet: Packet) -> NonIdentityAdmission {
        switch state {
        case .authorizedPaired, .authorizedUnpaired:
            return .deliver
        case .rejected:
            return .dropRejected
        case .pending:
            guard heldPackets.count < Self.maxHeldPackets else { return .dropOverflow }
            heldPackets.append(packet)
            return .hold
        }
    }
}

/// In-memory pairing state per device. All time-dependent methods take `now`
/// so tests are deterministic. Consumed timestamps survive unpair/cancel so a
/// replayed v8 pair packet cannot re-pair an unpaired device.
struct PairingState {
    static let justPairedGraceInterval: TimeInterval = 10
    private static let recentlyPairedRetention: TimeInterval = 30

    private(set) var pendingOutgoing: [String: PairingPendingRequest] = [:]
    private(set) var pendingIncomingDialogs: Set<String> = []
    private(set) var pendingIncomingTimestamps: [String: Int] = [:]
    private(set) var recentlyPaired: [String: Date] = [:]
    private(set) var consumedTimestamps: [String: Set<Int>] = [:]
    private var lastOutgoingTimestamps: [String: Int] = [:]

    var pendingOutgoingDeviceIds: Set<String> {
        Set(pendingOutgoing.keys)
    }

    func hasPendingOutgoing(_ deviceId: String) -> Bool {
        pendingOutgoing[deviceId] != nil
    }

    func pendingRequest(for deviceId: String) -> PairingPendingRequest? {
        pendingOutgoing[deviceId]
    }

    func pendingRequest(for deviceId: String, token: UUID) -> PairingPendingRequest? {
        guard let request = pendingOutgoing[deviceId], request.token == token else { return nil }
        return request
    }

    func pendingTimestamp(for deviceId: String) -> Int? {
        pendingOutgoing[deviceId]?.timestamp
    }

    /// Timestamp that feeds the v8 verification key for the current pairing flow.
    func cachedPairTimestamp(for deviceId: String) -> Int? {
        pendingIncomingTimestamps[deviceId] ?? pendingOutgoing[deviceId]?.timestamp
    }

    func isShowingIncomingDialog(_ deviceId: String) -> Bool {
        pendingIncomingDialogs.contains(deviceId)
    }

    func isTimestampConsumed(deviceId: String, timestamp: Int) -> Bool {
        consumedTimestamps[deviceId]?.contains(timestamp) == true
    }

    /// Hydrate consumed timestamps persisted across app restarts.
    mutating func importConsumedTimestamps(deviceId: String, timestamps: Set<Int>) {
        guard !timestamps.isEmpty else { return }
        consumedTimestamps[deviceId, default: []].formUnion(timestamps)
    }

    /// Start a new outgoing request. Each attempt gets a fresh token so stale
    /// 30s timeouts or 2s retries from older attempts become no-ops.
    mutating func beginOutgoingRequest(
        deviceId: String,
        now: Date,
        timestamp: Int? = nil,
        confirmedCertificate: Data? = nil
    ) -> PairingPendingRequest {
        var ts = timestamp ?? Int(now.timeIntervalSince1970)
        // Never reuse a timestamp from an earlier attempt or a completed pairing:
        // an old acceptance/replay must not be able to complete a new request.
        if let last = lastOutgoingTimestamps[deviceId], ts <= last {
            ts = last + 1
        }
        while consumedTimestamps[deviceId]?.contains(ts) == true {
            ts += 1
        }
        lastOutgoingTimestamps[deviceId] = ts
        let request = PairingPendingRequest(
            token: UUID(),
            timestamp: ts,
            confirmedCertificate: confirmedCertificate
        )
        pendingOutgoing[deviceId] = request
        return request
    }

    /// Records the peer certificate of the connection a pending request was sent on.
    /// Used both for the initial send and for re-sends after the phone cycles TCP.
    @discardableResult
    mutating func recordOutgoingCertificate(deviceId: String, certificate: Data?) -> Bool {
        guard let pending = pendingOutgoing[deviceId] else { return false }
        pendingOutgoing[deviceId] = PairingPendingRequest(
            token: pending.token,
            timestamp: pending.timestamp,
            confirmedCertificate: certificate
        )
        return true
    }

    func outgoingCertificate(for deviceId: String) -> Data? {
        pendingOutgoing[deviceId]?.confirmedCertificate
    }

    /// Validate a peer's pair=true response against our pending request.
    /// v8 Android echoes the timestamp from the original request; a missing,
    /// stale or replayed timestamp must not complete pairing. The responding
    /// connection must also present the same certificate captured when we sent
    /// the pair request.
    func evaluateOutgoingAcceptance(
        deviceId: String,
        remoteTimestamp: Int?,
        activeCertificate: Data? = nil
    ) -> PairingOutgoingAcceptance? {
        guard let pending = pendingOutgoing[deviceId] else { return nil }
        guard let remoteTimestamp = remoteTimestamp else {
            return .rejectMissingTimestamp(expected: pending.timestamp)
        }
        guard remoteTimestamp == pending.timestamp else {
            return .rejectTimestampMismatch(expected: pending.timestamp, received: remoteTimestamp)
        }
        guard PairingCertificatePolicy.matches(
            confirmed: pending.confirmedCertificate,
            active: activeCertificate
        ) else {
            return .rejectCertificateMismatch
        }
        return .accept(timestamp: pending.timestamp)
    }

    @discardableResult
    mutating func timeoutOutgoingRequest(deviceId: String, token: UUID, now: Date) -> Bool {
        guard let current = pendingOutgoing[deviceId], current.token == token else { return false }
        pendingOutgoing.removeValue(forKey: deviceId)
        return true
    }

    mutating func cancelPairing(deviceId: String) {
        pendingOutgoing.removeValue(forKey: deviceId)
        pendingIncomingDialogs.remove(deviceId)
        pendingIncomingTimestamps.removeValue(forKey: deviceId)
    }

    mutating func evaluateIncomingRequest(
        deviceId: String,
        isPaired: Bool,
        remoteTimestamp: Int?,
        now: Date
    ) -> PairingIncomingDecision {
        if isPaired { return .confirmAlreadyPaired }
        if pendingOutgoing[deviceId] != nil { return .ignorePendingOutgoing }
        if pendingIncomingDialogs.contains(deviceId) { return .ignoreDuplicateDialog }
        guard let timestamp = remoteTimestamp else { return .rejectMissingTimestamp }
        let nowSeconds = Int(now.timeIntervalSince1970)
        guard PairingTimestampPolicy.isFresh(timestamp, now: nowSeconds) else {
            return .rejectStaleTimestamp(timestamp: timestamp)
        }
        if consumedTimestamps[deviceId]?.contains(timestamp) == true {
            return .rejectReplayedTimestamp(timestamp: timestamp)
        }
        pendingIncomingDialogs.insert(deviceId)
        pendingIncomingTimestamps[deviceId] = timestamp
        return .presentDialog(timestamp: timestamp)
    }

    mutating func finishIncomingDialog(deviceId: String) {
        pendingIncomingDialogs.remove(deviceId)
        pendingIncomingTimestamps.removeValue(forKey: deviceId)
    }

    func evaluateUnpair(deviceId: String, isPaired: Bool, now: Date) -> PairingUnpairDecision {
        if isPaired {
            if let pairedAt = recentlyPaired[deviceId],
               now.timeIntervalSince(pairedAt) < Self.justPairedGraceInterval {
                return .ignoreGracePeriod
            }
            return .unpair
        }
        if pendingOutgoing[deviceId] != nil {
            return .keepPendingOutgoing
        }
        return .ignoreNotPaired
    }

    /// Record a successful pairing. The timestamp is consumed permanently for
    /// replay protection; pending outgoing/incoming state is cleared.
    mutating func markPaired(deviceId: String, timestamp: Int?, now: Date) {
        if let timestamp = timestamp {
            consumedTimestamps[deviceId, default: []].insert(timestamp)
        }
        pendingOutgoing.removeValue(forKey: deviceId)
        pendingIncomingDialogs.remove(deviceId)
        pendingIncomingTimestamps.removeValue(forKey: deviceId)
        recentlyPaired[deviceId] = now
        pruneRecentlyPaired(now: now)
    }

    mutating func pruneRecentlyPaired(now: Date) {
        let cutoff = now.addingTimeInterval(-Self.recentlyPairedRetention)
        recentlyPaired = recentlyPaired.filter { $0.value > cutoff }
    }

    /// Clear pairing progress on unpair. Consumed timestamps are intentionally
    /// preserved so the old pairing request cannot replay the device back in.
    mutating func clearForUnpair(deviceId: String) {
        pendingOutgoing.removeValue(forKey: deviceId)
        pendingIncomingDialogs.remove(deviceId)
        pendingIncomingTimestamps.removeValue(forKey: deviceId)
        recentlyPaired.removeValue(forKey: deviceId)
    }

    /// Drop pending state after a failed completion (e.g. missing peer cert).
    mutating func clearPendingPairing(deviceId: String) {
        pendingOutgoing.removeValue(forKey: deviceId)
        pendingIncomingDialogs.remove(deviceId)
        pendingIncomingTimestamps.removeValue(forKey: deviceId)
    }
}
