import Foundation
import os
import Security

/// Why a connection attempt ended. `DeviceManager` uses this to decide whether a
/// reconnect failure may escalate the TLS backoff (finding A2). Read before cleanup
/// resets `tlsEstablished`, which used to make every disconnect look like a TLS failure.
enum KDEConnectionEndReason: Equatable {
    /// TCP connect refused/timed out/unreachable — a transport problem, not a handshake problem.
    case transportFailure
    /// TLS setup or handshake failed (certificate, protocol, dozing peer mid-handshake).
    case tlsFailure
    /// The connection was established and then closed, or was closed locally.
    case closed
}

class KDEConnection {
    private var _fd: Int32 = -1
    let host: String
    let port: UInt16
    let isIncoming: Bool
    var remoteDeviceId: String?
    /// Local device id used to validate incoming v8 connection packets.
    var localDeviceId: String?
    /// Peer device id written as `targetDeviceId` in the pre-TLS packet.
    var connectionTargetDeviceId: String?
    private var _running = false
    private var _tlsEstablished = false
    private var _lastPacketTime = Date()
    private var _endReason: KDEConnectionEndReason?
    // Lock ordering: pendingWriteLock -> stateLock (never acquire stateLock then pendingWriteLock)
    private let stateLock = OSAllocatedUnfairLock(initialState: ())
    private var sslContext: SSLContext?

    var fd: Int32 {
        get { stateLock.withLock { _fd } }
        set { stateLock.withLock { _fd = newValue } }
    }

    var running: Bool {
        get { stateLock.withLock { _running } }
        set { stateLock.withLock { _running = newValue } }
    }

    var tlsEstablished: Bool {
        get { stateLock.withLock { _tlsEstablished } }
        set { stateLock.withLock { _tlsEstablished = newValue } }
    }

    var lastPacketTime: Date {
        get { stateLock.withLock { _lastPacketTime } }
        set { stateLock.withLock { _lastPacketTime = newValue } }
    }

    /// Set by the connection queue before `onDisconnected` fires. `nil` means the
    /// attempt never reached a classified failure (e.g. torn down before dial).
    var endReason: KDEConnectionEndReason? {
        stateLock.withLock { _endReason }
    }

    private func setEndReason(_ reason: KDEConnectionEndReason) {
        stateLock.withLock { _endReason = reason }
    }

    private var sslFdPtr: UnsafeMutablePointer<Int32>?
    private var readBuffer = Data()
    private var pendingWriteData = Data()
    private let pendingWriteLock = NSLock()
    private var disconnectOnce = false
    private let queue = DispatchQueue(label: "kdeconnection", qos: .userInitiated)

    // MARK: - Peer authentication boundary (F-01/F-02)
    private let admissionLock = NSLock()
    private var admissionGate = ConnectionAdmissionGate<NetworkPacket>()
    /// Pre-TLS identity is provisional only: parsed to identify the pairing
    /// candidate for the certificate decision, never dispatched before TLS auth.
    private var provisionalIdentity: NetworkPacket?

    /// Called on the connection queue immediately after the TLS handshake and
    /// before sending/delivering identity, `onTLSReady`, or entering the read
    /// loop. Must fail closed when the peer certificate is not trusted.
    var evaluatePeerAtHandshake: ((_ peerCertificateData: Data?, _ provisionalIdentity: NetworkPacket?) -> PeerAuthorizationDecision)?

    var peerAuthorizationState: PeerAuthorizationState {
        admissionLock.lock()
        defer { admissionLock.unlock() }
        return admissionGate.state
    }

    var peerAuthorized: Bool { peerAuthorizationState.isAuthorized }

    var onIdentityReceived: ((NetworkPacket) -> Void)?
    var onTLSReady: (() -> Void)?
    var onPacketReceived: ((NetworkPacket) -> Void)?
    var onDisconnected: (() -> Void)?

    deinit {
        // Safety net: if connectionLoop never ran (object deallocated before queue executes),
        // clean up any remaining fd and SSL resources.
        if _fd >= 0 { Darwin.close(_fd); _fd = -1 }
        // Order matters: SSLContext must be released BEFORE the TransferIdentity (whose
        // deinit deletes the underlying keychain).
        if let ctx = sslContext { SSLClose(ctx); sslContext = nil }
        sslFdPtr?.deallocate()
        transferIdentity = nil
    }

    init(host: String, port: UInt16, isIncoming: Bool) {
        self.host = host
        self.port = port
        self.isIncoming = isIncoming
    }

    init(fd: Int32, host: String, port: UInt16, isIncoming: Bool) {
        self._fd = fd
        self.host = host
        self.port = port
        self.isIncoming = isIncoming
    }

    func send(_ packet: NetworkPacket) {
        guard let data = packet.serialize() else { return }
        pendingWriteLock.lock()
        // Cap write queue at 1MB to prevent unbounded memory growth
        if pendingWriteData.count + data.count > 1_048_576 {
            pendingWriteLock.unlock()
            KLog.log("[KDEConn] Write queue full (>1MB), dropping packet")
            return
        }
        pendingWriteData.append(data)
        pendingWriteLock.unlock()
    }

    var cachedIdentityData: Data?

    func connectAndRun() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self._fd = socket(AF_INET, SOCK_STREAM, 0)
            guard self._fd >= 0 else { return }

            var nosigpipe: Int32 = 1
            setsockopt(self._fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))

            var nodelay: Int32 = 1
            setsockopt(self._fd, IPPROTO_TCP, TCP_NODELAY, &nodelay, socklen_t(MemoryLayout<Int32>.size))

            // Set connect timeout to 10 seconds to prevent blocking GCD threads
            // on unreachable hosts (default TCP timeout is ~75 seconds).
            // IMPORTANT: SO_SNDTIMEO does NOT bound connect() on macOS — a blocking
            // connect() to an unreachable IP hangs for the full ~75s kernel timeout.
            // Use a non-blocking connect + poll with a hard 10s deadline instead.
            var connectTimeout = timeval(tv_sec: 10, tv_usec: 0)
            setsockopt(self._fd, SOL_SOCKET, SO_SNDTIMEO, &connectTimeout, socklen_t(MemoryLayout<timeval>.size))

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = self.port.bigEndian
            guard inet_pton(AF_INET, self.host, &addr.sin_addr) == 1 else {
                KLog.log("[KDEConn] Invalid IP: \(self.host)")
                self.setEndReason(.transportFailure)
                Darwin.close(self._fd)
                self._fd = -1
                return
            }

            // --- Non-blocking connect with 10s deadline ---
            let originalFlags = fcntl(self._fd, F_GETFL, 0)
            _ = fcntl(self._fd, F_SETFL, originalFlags | O_NONBLOCK)

            let connectResult = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(self._fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }

            if connectResult != 0 {
                guard errno == EINPROGRESS else {
                    KLog.log("[KDEConn] Connect to \(self.host):\(self.port) failed: \(String(cString: strerror(errno)))")
                    self.setEndReason(.transportFailure)
                    Darwin.close(self._fd)
                    self._fd = -1
                    DispatchQueue.main.async { [weak self] in
                        self?.onDisconnected?()
                    }
                    return
                }

                var pfd = pollfd(fd: self._fd, events: Int16(POLLOUT), revents: 0)
                // poll() timeout is in milliseconds
                let pollResult = poll(&pfd, 1, 10_000)
                guard pollResult > 0 else {
                    KLog.log("[KDEConn] Connect to \(self.host):\(self.port) timed out after 10s")
                    self.setEndReason(.transportFailure)
                    Darwin.close(self._fd)
                    self._fd = -1
                    DispatchQueue.main.async { [weak self] in
                        self?.onDisconnected?()
                    }
                    return
                }

                var soError: Int32 = 0
                var soErrorLen = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(self._fd, SOL_SOCKET, SO_ERROR, &soError, &soErrorLen)
                guard soError == 0 else {
                    KLog.log("[KDEConn] Connect to \(self.host):\(self.port) failed: \(String(cString: strerror(soError)))")
                    self.setEndReason(.transportFailure)
                    Darwin.close(self._fd)
                    self._fd = -1
                    DispatchQueue.main.async { [weak self] in
                        self?.onDisconnected?()
                    }
                    return
                }
            }

            // Restore blocking mode — the read loop and SSL I/O rely on SO_RCVTIMEO/
            // SO_SNDTIMEO semantics, not on O_NONBLOCK.
            _ = fcntl(self._fd, F_SETFL, originalFlags)

            self.enableKeepAlive(for: self.host)
            self._running = true
            self.connectionLoop()
        }
    }

    func startIncoming() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.enableKeepAlive(for: self.host)
            self._running = true
            self.connectionLoop()
        }
    }

    private func enableKeepAlive(for host: String) {
        var nosigpipe: Int32 = 1
        setsockopt(_fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))
        var keepAlive: Int32 = 1
        setsockopt(_fd, SOL_SOCKET, SO_KEEPALIVE, &keepAlive, socklen_t(MemoryLayout<Int32>.size))
        // Profile depends on the route (finding A7): LAN uses 30/10/3 (~60s to notice a
        // phone that vanished without a FIN, inside the 75s failover budget); Tailscale
        // keeps the upstream kdeconnect-kde 60/15/4 so a dozing phone is not woken
        // every few seconds.
        let profile = KeepAliveProfile.forHost(host)
        var keepIdle = profile.idle
        setsockopt(_fd, IPPROTO_TCP, TCP_KEEPALIVE, &keepIdle, socklen_t(MemoryLayout<Int32>.size))
        var keepIntvl = profile.interval
        setsockopt(_fd, IPPROTO_TCP, TCP_KEEPINTVL, &keepIntvl, socklen_t(MemoryLayout<Int32>.size))
        var keepCnt = profile.count
        setsockopt(_fd, IPPROTO_TCP, TCP_KEEPCNT, &keepCnt, socklen_t(MemoryLayout<Int32>.size))
    }

    private func connectionLoop() {
        if !isIncoming {
            guard let data = cachedIdentityData else {
                disconnect()
                return
            }
            let preTLSData: Data
            if let targetDeviceId = connectionTargetDeviceId, !targetDeviceId.isEmpty,
               let targeted = ConnectionPacket.attaching(to: data, targetDeviceId: targetDeviceId) {
                preTLSData = targeted
            } else {
                preTLSData = data
            }
            _ = rawWrite(preTLSData)
            KLog.log("[KDEConn] Sent pre-TLS identity to \(host):\(port)")
        } else {
            switch readPreTLSLine() {
            case .none:
                KLog.log("[KDEConn] No pre-TLS connection packet from \(host) — starting TLS directly")
            case .line(let line):
                if !processPreTLSLine(line) {
                    abortIncoming(reason: "invalid pre-TLS connection packet")
                    return
                }
            case .oversized:
                abortIncoming(reason: "oversized pre-TLS connection packet")
                return
            case .invalid:
                abortIncoming(reason: "malformed or truncated pre-TLS connection packet")
                return
            }
        }

        guard running else {
            KLog.log("[KDEConn] Aborting before TLS — connection disconnected")
            cleanupSSL()
            let currentFd = _fd
            _fd = -1
            if currentFd >= 0 { Darwin.close(currentFd) }
            return
        }

        let isTLSServer = !isIncoming

        guard setupTLS(isServer: isTLSServer) else {
            KLog.log("[KDEConn] TLS setup failed for \(host)")
            self.setEndReason(.tlsFailure)
            cleanupSSL()
            disconnect()
            return
        }

        guard running else {
            KLog.log("[KDEConn] Aborting TLS handshake — connection disconnected")
            cleanupSSL()
            let currentFd = _fd
            _fd = -1
            if currentFd >= 0 { Darwin.close(currentFd) }
            return
        }

        // Set socket timeout for handshake (10s max)
        var handshakeTimeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(_fd, SOL_SOCKET, SO_RCVTIMEO, &handshakeTimeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(_fd, SOL_SOCKET, SO_SNDTIMEO, &handshakeTimeout, socklen_t(MemoryLayout<timeval>.size))

        // Perform TLS handshake
        // SecureTransport returns informational status codes that require continuing:
        // -9841 (errSSLServerAuthCompleted / errSSLPeerAuthCompleted)
        // -9810 (errSSLPeerAuthCompleted on some macOS versions)
        // -9851 (errSSLClientCertRequested)
        // These are NOT errors — they signal that an auth phase completed and the
        // handshake should be continued by calling SSLHandshake again.
        // IMPORTANT: use literal values because the named constants may not match
        // across macOS SDK versions.
        KLog.log("[KDEConn] Starting TLS handshake with \(host) (server=\(isTLSServer))")
        var handshakeResult: OSStatus = errSecSuccess
        var attempts = 0
        let handshakeDeadline = Date().addingTimeInterval(15)
        repeat {
            handshakeResult = SSLHandshake(sslContext!)
            attempts += 1
            KLog.log("[KDEConn] Handshake attempt \(attempts): \(handshakeResult)")
            if Date() > handshakeDeadline {
                KLog.log("[KDEConn] Handshake timed out after \(attempts) attempts")
                break
            }
        } while handshakeResult == errSSLWouldBlock
                || handshakeResult == -9841
                || handshakeResult == -9851
                || handshakeResult == -9810

        guard handshakeResult == errSecSuccess else {
            KLog.log("[KDEConn] TLS handshake failed: \(handshakeResult) for \(host) after \(attempts) attempts (isTLSServer=\(isTLSServer))")
            self.setEndReason(.tlsFailure)
            cleanupSSL()
            let failedFd = _fd
            _fd = -1
            if failedFd >= 0 { Darwin.close(failedFd) }
            _running = false
            DispatchQueue.main.async { [weak self] in
                self?.onDisconnected?()
            }
            return
        }

        _tlsEstablished = true
        _lastPacketTime = Date()  // Reset idle timer from TLS establishment, not connection creation
        KLog.log("[KDEConn] TLS established with \(host) (server=\(isTLSServer))")

        // Certificate pin/trust check at the connection boundary, BEFORE sending
        // or delivering identity, onTLSReady, or starting the packet read loop.
        let peerCertData = getPeerCertificate().map { SecCertificateCopyData($0) as Data }
        let decision = evaluatePeerAtHandshake?(peerCertData, provisionalIdentity)
            ?? .rejected(.missingPeerCertificate)
        switch decision {
        case .rejected(let reason):
            KLog.log("[Security] Rejected TLS peer for \(host): \(reason.logLabel)", level: .error)
            admissionLock.lock()
            _ = admissionGate.authorize(.rejected(reason))
            admissionLock.unlock()
            setEndReason(.tlsFailure)
            cleanupSSL()
            let failedFd = _fd
            _fd = -1
            if failedFd >= 0 { Darwin.close(failedFd) }
            _running = false
            DispatchQueue.main.async { [weak self] in
                self?.onDisconnected?()
            }
            return
        case .awaitIdentity:
            // TLS is established but peer identity/certificate binding is not
            // resolved yet. Only identity packets may proceed to DeviceManager;
            // non-identity packets are held in the bounded admission gate until
            // DeviceManager calls authorizePeer() after validating the identity.
            break
        case .authorizedPaired, .authorizedUnpaired:
            admissionLock.lock()
            _ = admissionGate.authorize(decision.state)
            admissionLock.unlock()
            if let deviceId = decision.state.authorizedDeviceId {
                remoteDeviceId = deviceId
            }
            KLog.log("[KDEConn] Peer authorized for \(decision.state.authorizedDeviceId ?? "unknown") (paired=\(decision.state.isPairedAuthorized))")
        }

        // Send identity over TLS
        if let data = cachedIdentityData, let ctx = sslContext {
            var totalWritten = 0
            var writeRetries = 0
            data.withUnsafeBytes { buf in
                guard let baseAddr = buf.baseAddress else { return }
                while totalWritten < data.count {
                    var written = 0
                    let status = SSLWrite(ctx, baseAddr + totalWritten, data.count - totalWritten, &written)
                    if written > 0 { totalWritten += written; writeRetries = 0 }
                    if status == errSSLWouldBlock {
                        writeRetries += 1
                        if writeRetries > 5000 {
                            KLog.log("[KDEConn] SSLWrite stuck sending identity, aborting")
                            break
                        }
                        usleep(1000)
                        continue
                    }
                    if status != errSecSuccess {
                        KLog.log("[KDEConn] SSLWrite error: \(status) (wrote \(totalWritten)/\(data.count))")
                        break
                    }
                }
            }
            KLog.log("[KDEConn] Sent identity over TLS (\(totalWritten) bytes)")
        }

        // Set socket timeout for read loop
        var timeout = timeval(tv_sec: 0, tv_usec: 500000)
        setsockopt(_fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        // Deliver the provisional pre-TLS identity only after TLS certificate
        // authorization succeeded. It was never dispatched before this point.
        if peerAuthorized, let provisional = provisionalIdentity {
            DispatchQueue.main.async { [weak self] in
                self?.onIdentityReceived?(provisional)
            }
        }
        if peerAuthorized {
            DispatchQueue.main.async { [weak self] in
                self?.onTLSReady?()
            }
        }

        // Main read loop — use locked `running` getter to prevent data race with disconnect()
        while running {
            drainWriteQueue()

            if let packet = readTLSPacket() {
                _lastPacketTime = Date()
                if packet.type == "kdeconnect.identity" {
                    let reportedId = packet.body["deviceId"]?.value as? String
                    KLog.log("[KDEConn] Received TLS identity from \(reportedId ?? "unknown")")
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self else { return }
                        self.onIdentityReceived?(packet)
                    }
                } else {
                    handleNonIdentityPacket(packet)
                }
            } else {
                // readTLSPacket returned nil — timeout, skip, or error
                let idleSincePacket = Date().timeIntervalSince(_lastPacketTime)
                if Int(idleSincePacket) % 15 == 0 && idleSincePacket > 1 {
                    KLog.log("[KDEConn] Idle \(Int(idleSincePacket))s on \(host) (running=\(_running), fd=\(_fd))")
                }
            }
        }

        _running = false
        setEndReason(.closed)
        KLog.log("[KDEConn] Connection loop exited for \(host) (fd=\(_fd)) — cleaning up SSL")
        // SSLClose must happen BEFORE fd close so TLS close_notify is sent on valid socket
        cleanupSSL()
        KLog.log("[KDEConn] SSL cleaned up for \(host), closing fd")
        let currentFd = _fd
        _fd = -1
        if currentFd >= 0 { Darwin.close(currentFd) }
        KLog.log("[KDEConn] Connection fully closed for \(host), calling onDisconnected")
        DispatchQueue.main.async { [weak self] in
            KLog.log("[KDEConn] onDisconnected firing for \(self?.host ?? "?")")
            self?.onDisconnected?()
        }
    }

    /// Per-connection TLS identity. Held for the lifetime of this KDEConnection so the
    /// underlying private keychain survives until SSLClose has fully released the
    /// cert/key references. See `CertificateManager.TransferIdentity` — sharing the
    /// cached SecIdentity across SSLContexts breaks handshakes with -9810 after
    /// sleep/wake.
    private var transferIdentity: CertificateManager.TransferIdentity?

    private func setupTLS(isServer: Bool) -> Bool {
        guard let ctx = SSLCreateContext(nil, isServer ? .serverSide : .clientSide, .streamType) else { return false }
        sslContext = ctx

        SSLSetIOFuncs(ctx, sslReadFunc, sslWriteFunc)
        let fdPtr = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
        fdPtr.pointee = _fd
        sslFdPtr = fdPtr
        SSLSetConnection(ctx, UnsafeMutableRawPointer(fdPtr))

        if isServer {
            SSLSetClientSideAuthenticate(ctx, .tryAuthenticate)
        }

        SSLSetProtocolVersionMin(ctx, .tlsProtocol12)
        SSLSetSessionOption(ctx, .breakOnServerAuth, true)
        SSLSetSessionOption(ctx, .breakOnClientAuth, true)

        // Fresh single-use SecIdentity for THIS handshake. The shared cached identity
        // gets into a state where every handshake fails with -9810 after sleep/wake —
        // the bug that blocked re-pairing overnight.
        guard let transferId = CertificateManager.shared.freshTransferIdentity() else {
            KLog.log("[KDEConn] Could not create fresh TLS identity")
            return false
        }
        transferIdentity = transferId
        let certs = [transferId.identity] as CFArray
        SSLSetCertificate(ctx, certs)

        return true
    }

    /// Deliver an already-authorized packet, or hold/reject it while peer auth is pending.
    private func handleNonIdentityPacket(_ packet: NetworkPacket) {
        let admission: ConnectionAdmissionGate<NetworkPacket>.NonIdentityAdmission
        admissionLock.lock()
        admission = admissionGate.admitNonIdentity(packet)
        admissionLock.unlock()
        switch admission {
        case .deliver:
            DispatchQueue.main.async { [weak self] in
                self?.onPacketReceived?(packet)
            }
        case .hold:
            KLog.log("[KDEConn] Holding packet type=\(packet.type) from \(host) until peer auth")
        case .dropOverflow:
            KLog.log("[KDEConn] Too many unauthenticated packets from \(host) — closing", level: .error)
            admissionLock.lock()
            admissionGate.reject(.certificateMismatch)
            admissionLock.unlock()
            running = false
        case .dropRejected:
            KLog.log("[KDEConn] Dropped packet from rejected peer \(host)")
        }
    }

    /// Called by DeviceManager after it validates a TLS identity for a
    /// connection that completed TLS while awaiting identity. Flushes held
    /// non-identity packets only after authorization is established.
    func authorizePeer(_ state: PeerAuthorizationState) {
        guard state.isAuthorized else { return }
        admissionLock.lock()
        let flushed = admissionGate.authorize(state)
        admissionLock.unlock()
        if let deviceId = state.authorizedDeviceId {
            remoteDeviceId = deviceId
        }
        for packet in flushed {
            DispatchQueue.main.async { [weak self] in
                self?.onPacketReceived?(packet)
            }
        }
    }

    /// Fail closed: permanently reject this connection after an identity or
    /// certificate validation failure and stop the read loop.
    func rejectPeerAuthorization(_ reason: PeerAuthorizationRejectReason = .certificateMismatch) {
        admissionLock.lock()
        admissionGate.reject(reason)
        admissionLock.unlock()
        disconnect()
    }

    private func readTLSPacket() -> NetworkPacket? {
        guard let ctx = sslContext, _running else { return nil }

        var buffer = [UInt8](repeating: 0, count: 65536)
        var bytesRead = 0
        let status = SSLRead(ctx, &buffer, buffer.count, &bytesRead)

        if bytesRead > 0 {
            readBuffer.append(Data(buffer[0..<bytesRead]))
            KLog.log("[KDEConn] SSLRead: \(bytesRead) bytes (status=\(status), bufferTotal=\(readBuffer.count))")
        }

        if readBuffer.count > 1_048_576 {
            KLog.log("[KDEConn] Read buffer exceeded max size (\(readBuffer.count) bytes) from \(host), disconnecting", level: .error)
            _running = false
            return nil
        }

        if status != errSecSuccess && status != errSSLWouldBlock {
            if status == errSSLClosedGraceful || status == -9806 {
                KLog.log("[KDEConn] Peer closed connection to \(host)")
            } else {
                KLog.log("[KDEConn] SSLRead error: \(status) for \(host) — disconnecting")
            }
            _running = false
            return nil
        }

        if let idx = readBuffer.firstIndex(of: 0x0A) {
            let line = Data(readBuffer[readBuffer.startIndex..<idx])
            readBuffer = Data(readBuffer[(idx + 1)...])
            if let packet = NetworkPacket.deserialize(from: line) {
                return packet
            }
            // Never log raw packet bytes: malformed payloads may contain user content.
            KLog.log("[KDEConn] Skipped invalid packet (\(line.count) bytes)")
        }

        return nil
    }

    private func drainWriteQueue() {
        pendingWriteLock.lock()
        guard !pendingWriteData.isEmpty else {
            pendingWriteLock.unlock()
            return
        }
        let data = pendingWriteData
        pendingWriteData = Data()
        pendingWriteLock.unlock()

        guard let ctx = sslContext else { return }
        var totalWritten = 0
        var writeRetries = 0
        data.withUnsafeBytes { buf in
            guard let baseAddr = buf.baseAddress else { return }
            while totalWritten < data.count {
                var written = 0
                let status = SSLWrite(ctx, baseAddr + totalWritten, data.count - totalWritten, &written)
                if written > 0 { totalWritten += written; writeRetries = 0 }
                if status == errSSLWouldBlock {
                    writeRetries += 1
                    if writeRetries > 5000 {
                        KLog.log("[KDEConn] SSLWrite stuck for 5s, aborting (wrote \(totalWritten)/\(data.count))")
                        break
                    }
                    usleep(1000)
                    continue
                }
                if status != errSecSuccess {
                    KLog.log("[KDEConn] SSLWrite error: \(status) (wrote \(totalWritten)/\(data.count))")
                    _running = false
                    break
                }
            }
        }
    }

    private func rawWrite(_ data: Data) -> Int {
        var totalWritten = 0
        data.withUnsafeBytes { buf in
            guard let baseAddress = buf.baseAddress else { return }
            while totalWritten < data.count {
                let n = Darwin.write(_fd, baseAddress + totalWritten, data.count - totalWritten)
                if n > 0 {
                    totalWritten += n
                    continue
                }
                if n < 0 && errno == EINTR { continue }
                break
            }
        }
        return totalWritten
    }

    private enum PreTLSReadResult {
        case none
        case line(Data)
        case oversized
        case invalid
    }

    /// Reads the optional pre-TLS line without consuming TLS ClientHello bytes.
    /// Size is capped by `ConnectionPacket.maxLineBytes` and time by a 5s
    /// deadline; a timeout with no bytes is treated as an omitted packet
    /// (tolerated for legacy/Android peers).
    private func readPreTLSLine() -> PreTLSReadResult {
        let deadline = Date().addingTimeInterval(5)
        var rawTimeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(_fd, SOL_SOCKET, SO_RCVTIMEO, &rawTimeout, socklen_t(MemoryLayout<timeval>.size))

        var firstByte: UInt8 = 0
        var peeked = 0
        repeat {
            peeked = Darwin.recv(_fd, &firstByte, 1, Int32(MSG_PEEK))
        } while peeked < 0 && errno == EINTR

        if peeked == 0 {
            return .invalid
        }
        if peeked < 0 {
            let err = errno
            if err == EAGAIN || err == EWOULDBLOCK {
                return .none
            }
            return .invalid
        }
        if firstByte == 0x16 {
            // TLS ClientHello record: leave it unconsumed for SecureTransport.
            return .none
        }

        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 1)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return .invalid }
            var timeout = timeval(
                tv_sec: Int(remaining),
                tv_usec: max(1, Int32((remaining - Double(Int(remaining))) * 1_000_000))
            )
            setsockopt(_fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            let n = Darwin.read(_fd, &buffer, 1)
            if n == 0 {
                return .invalid
            }
            if n < 0 {
                if errno == EINTR { continue }
                return .invalid
            }
            if buffer[0] == 0x0A {
                return .line(result)
            }
            result.append(buffer[0])
            if result.count > ConnectionPacket.maxLineBytes {
                return .oversized
            }
        }
    }

    private func processPreTLSLine(_ line: Data) -> Bool {
        switch ConnectionPacket.parse(line: line) {
        case .oversized:
            KLog.log("[KDEConn] Rejected pre-TLS packet from \(host): oversized", level: .error)
            return false
        case .malformed:
            KLog.log("[KDEConn] Rejected pre-TLS packet from \(host): malformed", level: .error)
            return false
        case .connection(let packet):
            guard let localDeviceId = localDeviceId, !localDeviceId.isEmpty else {
                KLog.log("[KDEConn] Rejected pre-TLS packet from \(host): missing local device id", level: .error)
                return false
            }
            switch packet.validate(expectedTargetDeviceId: localDeviceId) {
            case .valid:
                break
            case .wrongTarget:
                KLog.log("[KDEConn] Rejected pre-TLS packet from \(host): wrong target device", level: .error)
                return false
            case .unsupportedVersion(let version):
                KLog.log("[KDEConn] Rejected pre-TLS packet from \(host): unsupported target protocol version \(version)", level: .error)
                return false
            }
            if let packet = identityPacketIfPresent(in: line) {
                storeProvisionalIdentity(packet)
            }
            return true
        case .omitted:
            // Legacy plaintext identity packet without target fields.
            guard let packet = NetworkPacket.deserialize(from: line),
                  packet.type == "kdeconnect.identity" else {
                KLog.log("[KDEConn] Rejected pre-TLS packet from \(host): expected connection packet or identity", level: .error)
                return false
            }
            storeProvisionalIdentity(packet)
            return true
        }
    }

    private func identityPacketIfPresent(in line: Data) -> NetworkPacket? {
        guard let object = try? JSONSerialization.jsonObject(with: line, options: []),
              let root = object as? [String: Any],
              root["type"] as? String == "kdeconnect.identity" else {
            return nil
        }
        return NetworkPacket.deserialize(from: line)
    }

    /// Keep pre-TLS identity strictly provisional: it only supplies the
    /// candidate deviceId for the certificate decision at TLS completion and
    /// is dispatched to DeviceManager only after successful authorization.
    private func storeProvisionalIdentity(_ packet: NetworkPacket) {
        provisionalIdentity = packet
        let deviceId = packet.body["deviceId"]?.value as? String ?? "unknown"
        KLog.log("[KDEConn] Stored provisional pre-TLS identity from \(deviceId) at \(host)")
    }

    private func abortIncoming(reason: String) {
        KLog.log("[KDEConn] \(reason) from \(host) — closing", level: .error)
        setEndReason(.closed)
        cleanupSSL()
        let currentFd = _fd
        _fd = -1
        if currentFd >= 0 { Darwin.close(currentFd) }
        _running = false
        DispatchQueue.main.async { [weak self] in
            self?.onDisconnected?()
        }
    }

    func disconnect() {
        pendingWriteLock.lock()
        if disconnectOnce { pendingWriteLock.unlock(); return }
        disconnectOnce = true
        pendingWriteLock.unlock()

        KLog.log("[KDEConn] disconnect() called for \(host) (fd=\(_fd), wasRunning=\(_running))")
        // Only signal the connection loop to stop — do NOT invalidate the fd pointer here.
        // The connectionLoop owns the fd lifecycle: it sees running=false, exits its read
        // loop (bounded by the 500ms SO_RCVTIMEO), then calls cleanupSSL(), which runs
        // SSLClose() so the TLS close-notify alert reaches the peer over the still-valid
        // socket, *then* closes the fd.
        //
        // Invalidating `sslFdPtr.pointee = -1` here made SSLClose's write callback fire
        // against fd=-1, so close-notify was never sent. The peer then only noticed the
        // drop via RST/keepalive (much slower) and, on a post-update relaunch, would send
        // pair=false (unpair-by-remote). The 500ms RCVTIMEO already bounds loop exit.
        running = false
        KLog.log("[KDEConn] disconnect() done for \(host), running=\(running)")
    }

    private func cleanupSSL() {
        if let ctx = sslContext { SSLClose(ctx) }
        // Null the pointer BEFORE deallocating to prevent use-after-free:
        // disconnect() may read sslFdPtr from the main thread concurrently.
        // If we deallocate first then null, there's a window where sslFdPtr
        // is non-nil but points to freed memory.
        let ptr = sslFdPtr
        sslFdPtr = nil
        ptr?.deallocate()
        // Release the SSLContext BEFORE the TransferIdentity: dropping the context
        // lets SecureTransport release its cert/key references before the identity's
        // deinit unlinks the underlying keychain.
        sslContext = nil
        transferIdentity = nil
        _tlsEstablished = false
    }

    func getPeerCertificate() -> SecCertificate? {
        guard let ctx = sslContext else { return nil }
        var trust: SecTrust?
        SSLCopyPeerTrust(ctx, &trust)
        guard let peerTrust = trust else { return nil }
        let certs = SecTrustCopyCertificateChain(peerTrust) as? [SecCertificate]
        return certs?.first
    }
}

// MARK: - SSL I/O callbacks (free functions required by SecureTransport)

private func sslReadFunc(connection: SSLConnectionRef, data: UnsafeMutableRawPointer, dataLength: UnsafeMutablePointer<Int>) -> OSStatus {
    let fdPtr = connection.assumingMemoryBound(to: Int32.self)
    let fd = fdPtr.pointee
    let requested = dataLength.pointee

    let n = Darwin.read(fd, data, requested)
    if n > 0 {
        dataLength.pointee = n
        return n < requested ? errSSLWouldBlock : errSecSuccess
    } else if n == 0 {
        dataLength.pointee = 0
        return errSSLClosedGraceful
    } else {
        dataLength.pointee = 0
        let err = errno
        if err == EAGAIN || err == EWOULDBLOCK || err == EINTR {
            return errSSLWouldBlock
        }
        return errSecIO
    }
}

private func sslWriteFunc(connection: SSLConnectionRef, data: UnsafeRawPointer, dataLength: UnsafeMutablePointer<Int>) -> OSStatus {
    let fdPtr = connection.assumingMemoryBound(to: Int32.self)
    let fd = fdPtr.pointee
    let requested = dataLength.pointee

    let n = Darwin.write(fd, data, requested)
    if n > 0 {
        dataLength.pointee = n
        return n < requested ? errSSLWouldBlock : errSecSuccess
    } else if n == 0 {
        dataLength.pointee = 0
        return errSSLClosedGraceful
    } else {
        dataLength.pointee = 0
        let err = errno
        if err == EAGAIN || err == EWOULDBLOCK || err == EINTR {
            return errSSLWouldBlock
        }
        return errSecIO
    }
}
