import Foundation
import Network
import AppKit

@MainActor
class DeviceManager: ObservableObject {
    static let shared = DeviceManager()

    @Published var devices: [String: Device] = [:]
    /// Active device for multi-device UI surfaces. Selection is preserved across
    /// device dictionary updates and falls back to the best available device.
    @Published var selectedDeviceId: String? {
        didSet {
            guard selectedDeviceId != oldValue else { return }
            if let id = selectedDeviceId {
                UserDefaults.standard.set(id, forKey: Self.selectedDeviceDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.selectedDeviceDefaultsKey)
            }
        }
    }
    private static let selectedDeviceDefaultsKey = "selectedDeviceId"
    var connections: [String: KDEConnection] = [:]
    private var connectingDeviceIds = Set<String>()
    private var tlsEstablishedDeviceIds = Set<String>()
    @Published private(set) var pendingPairRequests = Set<String>() // devices WE sent pair request to
    /// Pure pairing state machine (attempt tokens, v8 timestamps, replay/grace
    /// handling, duplicate dialogs). The published set above mirrors it for UI.
    private var pairingState = PairingState()
    private var lastPairRequestTime: [String: Date] = [:] // deviceId -> when we last sent pair request
    private var lastReconnectAttemptTime: [String: Date] = [:] // deviceId -> last outbound reconnect attempt
    private var lastHeartbeatSent: [String: Date] = [:] // deviceId -> last heartbeat sent
    /// Per-device reconnect backoff. Only real TLS failures escalate it (finding A2).
    private var reconnectPolicies: [String: ReconnectPolicy] = [:]

    /// In-flight "Connect by IP" attempts. A stale timeout or callback must never touch
    /// a newer attempt (finding A1), and the published `directConnectStatus` drives the
    /// settings panels instead of a 10s timer (finding A6).
    private let directConnectTracker = DirectConnectTracker()
    @Published private(set) var directConnectStatus: DirectConnectStatus = .idle

    private let udpDiscovery = UDPDiscovery()
    private let tcpServer = LanServer()
    private var broadcastTimer: Timer?
    private var networkMonitor: NWPathMonitor?
    private var sleepWakeObserver: NSObjectProtocol?
    private var willSleepObserver: NSObjectProtocol?
    private var networkDebounceTask: Task<Void, Never>?
    private var wakeRecoveryUntil: Date?
    private var isAsleep = false

    private init() {
        self.selectedDeviceId = UserDefaults.standard.string(forKey: Self.selectedDeviceDefaultsKey)
    }

    // MARK: - Selected device (multi-device UI)

    private func selectionRank(_ device: Device) -> Int {
        switch device.connectionState {
        case .paired:
            return device.kdeConn?.running == true ? 0 : 1
        case .discovered:
            return 2
        case .disconnected:
            return Config.shared.isPaired(deviceId: device.id) ? 3 : 4
        }
    }

    /// All discovered/paired devices ordered for the device switcher: connected
    /// paired devices first, then paired offline, then discovered devices.
    var selectableDevices: [Device] {
        devices.values.sorted { lhs, rhs in
            let leftRank = selectionRank(lhs)
            let rightRank = selectionRank(rhs)
            if leftRank != rightRank { return leftRank < rightRank }
            let comparison = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if comparison != .orderedSame { return comparison == .orderedAscending }
            return lhs.id < rhs.id
        }
    }

    /// The active device, falling back safely to the best available device when
    /// the stored selection is missing or no longer present.
    var selectedDevice: Device? {
        if let id = selectedDeviceId, let device = devices[id] { return device }
        return selectableDevices.first
    }

    /// A paired device usable for active actions. Uses the selection when it is
    /// paired, otherwise the best paired device (e.g. for drag-and-drop onto the
    /// menu bar icon). Returns nil when no paired device is available.
    var preferredActiveDevice: Device? {
        if let selected = selectedDevice, selected.connectionState == .paired {
            return selected
        }
        return selectableDevices.first { $0.connectionState == .paired }
    }

    func selectDevice(_ deviceId: String?) {
        guard let deviceId else { return }
        if devices[deviceId] != nil {
            selectedDeviceId = deviceId
        } else {
            reconcileSelectedDevice()
        }
    }

    /// Keeps the existing selection when the device still exists; otherwise
    /// picks the best available device (connected paired first).
    @discardableResult
    func reconcileSelectedDevice() -> String? {
        if let id = selectedDeviceId, devices[id] != nil { return id }
        let fallback = selectableDevices.first?.id
        if selectedDeviceId != fallback {
            selectedDeviceId = fallback
        }
        return selectedDeviceId
    }

    private func syncPendingPairRequests() {
        pendingPairRequests = pairingState.pendingOutgoingDeviceIds
    }

    private var inWakeRecoveryWindow: Bool {
        if let until = wakeRecoveryUntil {
            return Date() < until
        }
        return false
    }

    func start() {
        KLog.log("[DeviceManager] Starting...")

        // Start TCP server first (claims the port)
        tcpServer.onIncomingConnection = { [weak self] fd, host in
            self?.handleIncomingSocket(fd: fd, host: host)
        }
        tcpServer.start(preferredPort: Config.shared.tcpPort)
        Config.shared.tcpPort = tcpServer.actualPort

        // Start UDP discovery
        udpDiscovery.onIdentityReceived = { [weak self] packet, host in
            self?.handleDiscoveredIdentity(packet: packet, host: host)
        }
        udpDiscovery.startListening(port: Config.udpPort)

        // Load paired devices BEFORE broadcasting, so Tailscale pre-assign can find them
        loadPairedDevices()
        reconcileSelectedDevice()

        // Cache contacts when access already exists; never prompts at startup.
        ContactsService.shared.start()

        // Broadcast identity periodically
        broadcastIdentity()
        startBroadcastTimer()

        // Monitor network changes (WiFi switch, VPN connect, etc.)
        networkMonitor = NWPathMonitor()
        networkMonitor?.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self = self else { return }
                let hasWiFi = path.availableInterfaces.contains { $0.type == .wifi }
                KLog.log("[Network] Path changed — status=\(path.status), wifi=\(hasWiFi)")

                // Debounce: cancel any pending network reaction, wait 2s for stability.
                // macOS fires rapid bursts of path changes during WiFi switches —
                // without debouncing, each triggers reconnection attempts that cascade-fail.
                self.networkDebounceTask?.cancel()
                self.networkDebounceTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000) // 2 seconds
                    guard !Task.isCancelled else { return }

                    if !hasWiFi {
                        self.disconnectNonReachableConnections()
                    }

                    if path.status == .satisfied {
                        // A recovered/new network invalidates prior handshake failures,
                        // so drop the accumulated backoff before retrying.
                        self.reconnectPolicies.removeAll()
                        self.broadcastIdentity()
                        if !self.inWakeRecoveryWindow {
                            self.reconnectPairedDevices()
                        }
                    }
                }
            }
        }
        networkMonitor?.start(queue: DispatchQueue(label: "network-monitor"))

        // Observe sleep/wake to force immediate reconnection on wake
        willSleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                KLog.log("[DeviceManager] System going to sleep — shutting down")
                self.isAsleep = true
                self.broadcastTimer?.invalidate()
                self.broadcastTimer = nil
                self.networkDebounceTask?.cancel()
                // Stop local input capture before sleep so no tap or forwarding
                // survives the suspend.
                InputCaptureController.stopAllActiveControllers()
                self.restartTransportServices(stopOnly: true)
                for (_, conn) in self.connections {
                    let fd = conn.fd
                    if fd >= 0 { Darwin.shutdown(fd, SHUT_RDWR) }
                    conn.disconnect()
                }
            }
        }

        sleepWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                KLog.log("[DeviceManager] System woke from sleep — reconnecting")
                self.forceDisconnectAll()
                CertificateManager.shared.invalidateCache()
                self.restartTransportServices()
                self.isAsleep = false
                self.wakeRecoveryUntil = Date().addingTimeInterval(30)

                self.startBroadcastTimer()

                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self.broadcastIdentity()

                for attempt in 1...12 {
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    let connected = self.connections.values.contains { $0.running && $0.tlsEstablished }
                    if connected {
                        self.wakeRecoveryUntil = nil
                        break
                    }

                    if self.inWakeRecoveryWindow {
                        KLog.log("[DeviceManager] Wake retry \(attempt) — discovery phase")
                        self.broadcastIdentity()
                        continue
                    }

                    KLog.log("[DeviceManager] Wake retry \(attempt) — fallback direct reconnect")
                    self.broadcastIdentity()
                    self.reconnectPairedDevices(force: true)
                }

                self.wakeRecoveryUntil = nil
            }
        }

        KLog.log("[DeviceManager] Started on port \(Config.shared.tcpPort)")
    }

    private func startBroadcastTimer() {
        broadcastTimer?.invalidate()
        broadcastTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                // Do NOT re-announce while a paired session is healthy. KDE Connect's
                // peers treat every discovered identity as a connect trigger and reset
                // their link (Android's LanLinkProvider does not check for an existing
                // link before connecting). A fixed 15s broadcast therefore tears down
                // and rebuilds the TLS session every cycle. Standard KDE Connect only
                // announces on start and on network changes. When the session drops we
                // broadcast again (see handleDisconnection) to trigger reconnection.
                if !self.hasActivePairedConnection {
                    self.broadcastIdentity()
                }
                if !self.inWakeRecoveryWindow {
                    self.reconnectPairedDevices()
                }
            }
        }
    }

    /// True while at least one paired device has a live, TLS-established connection.
    private var hasActivePairedConnection: Bool {
        tlsEstablishedDeviceIds.contains { Config.shared.isPaired(deviceId: $0) }
    }

    func broadcastIdentity() {
        guard !isAsleep else { return }
        let identity = NetworkPacket.identityPacket()
        udpDiscovery.broadcast(packet: identity)

        // Direct connect to Tailscale/VPN IP — only for non-LAN IPs (100.x.x.x etc.)
        // Decide with a live session, not with the UI's `.paired` flag (finding A3):
        // `.paired` is derived from the stored certificate and can stay stuck with no
        // socket, which used to stop every tailnet dial.
        let tailscaleIP = Config.shared.tailscaleIP
        if !tailscaleIP.isEmpty && tailscaleIP.hasPrefix("100.") {
            if !hasLivePairedPhoneConnection {
                connectDirectToHost(
                    host: tailscaleIP,
                    port: directConnectTargetPort(for: tailscaleIP),
                    announcesFailure: false
                )
            }
        }
    }

    /// True while a paired phone has a live, TLS-established connection on any route.
    private var hasLivePairedPhoneConnection: Bool {
        livePairedPhoneConnection != nil
    }

    /// The live, TLS-established connection to a paired phone, if any.
    private var livePairedPhoneConnection: KDEConnection? {
        connections.values.first { conn in
            guard conn.running, conn.tlsEstablished, let deviceId = conn.remoteDeviceId else { return false }
            guard let device = devices[deviceId] else { return false }
            return device.type == "phone" && Config.shared.isPaired(deviceId: deviceId)
        }
    }

    /// TCP port for direct dials: the port learned from discovery when the paired phone
    /// is known (finding A4), otherwise the KDE Connect default. When several phones are
    /// paired, prefer the one whose saved IP matches the host we are dialing.
    private func directConnectTargetPort(for host: String? = nil) -> UInt16 {
        let pairedPhones = devices.values.filter {
            Config.shared.isPaired(deviceId: $0.id) && $0.type == "phone"
        }
        let device = host.flatMap { host in
            pairedPhones.first { Config.shared.savedDeviceIP(for: $0.id) == host }
        } ?? (pairedPhones.count == 1 ? pairedPhones.first : nil)
        return DirectConnectPort.resolve(learnedPort: device?.tcpPort ?? 0)
    }

    /// Actively reconnect to paired devices using their last known IP.
    /// Called on wake and after network changes — don't wait for the phone to hear our broadcast.
    private func reconnectPairedDevices(force: Bool = false) {
        guard !isAsleep else { return }
        guard force || !inWakeRecoveryWindow else { return }

        for device in devices.values where Config.shared.isPaired(deviceId: device.id) {
            // Skip if already connected
            if let conn = connections[device.id], conn.running {
                continue
            }

            // Throttle reconnect attempts with exponential backoff on TLS failures.
            // After wake, multiple triggers can overlap (wake task, path monitor,
            // broadcast timer). Consecutive TLS failures (phone locked/Dozing) use
            // increasing intervals: 20s, 40s, 80s, 160s, up to 300s max. Transport
            // failures (Tailscale down, TCP timeout) don't escalate (finding A2).
            let policy = reconnectPolicies[device.id] ?? ReconnectPolicy()
            if let lastAttempt = lastReconnectAttemptTime[device.id],
               Date().timeIntervalSince(lastAttempt) < policy.interval {
                continue
            }

            // Try last known IP
            if let ip = Config.shared.savedDeviceIP(for: device.id), !ip.isEmpty {
                lastReconnectAttemptTime[device.id] = Date()
                // Use the TCP port learned from discovery when available — a phone whose
                // TCP stack moved it off 1716 (e.g. 1716 busy on a previous crash) is
                // undialable if we always assume the default port.
                let port = DirectConnectPort.resolve(learnedPort: device.tcpPort)
                KLog.log("[DeviceManager] Reconnecting to \(device.name) at \(ip):\(port)")
                // Reconnect via device-bound outgoing flow so remoteDeviceId is known
                // before early post-TLS packets arrive.
                connectOutgoing(device: device, host: ip, port: port)
            }
        }
    }

    // MARK: - Connection Health

    // No app-level health check and no health timer. TCP keepalive detects dead peers;
    // the profile is chosen per route in KDEConnection.enableKeepAlive(for:) (finding A7):
    // 30/10/3 for LAN (~60s detection, inside the 75s failover budget) and 60/15/4 for
    // Tailscale, so a dozing phone is not woken every few seconds. An app-level
    // isSocketAlive() poll adds nothing (getsockopt(SO_ERROR) can't see half-open
    // connections) and idle-timeout disconnects cause spurious reconnects when the
    // phone is locked/Dozing. KDE Connect desktop ships without one either.

    // MARK: - UDP Discovery Handler

    private func handleDiscoveredIdentity(packet: NetworkPacket, host: String) {
        guard !isAsleep else { return }
        guard packet.type == "kdeconnect.identity" else { return }
        guard let deviceId = packet.body["deviceId"]?.value as? String, !deviceId.isEmpty else { return }
        guard deviceId != Config.shared.deviceId else { return }

        let deviceName = packet.body["deviceName"]?.value as? String ?? "Unknown"
        let deviceType = packet.body["deviceType"]?.value as? String ?? "phone"
        let tcpPort: Int
        if let rawPort = packet.body["tcpPort"]?.value {
            guard let parsedPort = IdentityFieldParser.parsePort(rawPort) else {
                KLog.log("[Discovery] Invalid tcpPort value from \(deviceName), ignoring")
                return
            }
            tcpPort = parsedPort
        } else {
            tcpPort = Int(Config.minPort)
        }

        // UDP discovery is unauthenticated. Never let it disconnect or replace an
        // existing authenticated or in-progress connection for this device or host.
        if connectingDeviceIds.contains(deviceId) { return }
        if connections.values.contains(where: {
            ($0.remoteDeviceId == deviceId || $0.host == host) && $0.running
        }) {
            return
        }

        // Validate tcpPort is within valid range (prevents crash from malicious identity)
        guard let safePort = UInt16(exactly: tcpPort), safePort >= Config.minPort, safePort <= Config.maxPort else {
            KLog.log("[Discovery] Invalid tcpPort \(tcpPort) from \(deviceName), ignoring")
            return
        }

        // Discovery identity is provisional: update only in-memory display metadata.
        // Device name/type are persisted only after TLS pin authentication or pairing.
        let device = getOrCreateDevice(id: deviceId, name: deviceName, type: deviceType)
        device.tcpPort = safePort
        if !Config.shared.isPaired(deviceId: deviceId) {
            // Discovery identity is unauthenticated: update in-memory gating only,
            // never persist capabilities for paired behavior from UDP broadcasts.
            device.applyRemoteCapabilities(RemoteCapabilities.parse(identityBody: packet.body.mapValues { $0.value }))
        }
        if device.connectionState == .disconnected {
            self.updateDeviceState(device, to: .discovered)
        }

        KLog.log("[Discovery] Found: \(deviceName) at \(host):\(safePort)")
        connectOutgoing(device: device, host: host, port: safePort)
    }

    // MARK: - Incoming TCP Connection

    private let maxConnections = 50

    private func handleIncomingSocket(fd: Int32, host: String) {
        if isAsleep {
            Darwin.close(fd)
            return
        }
        // Reject if too many concurrent connections (prevents resource exhaustion)
        if connections.count >= maxConnections {
            KLog.log("[TCP] Connection limit reached (\(maxConnections)), rejecting from \(host)")
            Darwin.close(fd)
            return
        }

        // Connection replacement rules:
        // - Running paired-authorized sessions are NEVER displaced by an unauthenticated
        //   incoming socket; the new connection must pass TLS pin validation first.
        // - Unauthenticated / unpaired in-progress connections and unpaired candidates can
        //   be replaced (phone reconnects TCP during pairing; break outgoing races).
        // - Stale sockets or not-running entries are cleaned up.

        for (key, conn) in connections {
            // Match by host: if the incoming is from the same IP as an existing connection,
            // evaluate replacement rules. We can't match by deviceId for incoming connections
            // since identity hasn't arrived yet.
            guard conn.host == host else { continue }

            let deviceId = conn.remoteDeviceId
            let isPairedAuthorized = conn.peerAuthorizationState.isPairedAuthorized

            if conn.running {
                if !conn.tlsEstablished
                    || (conn.peerAuthorizationState.isAuthorized && !isPairedAuthorized) {
                    KLog.log("[TCP] Replacing in-progress/unpaired connection from \(host) (fd=\(conn.fd))")
                    conn.disconnect()
                    connections.removeValue(forKey: key)
                    if let devId = deviceId, !isPairedAuthorized {
                        tlsEstablishedDeviceIds.remove(devId)
                    }
                    continue
                }
                if isSocketAlive(conn.fd) {
                    // Keep the active session; the new socket has to authenticate in parallel.
                    continue
                }
                KLog.log("[TCP] Replacing stale connection from \(host) (fd=\(conn.fd))")
                conn.disconnect()
                connections.removeValue(forKey: key)
                if let devId = deviceId, !isPairedAuthorized {
                    tlsEstablishedDeviceIds.remove(devId)
                }
                continue
            }

            // Connection not running → dead, replace it
            KLog.log("[TCP] Replacing dead connection from \(host)")
            connections.removeValue(forKey: key)
            if let devId = deviceId, !isPairedAuthorized {
                tlsEstablishedDeviceIds.remove(devId)
            }
        }

        let conn = KDEConnection(fd: fd, host: host, port: 0, isIncoming: true)
        conn.localDeviceId = Config.shared.deviceId
        conn.cachedIdentityData = NetworkPacket.identityPacket().serialize()
        let localDeviceId = Config.shared.deviceId
        conn.evaluatePeerAtHandshake = { peerCertData, provisionalIdentity in
            DeviceManager.handshakeAuthorizationDecision(
                candidateDeviceId: provisionalIdentity?.body["deviceId"]?.value as? String,
                localDeviceId: localDeviceId,
                peerCertificateData: peerCertData
            )
        }

        let tempKey = "incoming_\(fd)"
        connections[tempKey] = conn

        conn.onIdentityReceived = { [weak self, weak conn] packet in
            guard let self = self, let conn = conn else { return }
            _ = self.handleConnectionIdentity(packet: packet, conn: conn)
        }

        conn.onTLSReady = { [weak self, weak conn] in
            guard let self = self, let conn = conn else { return }
            guard let deviceId = conn.remoteDeviceId else {
                KLog.log("[Link] TLS ready but no remote ID yet")
                return
            }
            _ = self.finalizeConnection(deviceId: deviceId, conn: conn)
        }

        conn.onPacketReceived = { [weak self, weak conn] packet in
            guard let conn = conn else { return }
            self?.handlePacket(packet, fromConnection: conn)
        }

        conn.onDisconnected = { [weak self, weak conn] in
            guard let self = self, let conn = conn else { return }
            self.handleDisconnection(conn: conn)
        }

        conn.startIncoming()

        // Timeout: if identity hasn't arrived in 10 seconds, clean up orphan connection
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak conn] in
            guard let self = self else { return }
            if self.connections[tempKey] != nil {
                KLog.log("[TCP] Incoming connection from \(host) timed out waiting for identity, cleaning up")
                conn?.disconnect()
                self.connections.removeValue(forKey: tempKey)
            }
        }
    }

    // MARK: - Outgoing Connection

    private func connectOutgoing(device: Device, host: String, port: UInt16) {
        guard !connectingDeviceIds.contains(device.id) else { return }
        guard device.connectionState != .paired || connections[device.id] == nil else { return }
        if connections.values.contains(where: { $0.remoteDeviceId == device.id && $0.running }) { return }

        connectingDeviceIds.insert(device.id)

        let conn = KDEConnection(host: host, port: port, isIncoming: false)
        conn.remoteDeviceId = device.id
        conn.connectionTargetDeviceId = device.id
        conn.cachedIdentityData = NetworkPacket.identityPacket().serialize()
        let targetDeviceId = device.id
        let localDeviceId = Config.shared.deviceId
        conn.evaluatePeerAtHandshake = { peerCertData, _ in
            DeviceManager.handshakeAuthorizationDecision(
                candidateDeviceId: targetDeviceId,
                localDeviceId: localDeviceId,
                peerCertificateData: peerCertData
            )
        }
        // Pending attempts use a unique temp key until certificate validation succeeds.
        let attemptKey = "outgoing_\(device.id)_\(UUID().uuidString)"
        connections[attemptKey] = conn

        conn.onTLSReady = { [weak self, weak conn] in
            guard let self = self, let conn = conn else { return }
            self.connectingDeviceIds.remove(device.id)
            _ = self.finalizeConnection(deviceId: device.id, conn: conn)
        }

        conn.onIdentityReceived = { [weak self, weak conn] packet in
            guard let self = self, let conn = conn else { return }
            _ = self.handleConnectionIdentity(packet: packet, conn: conn, expectedDeviceId: device.id)
        }

        conn.onPacketReceived = { [weak self, weak conn] packet in
            guard let self = self, let conn = conn else { return }
            self.handlePacket(packet, fromConnection: conn)
        }

        conn.onDisconnected = { [weak self, weak conn] in
            guard let self = self, let conn = conn else { return }
            self.connectingDeviceIds.remove(device.id)
            self.handleDisconnection(conn: conn)
        }

        conn.connectAndRun()
    }

    // MARK: - Direct Host Connection (Tailscale/VPN)

    /// Connect directly to a host by IP — creates a full KDEConnection with TLS handshake.
    /// Used for Tailscale/VPN where UDP broadcast doesn't work.
    /// Unlike the old fire-and-close approach, this keeps the socket open for the full protocol.
    private func connectDirectToHost(host: String, port: UInt16, announcesFailure: Bool = true) {
        // Already have a running connection to this host? Skip.
        for (_, conn) in connections {
            if conn.host == host && conn.running {
                KLog.log("[DirectConnect] Skipped \(host) — already connected")
                directConnectTracker.noteConnected(
                    host: host,
                    deviceName: conn.remoteDeviceId.flatMap { devices[$0]?.name } ?? host
                )
                syncDirectConnectStatus()
                return
            }
        }

        // Don't stack sockets. A user click while a background probe is in flight
        // promotes that attempt (the click must never be silenced); an automatic
        // broadcast just skips.
        if directConnectTracker.isConnecting(host: host) {
            if announcesFailure && directConnectTracker.promoteCurrent(host: host) {
                KLog.log("[DirectConnect] Promoted in-flight attempt to \(host) to user-initiated")
                syncDirectConnectStatus()
            } else {
                KLog.log("[DirectConnect] Skipped \(host) — attempt already in progress")
            }
            return
        }

        // Pre-assign deviceId for Tailscale/VPN connections where the phone won't
        // send its identity. Strategy: find a paired phone-type device that isn't
        // already connected via another route.
        let preAssignedDeviceId: String?
        let pairedPhones = devices.values.filter {
            Config.shared.isPaired(deviceId: $0.id) && $0.type == "phone"
        }
        if pairedPhones.count == 1 {
            let phone = pairedPhones[0]
            // Only pre-assign if this phone isn't already connected
            if let existingConn = connections[phone.id], existingConn.running, existingConn.tlsEstablished {
                preAssignedDeviceId = nil
            } else {
                preAssignedDeviceId = phone.id
            }
        } else {
            preAssignedDeviceId = nil
        }

        // Unique key per attempt (finding A1). The old `direct_<host>` key was reused,
        // so an older attempt's timeout could remove/disconnect the newer one.
        let attempt = directConnectTracker.begin(host: host, port: port, announcesFailure: announcesFailure)
        let tempKey = attempt.key
        syncDirectConnectStatus()

        KLog.log("[DirectConnect] Initiating full connection to \(host):\(port) (attempt \(attempt.id.uuidString.prefix(8)))")

        let conn = KDEConnection(host: host, port: port, isIncoming: false)

        // Address the connection packet to the paired device we are dialing when known.
        let savedTargetDeviceId = devices.values.first {
            Config.shared.isPaired(deviceId: $0.id) && Config.shared.savedDeviceIP(for: $0.id) == host
        }?.id
        let candidateDeviceId = preAssignedDeviceId ?? savedTargetDeviceId
        conn.connectionTargetDeviceId = candidateDeviceId
        let localDeviceId = Config.shared.deviceId
        conn.evaluatePeerAtHandshake = { peerCertData, _ in
            DeviceManager.handshakeAuthorizationDecision(
                candidateDeviceId: candidateDeviceId,
                localDeviceId: localDeviceId,
                peerCertificateData: peerCertData
            )
        }

        // Pre-assign deviceId if we only have one paired device (Tailscale/VPN)
        if let devId = preAssignedDeviceId {
            conn.remoteDeviceId = devId
            KLog.log("[DirectConnect] Pre-assigned deviceId \(devId) for \(host)")
        }

        conn.cachedIdentityData = NetworkPacket.identityPacket().serialize()
        connections[tempKey] = conn

        conn.onIdentityReceived = { [weak self, weak conn] packet in
            guard let self = self, let conn = conn else { return }
            guard self.directConnectTracker.isCurrent(attempt) else {
                KLog.log("[DirectConnect] Ignoring identity on stale attempt to \(host)")
                conn.disconnect()
                return
            }
            let finalized = self.handleConnectionIdentity(
                packet: packet,
                conn: conn,
                expectedDeviceId: conn.connectionTargetDeviceId
            )
            if finalized, let deviceId = conn.remoteDeviceId {
                self.directConnectTracker.markConnected(
                    attempt,
                    deviceName: self.devices[deviceId]?.name ?? deviceId
                )
                self.syncDirectConnectStatus()
            }
        }

        conn.onTLSReady = { [weak self, weak conn] in
            guard let self = self, let conn = conn else { return }
            guard self.directConnectTracker.isCurrent(attempt) else {
                KLog.log("[DirectConnect] Ignoring TLS ready on stale attempt to \(host)")
                conn.disconnect()
                return
            }
            guard let deviceId = conn.remoteDeviceId else {
                // Normal for outgoing: identity arrives over TLS after handshake;
                // handleConnectionIdentity(finalize) runs when the identity arrives.
                return
            }
            let finalized = self.finalizeConnection(deviceId: deviceId, conn: conn)
            if finalized {
                self.directConnectTracker.markConnected(attempt, deviceName: self.devices[deviceId]?.name ?? deviceId)
                self.syncDirectConnectStatus()
            }
        }

        conn.onPacketReceived = { [weak self, weak conn] packet in
            guard let conn = conn else { return }
            self?.handlePacket(packet, fromConnection: conn)
        }

        conn.onDisconnected = { [weak self, weak conn] in
            guard let self = self, let conn = conn else { return }
            // Only this attempt may report failure; a stale callback must not flip the
            // UI while a newer attempt is handshaking (finding A1 + A6).
            if self.directConnectTracker.markFailed(attempt) {
                self.syncDirectConnectStatus()
            }
            self.handleDisconnection(conn: conn)
        }

        conn.connectAndRun()

        // Timeout: if TLS/identity hasn't arrived in 15 seconds, clean up THIS attempt.
        // The tracker refuses to act when a newer attempt superseded it (finding A1).
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self, weak conn] in
            guard let self = self else { return }
            guard self.directConnectTracker.cleanupTimeout(attempt) == .disconnect else { return }
            KLog.log("[DirectConnect] Connection to \(host) timed out waiting for identity, cleaning up")
            conn?.disconnect()
            self.connections.removeValue(forKey: tempKey)
            self.syncDirectConnectStatus()
        }
    }

    private func syncDirectConnectStatus() {
        let newStatus = directConnectTracker.status
        guard newStatus != directConnectStatus else { return }
        directConnectStatus = newStatus
        // Observability for manual E2E: the panels are now driven by this value.
        KLog.log("[DirectConnect] status → \(String(describing: newStatus))")
    }

    // MARK: - Connection Authorization and Finalization

    /// Nonisolated handshake verifier: resolves pairing status and pinned cert from
    /// the pin store without touching `DeviceManager` state from the connection queue.
    nonisolated private static func handshakeAuthorizationDecision(
        candidateDeviceId: String?,
        localDeviceId: String?,
        peerCertificateData: Data?
    ) -> PeerAuthorizationDecision {
        guard let deviceId = candidateDeviceId, !deviceId.isEmpty else {
            return .awaitIdentity
        }
        let isPaired = Config.isDevicePaired(deviceId: deviceId)
        let stored = isPaired ? Config.loadPairedDeviceCertificate(id: deviceId) : nil
        return ConnectionAdmissionPolicy.decision(
            peerCertificate: peerCertificateData,
            deviceId: deviceId,
            localDeviceId: localDeviceId,
            isPaired: isPaired,
            storedCertificate: stored
        )
    }

    /// Validates the connection's peer certificate against the pin store and
    /// authorizes (or rejects) the connection. Never mutates device/connection maps
    /// except for cleanup on rejection.
    @discardableResult
    private func authorizeConnection(_ conn: KDEConnection, deviceId: String) -> Bool {
        let isPaired = Config.shared.isPaired(deviceId: deviceId)
        let stored = isPaired ? Config.shared.loadPairedDeviceCert(id: deviceId) : nil
        let peerData = conn.getPeerCertificate().map { SecCertificateCopyData($0) as Data }
        let decision = ConnectionAdmissionPolicy.decision(
            peerCertificate: peerData,
            deviceId: deviceId,
            localDeviceId: Config.shared.deviceId,
            isPaired: isPaired,
            storedCertificate: stored
        )
        switch decision {
        case .authorizedPaired(let id), .authorizedUnpaired(let id):
            conn.authorizePeer(decision.state)
            return id == deviceId
        case .awaitIdentity:
            return false
        case .rejected(let reason):
            rejectConnection(conn, deviceId: deviceId, reason: reason)
            return false
        }
    }

    /// Reject a connection at the trust boundary: fail closed, remove every
    /// connection-map entry pointing at it, clear device association/plugins only
    /// if they belonged to this connection, and never touch an existing live session.
    private func rejectConnection(
        _ conn: KDEConnection,
        deviceId: String?,
        reason: PeerAuthorizationRejectReason
    ) {
        KLog.log("[Security] Rejected connection from \(conn.host): \(reason.logLabel)", level: .warn)
        var affectedDeviceIds = Set(devices.values.filter { $0.kdeConn === conn }.map(\.id))
        if let deviceId { affectedDeviceIds.insert(deviceId) }
        conn.rejectPeerAuthorization(reason)
        for (key, existing) in connections where existing === conn {
            connections.removeValue(forKey: key)
        }
        for id in affectedDeviceIds {
            guard let device = devices[id], device.kdeConn === conn else { continue }
            TransferManager.shared.cancelTransfers(forDevice: id)
            stopAllPlugins(for: device, disconnecting: true)
            device.plugins.removeAll()
            device.kdeConn = nil
            tlsEstablishedDeviceIds.remove(id)
            if !hasLiveConnection(for: id, excluding: conn) {
                updateDeviceState(device, to: .disconnected)
            }
        }
        conn.disconnect()
    }

    /// Discard a duplicate connection without disturbing the active session.
    private func discardConnection(_ conn: KDEConnection) {
        for (key, existing) in connections where existing === conn {
            connections.removeValue(forKey: key)
        }
        conn.disconnect()
    }

    /// Process a peering identity (pre-TLS authorized or over TLS). Validates the
    /// peer certificate/deviceId BEFORE any state mutation and persists name/type
    /// only for an authenticated paired peer (or on explicit pairing completion).
    @discardableResult
    private func handleConnectionIdentity(
        packet: NetworkPacket,
        conn: KDEConnection,
        expectedDeviceId: String? = nil
    ) -> Bool {
        guard packet.type == "kdeconnect.identity",
              let deviceId = packet.body["deviceId"]?.value as? String,
              !deviceId.isEmpty else {
            return false
        }
        guard deviceId != Config.shared.deviceId else {
            rejectConnection(conn, deviceId: nil, reason: .selfIdentity)
            return false
        }
        if let expected = expectedDeviceId, !expected.isEmpty, expected != deviceId {
            rejectConnection(conn, deviceId: deviceId, reason: .identityMismatch)
            return false
        }

        let existingState = conn.peerAuthorizationState
        if existingState.isAuthorized {
            guard existingState.authorizes(deviceId: deviceId) else {
                rejectConnection(conn, deviceId: deviceId, reason: .identityMismatch)
                return false
            }
            if Config.shared.isPaired(deviceId: deviceId),
               !existingState.authorizesPairedSession(deviceId: deviceId) {
                guard authorizeConnection(conn, deviceId: deviceId) else { return false }
            }
        } else {
            guard authorizeConnection(conn, deviceId: deviceId) else { return false }
        }

        conn.remoteDeviceId = deviceId
        let name = packet.body["deviceName"]?.value as? String ?? devices[deviceId]?.name ?? "Unknown"
        let type = packet.body["deviceType"]?.value as? String ?? "phone"
        let isPaired = Config.shared.isPaired(deviceId: deviceId)
        let isPairedAuthorized = conn.peerAuthorizationState.authorizesPairedSession(deviceId: deviceId)

        let device = getOrCreateDevice(id: deviceId, name: name, type: type)
        if isPaired && isPairedAuthorized {
            // Authenticated pinned peer: safe to refresh in-memory and persisted metadata.
            if device.name != name { device.name = name }
            if device.type != type { device.type = type }
            Config.shared.saveDeviceName(name, for: deviceId)
            Config.shared.saveDeviceType(type, for: deviceId)
        } else if !isPaired {
            // Pairing candidate: in-memory display only, never persist name/type.
            if device.name != name { device.name = name }
            if device.type != type { device.type = type }
            if device.connectionState == .disconnected {
                updateDeviceState(device, to: .discovered)
            }
        }

        applyIdentityCapabilities(
            packet: packet,
            to: device,
            isPaired: isPaired,
            isPairedAuthorized: isPairedAuthorized
        )

        guard conn.tlsEstablished else { return false }
        return finalizeConnection(deviceId: deviceId, conn: conn)
    }

    /// Refreshes remote capabilities from a validated identity. Paired,
    /// certificate-authorized identities are persisted and trigger a plugin
    /// reload when a live session changes capabilities; unpaired candidates
    /// are updated in memory only (never trusted for persisted paired behavior).
    private func applyIdentityCapabilities(
        packet: NetworkPacket,
        to device: Device,
        isPaired: Bool,
        isPairedAuthorized: Bool
    ) {
        let capabilities = RemoteCapabilities.parse(identityBody: packet.body.mapValues { $0.value })
        guard capabilities.known else { return }
        if isPaired && isPairedAuthorized {
            let changed = device.applyRemoteCapabilities(capabilities, persist: true)
            if changed, device.connectionState == .paired, device.kdeConn?.running == true {
                reloadPlugins(for: device.id)
            }
        } else if !isPaired {
            device.applyRemoteCapabilities(capabilities)
        }
    }

    /// Validates TLS + peer certificate authorization BEFORE inserting any
    /// connection/tlsEstablished/device.kdeConn/plugin state. On rejection all
    /// entries are cleaned up and nothing is dispatched.
    @discardableResult
    private func finalizeConnection(deviceId: String, conn: KDEConnection) -> Bool {
        guard conn.running, conn.tlsEstablished else {
            rejectConnection(conn, deviceId: deviceId, reason: .missingPeerCertificate)
            return false
        }
        guard conn.remoteDeviceId == deviceId else {
            rejectConnection(conn, deviceId: deviceId, reason: .identityMismatch)
            return false
        }
        // Idempotent for an already finalized, authorized connection.
        if connections[deviceId] === conn,
           tlsEstablishedDeviceIds.contains(deviceId),
           devices[deviceId]?.kdeConn === conn {
            return conn.peerAuthorized
        }

        let isPaired = Config.shared.isPaired(deviceId: deviceId)
        let storedCertData = isPaired ? Config.shared.loadPairedDeviceCert(id: deviceId) : nil
        let peerCertData = conn.getPeerCertificate().map { SecCertificateCopyData($0) as Data }
        let securityDecision = ConnectionSecurityPolicy.evaluate(
            isPaired: isPaired,
            storedCertificate: storedCertData,
            peerCertificate: peerCertData
        )
        guard securityDecision.isAllowed else {
            let reason: PeerAuthorizationRejectReason
            switch securityDecision {
            case .rejectMissingStoredCertificate: reason = .missingStoredCertificate
            case .rejectMissingPeerCertificate: reason = .missingPeerCertificate
            case .rejectCertificateMismatch: reason = .certificateMismatch
            default: reason = .certificateMismatch
            }
            rejectConnection(conn, deviceId: deviceId, reason: reason)
            return false
        }
        let connectionAuth = conn.peerAuthorizationState
        if isPaired {
            guard securityDecision.authorizesPairedSession,
                  connectionAuth.authorizesPairedSession(deviceId: deviceId) else {
                rejectConnection(conn, deviceId: deviceId, reason: .certificateMismatch)
                return false
            }
        } else {
            guard connectionAuth.authorizes(deviceId: deviceId) else {
                rejectConnection(conn, deviceId: deviceId, reason: .identityMismatch)
                return false
            }
        }

        // If another authenticated, finalized connection to this device is live and
        // reachable, keep it and discard the duplicate without touching device state.
        if let existing = connections[deviceId], existing !== conn, existing.running,
           tlsEstablishedDeviceIds.contains(deviceId), existing.peerAuthorized {
            let existingReachable: Bool
            if existing.host.hasPrefix("100.") {
                existingReachable = true
            } else {
                let existingSubnet = subnetPrefix(existing.host)
                existingReachable = getCurrentLocalIPs().contains { self.subnetPrefix($0) == existingSubnet }
            }
            if existingReachable {
                KLog.log("[Link] Already have active connection to \(deviceId), discarding duplicate")
                discardConnection(conn)
                return false
            }
            KLog.log("[Link] Existing connection to \(deviceId) is unreachable, replacing with validated connection")
        }

        // Commit connection state only now that certificate + identity validation passed.
        if let existing = connections[deviceId], existing !== conn {
            KLog.log("[Link] Replacing dead connection to \(deviceId)")
            existing.disconnect()
            tlsEstablishedDeviceIds.remove(deviceId)
        }
        for (key, existing) in connections where existing === conn && key != deviceId {
            connections.removeValue(forKey: key)
        }
        connections[deviceId] = conn
        tlsEstablishedDeviceIds.insert(deviceId)
        connectingDeviceIds.remove(deviceId)
        lastReconnectAttemptTime.removeValue(forKey: deviceId)
        reconnectPolicies.removeValue(forKey: deviceId)

        let device = getOrCreateDevice(
            id: deviceId,
            name: devices[deviceId]?.name ?? Config.shared.savedDeviceName(for: deviceId) ?? deviceId
        )
        device.kdeConn = conn

        if isPaired {
            self.updateDeviceState(device, to: .paired)
            // A finalized link of any route proves the phone is reachable. Publish it so
            // the Connect-by-IP panel never keeps a stale Failed (A6). Keeps the direct
            // attempt entry so its later drop can still report Failed.
            directConnectTracker.publishConnected(host: conn.host, deviceName: device.name)
            syncDirectConnectStatus()
            initializePlugins(for: device)
            let batteryRequest = NetworkPacket(type: "kdeconnect.battery.request", body: ["request": AnyCodable(true)])
            device.send(batteryRequest)
            notifyPluginsDeviceReady(for: device)
            Config.shared.saveDeviceIP(conn.host, for: deviceId)
        } else {
            self.updateDeviceState(device, to: .discovered)
            // Unpaired sessions get no plugins and no persisted metadata.
        }

        KLog.log("[Link] Finalized connection to \(device.name) (\(deviceId))")

        // If we have a pending pair request for this device, re-send on the new connection
        // ONLY if enough time has passed since the last send (debounce) and capture the
        // peer certificate of the connection the request is sent on.
        if let pending = pairingState.pendingRequest(for: deviceId) {
            let timeSinceLastSend = lastPairRequestTime[deviceId].map { Date().timeIntervalSince($0) } ?? .infinity
            if timeSinceLastSend > 5 {
                guard let certData = conn.getPeerCertificate().map({ SecCertificateCopyData($0) as Data }) else {
                    KLog.log("[Pairing] Not re-sending pair request to \(device.name): no peer certificate")
                    return true
                }
                pairingState.recordOutgoingCertificate(deviceId: deviceId, certificate: certData)
                let ts = pending.timestamp
                let pairPacket = NetworkPacket.pairPacket(pair: true, timestamp: ts)
                device.send(pairPacket)
                lastPairRequestTime[deviceId] = Date()
                KLog.log("[Pairing] Re-sent pair request to \(device.name) on new connection (fd=\(conn.fd), ts=\(ts))")
            } else {
                KLog.log("[Pairing] Skipping re-send to \(device.name) — last sent \(String(format: "%.1f", timeSinceLastSend))s ago")
            }
        }
        return true
    }

    // MARK: - Network Failover

    /// Disconnect connections whose host IPs are no longer reachable.
    /// Called when WiFi drops — kills stale WiFi connections immediately
    /// so Tailscale can take over without waiting for TCP keepalive (2+ min).
    private func disconnectNonReachableConnections() {
        let currentIPs = getCurrentLocalIPs()
        guard !currentIPs.isEmpty else {
            // No IPs at all — disconnect everything
            for (_, conn) in connections where conn.running {
                KLog.log("[Network] No network — disconnecting \(conn.host)")
                conn.disconnect()
            }
            return
        }

        // Check if each connection's host is on a reachable subnet.
        // Private WiFi IPs (192.168.x.x, 10.x.x.x, 172.16-31.x.x) that don't match
        // any current interface subnet are likely stale.
        for (_, conn) in connections where conn.running {
            let connHost = conn.host

            // Tailscale IPs (100.x.x.x) — always reachable if Tailscale is up
            if connHost.hasPrefix("100.") { continue }

            // Check if any local IP shares a /24 subnet with the connection host
            let connSubnet = subnetPrefix(connHost)
            let reachable = currentIPs.contains { subnetPrefix($0) == connSubnet }

            if !reachable {
                KLog.log("[Network] Connection to \(connHost) is no longer reachable, disconnecting")
                conn.disconnect()
            }
        }
    }

    /// Force-disconnect ALL connections and clear internal state.
    /// Used on wake to ensure a clean slate — after sleep,
    /// TCP connections are stale regardless of subnet reachability.
    private func forceDisconnectAll() {
        for (_, conn) in connections {
            let fd = conn.fd
            if fd >= 0 { Darwin.shutdown(fd, SHUT_RDWR) }
            conn.disconnect()
        }
        connections.removeAll()
        tlsEstablishedDeviceIds.removeAll()
        connectingDeviceIds.removeAll()
        lastReconnectAttemptTime.removeAll()
        lastHeartbeatSent.removeAll()
        // Reset the reconnect backoff too — it accumulates on any teardown that never
        // reached TLS (including deliberate replacements and the sleep teardown). If it
        // survives a wake/network change, reconnectPairedDevices can stay throttled for
        // up to 300s and the device looks permanently stuck.
        reconnectPolicies.removeAll()
        for device in devices.values {
            TransferManager.shared.cancelTransfers(forDevice: device.id)
            let telPlugin = device.plugins["telephony"] as? TelephonyPlugin
            let batPlugin = device.plugins["battery"] as? BatteryPlugin
            let smsPlugin = device.plugins["sms"] as? SMSPlugin
            stopAllPlugins(for: device, disconnecting: true)
            if let telPlugin {
                if telPlugin.hasActiveCall { telPlugin.onCallEnded() }
                telPlugin.resetOnDisconnect()
            }
            if let batPlugin {
                batPlugin.resetOnDisconnect()
            }
            if let smsPlugin {
                smsPlugin.resetOnDisconnect()
            }
            device.kdeConn = nil
            if device.connectionState == .paired || device.connectionState == .discovered {
                updateDeviceState(device, to: .disconnected)
            }
        }
        InputEventController.shared.stopAllRemoteInput()
        InputCaptureController.stopAllActiveControllers()
    }

    /// Recreate UDP and TCP sockets after sleep/wake.
    /// macOS can leave listening sockets unusable across suspend/resume,
    /// so reconnect logic needs fresh transport endpoints before broadcasting.
    private func restartTransportServices(stopOnly: Bool = false) {
        udpDiscovery.stop()
        tcpServer.stop()

        guard !stopOnly else { return }

        tcpServer.start(preferredPort: Config.shared.tcpPort)
        Config.shared.tcpPort = tcpServer.actualPort
        udpDiscovery.startListening(port: Config.udpPort)
        KLog.log("[DeviceManager] Restarted transport services on port \(Config.shared.tcpPort)")
    }

    private func getCurrentLocalIPs() -> [String] {
        var ips = [String]()
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return ips }
        defer { freeifaddrs(ifaddr) }

        var ptr = firstAddr
        while true {
            let addr = ptr.pointee.ifa_addr.pointee
            let flags = Int32(ptr.pointee.ifa_flags)
            if addr.sa_family == UInt8(AF_INET) && (flags & IFF_UP) != 0 {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(ptr.pointee.ifa_addr, socklen_t(addr.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                let ip = String(cString: hostname)
                if ip != "127.0.0.1" {
                    ips.append(ip)
                }
            }
            guard let next = ptr.pointee.ifa_next else { break }
            ptr = next
        }
        return ips
    }

    /// Returns first 3 octets of an IPv4 address for /24 subnet comparison
    private func subnetPrefix(_ ip: String) -> String {
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else { return ip }
        return "\(parts[0]).\(parts[1]).\(parts[2])"
    }

    // MARK: - Disconnection

    private func handleDisconnection(conn: KDEConnection) {
        let deviceId = conn.remoteDeviceId
        let deviceName = deviceId.flatMap { devices[$0]?.name } ?? "unknown"
        let reason = conn.endReason
        KLog.log("[Link] handleDisconnection called for \(deviceName) (deviceId=\(deviceId ?? "nil"), connRunning=\(conn.running), connFd=\(conn.fd), reason=\(String(describing: reason)))")
        if let id = deviceId {
            connectingDeviceIds.remove(id)
            lastHeartbeatSent.removeValue(forKey: id)

            // Only a real TLS handshake failure escalates the reconnect backoff (finding
            // A2). A TCP/Tailscale timeout is a transport problem and must not slow down
            // the LAN reconnect path. A finalized session that ended clears the counter.
            // `conn.tlsEstablished` is already reset by cleanupSSL() here, so use the
            // finalized-device set as the "session was healthy" marker.
            var policy = reconnectPolicies[id] ?? ReconnectPolicy()
            switch reason {
            case .tlsFailure:
                policy.recordTLSFailure()
                reconnectPolicies[id] = policy
                KLog.log("[Link] TLS failure #\(policy.tlsFailures) for \(deviceName) — next reconnect in \(Int(policy.interval))s")
            case .transportFailure:
                policy.recordTransportFailure()
                reconnectPolicies[id] = policy
                KLog.log("[Link] Transport failure #\(policy.transportFailures) for \(deviceName) — backoff unchanged (\(Int(policy.interval))s)")
            case .closed, .none:
                if tlsEstablishedDeviceIds.contains(id) {
                    reconnectPolicies.removeValue(forKey: id)
                }
            }

            // Only tear down device state if THIS conn is still the active one.
            // If connections[id] already points to a different (newer) conn, a replacement
            // is in progress — don't set the device to .disconnected or wipe tlsEstablished.
            // Without this guard, every 15s reconnect fires a spurious disconnect→reconnect
            // flash in the device list.
            if connections[id] === conn {
                connections.removeValue(forKey: id)
                // Capture whether TLS was established BEFORE clearing the set.
                // If TLS never happened (e.g. outgoing TCP connect was refused), the
                // device was never truly connected — don't flash it to .disconnected.
                let wasTLSEstablished = tlsEstablishedDeviceIds.remove(id) != nil

                if let device = devices[id] {
                    if wasTLSEstablished || device.connectionState == .paired {
                        // Real connection drop — stop and clear plugins, then reset state.
                        TransferManager.shared.cancelTransfers(forDevice: id)
                        let telPlugin = device.plugins["telephony"] as? TelephonyPlugin
                        let batPlugin = device.plugins["battery"] as? BatteryPlugin
                        let smsPlugin = device.plugins["sms"] as? SMSPlugin
                        stopAllPlugins(for: device, disconnecting: true)
                        if let telPlugin {
                            if telPlugin.hasActiveCall { telPlugin.onCallEnded() }
                            telPlugin.resetOnDisconnect()
                        }
                        if let batPlugin {
                            batPlugin.resetOnDisconnect()
                        }
                        if let smsPlugin {
                            smsPlugin.resetOnDisconnect()
                        }
                        // Don't clear pendingPairRequests on disconnect — the phone reconnects
                        // TCP mid-pair (normal behavior), and the reconnect carries pairing forward.
                        device.kdeConn = nil
                        device.batteryLevel = -1
                        device.batteryCharging = false
                        if !self.hasLiveConnection(for: id, excluding: conn) {
                            self.updateDeviceState(device, to: .disconnected)
                        }
                        PresenterWindowManager.shared.closeIfDevice(id)
                        self.devices[id] = device
                        // Periodic broadcast is suppressed while a session is healthy, so
                        // re-announce now that it dropped; this is what nudges the peer
                        // into reconnecting.
                        if !self.isAsleep && Config.shared.isPaired(deviceId: id) {
                            self.broadcastIdentity()
                        }
                    }
                    // else: outgoing failed before TLS (Connection refused, timeout, etc.)
                    // Keep device in .discovered state — phone will connect incoming shortly.
                }
            } else {
                KLog.log("[Link] Stale disconnect for \(id) — replacement connection active, skipping state change")
            }

            // A3: `.paired` is derived from the stored certificate, not from a socket.
            // If the device ends up paired with no live connection and no in-flight
            // attempt, report it as disconnected instead of leaving a session that does
            // not exist. Replacements and active dials keep `.paired` (no flapping).
            if let device = devices[id], device.connectionState == .paired,
               !hasLiveConnection(for: id, excluding: conn),
               !hasInFlightAttempt(for: id) {
                KLog.log("[Link] \(deviceName) left .paired with no live session — marking disconnected")
                updateDeviceState(device, to: .disconnected)
            }
        }
        // Clean up temp keys
        for (key, c) in connections where c === conn {
            connections.removeValue(forKey: key)
        }
        // Keep the "Connect by IP" panel honest (A6):
        // - a connected state follows the live route, and clears to idle when the last
        //   connection falls;
        // - a Failed for the *configured* direct IP never sticks while the phone is
        //   reachable through any route. Manual failures for other IPs remain visible.
        let liveConnection = livePairedPhoneConnection
        if case .connected(let statusHost, _) = directConnectStatus,
           !connections.values.contains(where: { $0.host == statusHost && $0.running }) {
            if let liveConnection, let deviceId = liveConnection.remoteDeviceId {
                directConnectTracker.publishConnected(
                    host: liveConnection.host,
                    deviceName: devices[deviceId]?.name ?? deviceId
                )
            } else {
                directConnectTracker.clearStatus(host: statusHost)
            }
            syncDirectConnectStatus()
        }
        if case .failed(let failedHost) = directConnectStatus,
           failedHost == Config.shared.tailscaleIP,
           let liveConnection, let deviceId = liveConnection.remoteDeviceId {
            directConnectTracker.publishConnected(
                host: liveConnection.host,
                deviceName: devices[deviceId]?.name ?? deviceId
            )
            syncDirectConnectStatus()
        }
        KLog.log("[Link] Disconnected from \(deviceId ?? "unknown")")
    }

    /// True while another connection (not `conn`) to `deviceId` is running.
    private func hasLiveConnection(for deviceId: String, excluding conn: KDEConnection) -> Bool {
        connections.values.contains { $0 !== conn && $0.remoteDeviceId == deviceId && $0.running }
    }

    /// True while reconnect logic is actively trying to reach `deviceId` anyway.
    private func hasInFlightAttempt(for deviceId: String) -> Bool {
        if connectingDeviceIds.contains(deviceId) { return true }
        if connections.values.contains(where: { $0.remoteDeviceId == deviceId && $0.running }) { return true }
        let tailscaleIP = Config.shared.tailscaleIP
        if !tailscaleIP.isEmpty && directConnectTracker.isConnecting(host: tailscaleIP) { return true }
        return false
    }

    // MARK: - Packet Handling

    private func handlePacket(_ packet: NetworkPacket, fromConnection conn: KDEConnection) {
        // Identity packets normally arrive through `onIdentityReceived`; route any
        // stray identity through the same validated handler instead of dispatching.
        if packet.type == "kdeconnect.identity" {
            _ = handleConnectionIdentity(packet: packet, conn: conn)
            return
        }

        guard conn.tlsEstablished else {
            KLog.log("[DeviceManager] Dropped packet type=\(packet.type) from \(conn.host): TLS not established")
            return
        }

        if let deviceId = conn.remoteDeviceId, let device = devices[deviceId] {
            let decision = ConnectionAdmissionPolicy.packetDecision(
                packetType: packet.type,
                connectionState: conn.peerAuthorizationState,
                connectionDeviceId: deviceId,
                connectionIsCurrent: connections[deviceId] === conn,
                tlsEstablished: conn.tlsEstablished,
                deviceIsPaired: Config.shared.isPaired(deviceId: deviceId)
            )
            guard decision == .deliver else {
                KLog.log("[DeviceManager] Dropped packet type=\(packet.type) from \(conn.host) on unverified/stale connection (decision=\(decision))")
                return
            }

            if packet.type == "kdeconnect.pair" {
                handlePairPacket(packet, fromConnection: conn)
                return
            }

            // Log every incoming packet type for debugging missing notifications
            if packet.type == "kdeconnect.notification" {
                let notifId = packet.body["id"]?.value as? String ?? "?"
                let appName = packet.body["appName"]?.value as? String ?? "?"
                let isCancel = packet.body["isCancel"]?.value as? Bool ?? false
                KLog.log("[Packet] notification from \(appName) id=\(notifId.prefix(60)) isCancel=\(isCancel)")
            }
            device.handlePacket(packet)
            return
        }

        // No device resolved yet. Saved-IP fallback for paired devices that omit
        // identity on a second connection: validate the pinned certificate BEFORE
        // mutating anything, and dispatch only if finalize succeeds.
        if conn.remoteDeviceId == nil {
            for (savedDevId, savedIP) in Config.shared.allSavedDeviceIPs() {
                guard savedIP == conn.host, Config.shared.isPaired(deviceId: savedDevId) else { continue }
                guard authorizeConnection(conn, deviceId: savedDevId) else { return }
                conn.remoteDeviceId = savedDevId
                guard devices[savedDevId] != nil else {
                    rejectConnection(conn, deviceId: savedDevId, reason: .identityMismatch)
                    return
                }
                guard finalizeConnection(deviceId: savedDevId, conn: conn) else { return }
                handlePacket(packet, fromConnection: conn)
                return
            }
        }
        KLog.log("[DeviceManager] Packet dropped: no device for connection \(conn.host) (type=\(packet.type), remoteId=\(conn.remoteDeviceId ?? "nil"))")
    }

    // MARK: - Pairing

    func requestPairing(deviceId: String) {
        guard let device = devices[deviceId] else { return }

        // A fresh attempt gets a new token/timestamp so timeouts/retries from a
        // previous attempt can never clear or mutate this one.
        let request = pairingState.beginOutgoingRequest(deviceId: deviceId, now: Date())
        syncPendingPairRequests()
        let ts = request.timestamp
        let token = request.token

        // Find the active connection — either device.kdeConn or from connections dict
        let conn = device.kdeConn ?? connections[deviceId]
        let hasActiveConnection = conn.map { $0.running && $0.fd >= 0 } ?? false

        if let conn = conn, hasActiveConnection, sendPairRequest(on: conn, device: device, timestamp: ts) {
            // Sent with the peer certificate captured on this connection.
        } else if hasActiveConnection {
            KLog.log("[Pairing] Connection to \(device.name) is not authenticated yet; pair request will be sent after authentication")
        } else {
            // No active connection — broadcast to trigger phone to connect, then retry
            KLog.log("[Pairing] No active connection to \(device.name), broadcasting and waiting")
            broadcastIdentity()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self = self,
                      let pending = self.pairingState.pendingRequest(for: deviceId, token: token) else { return }
                let retryConn = device.kdeConn ?? self.connections[deviceId]
                if let c = retryConn, c.running, c.fd >= 0 {
                    if self.sendPairRequest(on: c, device: device, timestamp: pending.timestamp) {
                        // Sent on retry.
                    } else {
                        KLog.log("[Pairing] Retry connection to \(device.name) not authenticated yet")
                    }
                } else {
                    KLog.log("[Pairing] Still no connection to \(device.name), will send on next connect")
                }
            }
        }

        // Auto-cancel after 30s if no response — only if this exact attempt is still current.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self = self else { return }
            guard self.pairingState.timeoutOutgoingRequest(deviceId: deviceId, token: token, now: Date()) else { return }
            self.syncPendingPairRequests()
            KLog.log("[Pairing] Pair request to \(device.name) timed out")
        }
    }

    /// Sends a pair request only on an authenticated connection, capturing the
    /// peer certificate that the eventual acceptance must match (F-02).
    @discardableResult
    private func sendPairRequest(on conn: KDEConnection, device: Device, timestamp: Int) -> Bool {
        guard conn.running, conn.tlsEstablished, conn.fd >= 0,
              conn.peerAuthorizationState.authorizes(deviceId: device.id) else {
            return false
        }
        guard let certData = conn.getPeerCertificate().map({ SecCertificateCopyData($0) as Data }) else {
            KLog.log("[Pairing] Cannot send pair request to \(device.name): no peer certificate")
            return false
        }
        pairingState.recordOutgoingCertificate(deviceId: device.id, certificate: certData)
        let pairPacket = NetworkPacket.pairPacket(pair: true, timestamp: timestamp)
        conn.send(pairPacket)
        lastPairRequestTime[device.id] = Date()
        KLog.log("[Pairing] Sent pair request to \(device.name) (fd=\(conn.fd), ts=\(timestamp))")
        return true
    }

    func verificationKey(for deviceId: String) -> String? {
        guard let conn = connections[deviceId] ?? device(for: deviceId)?.kdeConn,
              conn.running, conn.tlsEstablished, conn.peerAuthorized else { return nil }
        let key = VerificationKeyHelper.computeFromConnection(
            conn: conn,
            pairTimestamp: pairingState.cachedPairTimestamp(for: deviceId)
        )
        return key.isEmpty ? nil : key
    }

    private func device(for id: String) -> Device? { devices[id] }

    func cancelPairing(deviceId: String) {
        pairingState.cancelPairing(deviceId: deviceId)
        lastPairRequestTime.removeValue(forKey: deviceId)
        syncPendingPairRequests()
        KLog.log("[Pairing] Cancelled pairing request for \(deviceId)")
    }

    func unpair(deviceId: String) {
        guard let device = devices[deviceId] else { return }
        let unpairPacket = NetworkPacket.pairPacket(pair: false)
        device.send(unpairPacket)
        Config.shared.removePairedDevice(id: deviceId)
        NotificationStore.shared.hideNotifications(for: deviceId)
        pairingState.clearForUnpair(deviceId: deviceId)
        lastPairRequestTime.removeValue(forKey: deviceId)
        syncPendingPairRequests()
        self.updateDeviceState(device, to: .discovered)
        TransferManager.shared.cancelTransfers(forDevice: deviceId)
        PresenterWindowManager.shared.closeIfDevice(deviceId)
        stopAllPlugins(for: device)
        device.plugins.removeAll()
        reconcileSelectedDevice()
        KLog.log("[Pairing] Unpaired from \(device.name)")
    }

    private func handlePairPacket(_ packet: NetworkPacket, fromConnection conn: KDEConnection) {
        guard let deviceId = conn.remoteDeviceId, let device = devices[deviceId] else {
            KLog.log("[Pairing] Pair packet dropped: no device for connection \(conn.host)")
            return
        }
        let pair = packet.body["pair"]?.value as? Bool ?? false
        // v8: pair packets carry a `timestamp` (unix seconds). It feeds the verification
        // key, so ownership matters: if THEY initiated, their timestamp is the shared
        // key input; if WE initiated, ours is cached in PairingState.
        let rawTimestamp = packet.body["timestamp"]?.value
        let remoteTimestamp = (rawTimestamp as? Int64).map(Int.init) ?? rawTimestamp as? Int
        let now = Date()
        // Re-hydrate consumed timestamps persisted across app restarts so a
        // replayed pair packet is rejected even after relaunch.
        pairingState.importConsumedTimestamps(
            deviceId: deviceId,
            timestamps: Config.shared.consumedPairTimestamps(for: deviceId)
        )
        KLog.log("[Pairing] Received pair=\(pair) from \(device.name) (isPaired=\(Config.shared.isPaired(deviceId: deviceId)), pending=\(pairingState.hasPendingOutgoing(deviceId)), remoteTs=\(remoteTimestamp.map(String.init) ?? "none"))")

        if pair {
            // If WE initiated the pairing, the phone's "pair: true" is acceptance — but
            // only when its v8 timestamp AND peer certificate match the pending request.
            if pairingState.hasPendingOutgoing(deviceId) {
                let activeCertData = conn.getPeerCertificate().map { SecCertificateCopyData($0) as Data }
                if let acceptance = pairingState.evaluateOutgoingAcceptance(
                    deviceId: deviceId,
                    remoteTimestamp: remoteTimestamp,
                    activeCertificate: activeCertData
                ) {
                    switch acceptance {
                    case .accept(let timestamp):
                        KLog.log("[Pairing] Accepted by \(device.name) (ts=\(timestamp))")
                        completePairing(
                            device: device,
                            conn: conn,
                            expectedPeerCertData: activeCertData,
                            pairTimestamp: timestamp
                        )
                    case .rejectMissingTimestamp(let expected):
                        KLog.log("[Security] Rejecting pair acceptance from \(device.name): missing timestamp (expected \(expected))")
                    case .rejectTimestampMismatch(let expected, let received):
                        KLog.log("[Security] Rejecting pair acceptance from \(device.name): timestamp mismatch (expected \(expected), got \(received))")
                    case .rejectCertificateMismatch:
                        KLog.log("[Security] Rejecting pair acceptance from \(device.name): peer certificate changed")
                    }
                }
                return
            }

            // Already paired — this is a re-confirmation (phone reconnected, sent pair=true again).
            // Silently accept it without a dialog or state/certificate mutation. Echo their
            // timestamp when present — Android validates the window on pair packets.
            if Config.shared.isPaired(deviceId: deviceId) {
                KLog.log("[Pairing] Already paired with \(device.name), confirming re-pair silently")
                let ts = remoteTimestamp ?? pairingState.cachedPairTimestamp(for: deviceId) ?? Int(now.timeIntervalSince1970)
                conn.send(NetworkPacket.pairPacket(pair: true, timestamp: ts))
                return
            }

            // Phone initiated — validate freshness/replay and show the dialog once.
            // A phone re-sends pair=true on every new connection (~15s cycle for unpaired
            // devices); duplicate dialogs must stay suppressed.
            let decision = pairingState.evaluateIncomingRequest(
                deviceId: deviceId,
                isPaired: false,
                remoteTimestamp: remoteTimestamp,
                now: now
            )
            switch decision {
            case .presentDialog(let timestamp):
                KLog.log("[Pairing] Request from \(device.name) (ts=\(timestamp))")
                // Capture the peer certificate now: the user confirms the key derived
                // from THIS certificate, and acceptance must present the exact same DER.
                guard let confirmedCert = conn.getPeerCertificate() else {
                    KLog.log("[Pairing] Refusing pairing dialog for \(device.name): no peer certificate")
                    pairingState.finishIncomingDialog(deviceId: deviceId)
                    syncPendingPairRequests()
                    return
                }
                let confirmedCertData = SecCertificateCopyData(confirmedCert) as Data
                let keyTimestamp = pairingState.cachedPairTimestamp(for: deviceId) ?? timestamp
                PairingHandler.showPairingRequest(from: device, peerCertificate: confirmedCert, pairTimestamp: keyTimestamp) { [weak self] accepted in
                    guard let self = self else { return }
                    // defer ensures cleanup even if something throws or returns early
                    defer {
                        self.pairingState.finishIncomingDialog(deviceId: deviceId)
                        self.syncPendingPairRequests()
                    }
                    // Re-fetch device — it may have been recreated during the dialog
                    guard let device = self.devices[deviceId] else { return }
                    let activeConn = self.connections[deviceId]
                    if accepted {
                        guard let activeConn,
                              activeConn.running,
                              activeConn.tlsEstablished,
                              activeConn.peerAuthorizationState.authorizes(deviceId: deviceId),
                              !Config.shared.isPaired(deviceId: deviceId) else {
                            KLog.log("[Security] Pairing accept rejected: no current authenticated connection")
                            if let activeConn, activeConn.running {
                                activeConn.send(NetworkPacket.pairPacket(pair: false))
                            }
                            return
                        }
                        let activeCertData = activeConn.getPeerCertificate().map { SecCertificateCopyData($0) as Data }
                        guard PairingCertificatePolicy.matches(confirmed: confirmedCertData, active: activeCertData) else {
                            // Certificate changed between dialog display and acceptance:
                            // reject and force the next request to re-prompt with a new key.
                            KLog.log("[Security] Pairing accept rejected: peer certificate changed during dialog")
                            activeConn.send(NetworkPacket.pairPacket(pair: false))
                            self.rejectConnection(activeConn, deviceId: deviceId, reason: .certificateMismatch)
                            return
                        }
                        device.kdeConn = activeConn
                        // completePairing pins the confirmed certificate atomically BEFORE
                        // sending pair=true (the acceptance response).
                        let completed = self.completePairing(
                            device: device,
                            conn: activeConn,
                            expectedPeerCertData: confirmedCertData,
                            pairTimestamp: timestamp,
                            sendAcceptanceTimestamp: timestamp
                        )
                        if !completed {
                            if activeConn.running {
                                activeConn.send(NetworkPacket.pairPacket(pair: false))
                            }
                        }
                    } else if let activeConn, activeConn.running {
                        activeConn.send(NetworkPacket.pairPacket(pair: false))
                    } else {
                        conn.send(NetworkPacket.pairPacket(pair: false))
                    }
                }
            case .ignoreDuplicateDialog:
                KLog.log("[Pairing] Already showing pair dialog for \(device.name), ignoring duplicate")
            case .ignorePendingOutgoing:
                KLog.log("[Pairing] Ignoring incoming pair request from \(device.name) — outgoing request pending")
            case .rejectMissingTimestamp:
                KLog.log("[Security] Rejecting pair request from \(device.name): missing v8 timestamp")
            case .rejectStaleTimestamp(let timestamp):
                KLog.log("[Security] Rejecting stale pair request from \(device.name) (ts=\(timestamp))")
            case .rejectReplayedTimestamp(let timestamp):
                KLog.log("[Security] Rejecting replayed pair request from \(device.name) (ts=\(timestamp))")
            case .confirmAlreadyPaired:
                KLog.log("[Pairing] Already paired with \(device.name), ignoring duplicate request")
            }
        } else {
            // Unpair request from remote
            let wasPaired = Config.shared.isPaired(deviceId: deviceId)
            switch pairingState.evaluateUnpair(deviceId: deviceId, isPaired: wasPaired, now: now) {
            case .ignoreGracePeriod:
                // Ignore pair=false within 10s of completing pairing — it's the phone's
                // new connection sending initial state, not an actual unpair request
                let elapsed = pairingState.recentlyPaired[deviceId].map { Int(now.timeIntervalSince($0)) } ?? 0
                KLog.log("[Pairing] Ignoring pair=false from \(device.name) — just paired \(elapsed)s ago")
            case .unpair:
                Config.shared.removePairedDevice(id: deviceId)
                NotificationStore.shared.hideNotifications(for: deviceId)
                self.updateDeviceState(device, to: .discovered)
                TransferManager.shared.cancelTransfers(forDevice: deviceId)
                stopAllPlugins(for: device)
                device.kdeConn = nil
                pairingState.clearForUnpair(deviceId: deviceId)
                syncPendingPairRequests()
                // Disconnect the TLS connection — unpaired device shouldn't keep the channel open
                conn.disconnect()
                if connections[deviceId] === conn {
                    connections.removeValue(forKey: deviceId)
                }
                tlsEstablishedDeviceIds.remove(deviceId)
                KLog.log("[Pairing] \(device.name) unpaired by remote, connection closed")
            case .keepPendingOutgoing:
                // Phone sent pair=false while we have a pending request.
                // This is normal — the phone clears old state before responding.
                // Don't retry — just wait for the pair=true on this connection.
                KLog.log("[Pairing] Waiting for pair acceptance from \(device.name)")
            case .ignoreNotPaired:
                KLog.log("[Pairing] Ignoring unpair from \(device.name) — not paired")
            }
        }
    }

    /// Pins the confirmed peer certificate atomically and completes pairing.
    /// `expectedPeerCertData` is the DER captured when the request was shown/sent;
    /// the active connection must present the exact same certificate. When
    /// `sendAcceptanceTimestamp` is set, `pair=true` is sent only AFTER the pin
    /// has been validated and persisted.
    @discardableResult
    func completePairing(
        device: Device,
        conn: KDEConnection,
        expectedPeerCertData: Data? = nil,
        pairTimestamp: Int? = nil,
        sendAcceptanceTimestamp: Int? = nil
    ) -> Bool {
        // Guard against duplicate completePairing calls and replayed pair packets for
        // an already paired device: never replace an existing pinned certificate.
        if Config.shared.isPaired(deviceId: device.id) {
            KLog.log("[Pairing] Already paired with \(device.name), ignoring duplicate completion")
            pairingState.clearPendingPairing(deviceId: device.id)
            syncPendingPairRequests()
            return false
        }
        guard let expectedCertData = expectedPeerCertData else {
            KLog.log("[Pairing] Refusing to pair \(device.name): no confirmed peer certificate")
            pairingState.clearPendingPairing(deviceId: device.id)
            syncPendingPairRequests()
            return false
        }
        guard connections[device.id] === conn,
              conn.running,
              conn.tlsEstablished,
              conn.peerAuthorizationState.authorizes(deviceId: device.id) else {
            KLog.log("[Pairing] Refusing to pair \(device.name): connection is not active and authorized")
            pairingState.clearPendingPairing(deviceId: device.id)
            syncPendingPairRequests()
            return false
        }
        guard let peerCert = conn.getPeerCertificate() else {
            KLog.log("[Pairing] Refusing to pair \(device.name): no peer certificate on active connection")
            pairingState.clearPendingPairing(deviceId: device.id)
            syncPendingPairRequests()
            return false
        }
        let certData = SecCertificateCopyData(peerCert) as Data
        guard PairingCertificatePolicy.matches(confirmed: expectedCertData, active: certData) else {
            KLog.log("[Security] Refusing to pair \(device.name): active certificate differs from confirmed certificate")
            pairingState.clearPendingPairing(deviceId: device.id)
            syncPendingPairRequests()
            return false
        }

        let effectiveTimestamp = pairTimestamp ?? pairingState.cachedPairTimestamp(for: device.id)

        // Pin atomically BEFORE any acceptance response leaves the Mac.
        guard Config.shared.savePairedDevice(id: device.id, certData: certData),
              Config.shared.isPaired(deviceId: device.id) else {
            KLog.log("[Pairing] Failed to persist paired certificate for \(device.name) — refusing to pair")
            pairingState.clearPendingPairing(deviceId: device.id)
            syncPendingPairRequests()
            return false
        }
        if let timestamp = effectiveTimestamp {
            Config.shared.recordConsumedPairTimestamp(timestamp, for: device.id)
        }
        KLog.log("[Pairing] Saved peer certificate for \(device.name) (\(certData.count) bytes)")

        Config.shared.saveDeviceName(device.name, for: device.id)
        Config.shared.saveDeviceType(device.type, for: device.id)
        // Upgrade this connection to the pinned-paired trust state before dispatch.
        conn.authorizePeer(.authorizedPaired(deviceId: device.id))
        device.kdeConn = conn

        pairingState.markPaired(deviceId: device.id, timestamp: effectiveTimestamp, now: Date())
        syncPendingPairRequests()
        self.updateDeviceState(device, to: .paired)
        if device.capabilitiesKnown {
            Config.shared.saveRemoteCapabilities(device.remoteCapabilities, for: device.id)
        }

        if let acceptanceTimestamp = sendAcceptanceTimestamp {
            conn.send(NetworkPacket.pairPacket(pair: true, timestamp: acceptanceTimestamp))
            KLog.log("[Pairing] Sent pair=true response to \(device.name) on fd=\(conn.fd) (ts=\(acceptanceTimestamp))")
        }

        initializePlugins(for: device)
        KLog.log("[Pairing] Completed with \(device.name)")

        // Request battery
        let batteryRequest = NetworkPacket(type: "kdeconnect.battery.request", body: ["request": AnyCodable(true)])
        device.send(batteryRequest)
        return true
    }

    // MARK: - Plugins

    private func stopPlugin(_ id: String, on device: Device, disconnecting: Bool = false) {
        guard let plugin = device.plugins[id] else { return }
        let descriptor = PluginRegistry.shared.descriptor(for: id)
        descriptor?.lifecycleHooks?.stop(device: device, plugin: plugin)
        plugin.stop()
        if let findPlugin = plugin as? FindThisDevicePlugin {
            findPlugin.cancelAlert()
        }
        if disconnecting {
            descriptor?.lifecycleHooks?.disconnect(device: device, plugin: plugin)
            plugin.onDisconnect()
            if let findPlugin = plugin as? FindThisDevicePlugin {
                findPlugin.cancelAlert()
            }
        }
    }

    /// Stops every plugin instance and clears the device's plugin map so a
    /// disconnected/stopped plugin instance can never process another packet.
    private func stopAllPlugins(for device: Device, disconnecting: Bool = false) {
        for id in Array(device.plugins.keys) {
            stopPlugin(id, on: device, disconnecting: disconnecting)
        }
        device.plugins.removeAll()
    }

    private func notifyPluginsDeviceReady(for device: Device) {
        for descriptor in PluginRegistry.shared.descriptors {
            let id = descriptor.manifest.id
            guard let plugin = device.plugins[id] else { continue }
            descriptor.lifecycleHooks?.deviceReady(device: device, plugin: plugin)
            plugin.onDeviceReady()
        }
    }

    private func initializePlugins(for device: Device, reset: Bool = true) {
        let enabled = Config.shared.enabledPlugins(for: device.id)
        if reset {
            stopAllPlugins(for: device)
            device.plugins.removeAll()
        } else {
            let disabledIds = device.plugins.keys.filter { !enabled.contains($0) }
            for id in disabledIds {
                stopPlugin(id, on: device)
            }
            device.plugins = device.plugins.filter { enabled.contains($0.key) }
        }

        for descriptor in PluginRegistry.shared.descriptors {
            let id = descriptor.manifest.id
            guard enabled.contains(id), device.plugins[id] == nil else { continue }
            let plugin = descriptor.makePlugin(for: device)
            device.plugins[id] = plugin
            plugin.start()
            descriptor.lifecycleHooks?.start(device: device, plugin: plugin)
            if let notification = plugin as? NotificationPlugin {
                notification.requestNotifications()
            }
            if !reset {
                descriptor.lifecycleHooks?.deviceReady(device: device, plugin: plugin)
                plugin.onDeviceReady()
            }
        }
    }

    /// Call this when plugin toggles change so plugins are reloaded at runtime
    func reloadPlugins(for deviceId: String) {
        if !Config.shared.enabledPlugins(for: deviceId).contains("notification") {
            NotificationStore.shared.hideNotifications(for: deviceId)
        }
        guard let device = devices[deviceId], device.connectionState == .paired else { return }
        initializePlugins(for: device, reset: false)
        KLog.log("[DeviceManager] Reloaded plugins for \(device.name)")
    }

    // MARK: - Helpers

    /// Check if a socket fd is actually alive using a zero-byte write.
    /// After sleep/wake, the OS may keep the fd open but the TCP connection is dead —
    /// this detects it without blocking. Returns false if the fd is -1 or write fails.
    private func isSocketAlive(_ fd: Int32) -> Bool {
        guard fd >= 0 else { return false }
        var err: Int32 = 0
        var errLen = socklen_t(MemoryLayout<Int32>.size)
        let result = getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &errLen)
        if result != 0 || err != 0 {
            KLog.log("[TCP] Socket fd=\(fd) dead: getsockopt result=\(result), error=\(err)")
            return false
        }
        return true
    }

    func getOrCreateDevice(id: String, name: String, type: String = "phone") -> Device {
        // Never overwrite an existing device's name/type from unverified discovery;
        // callers update metadata explicitly after TLS pin auth or pairing completes.
        if let existing = devices[id] {
            return existing
        }
        let savedName = Config.shared.savedDeviceName(for: id) ?? name
        let savedType = Config.shared.savedDeviceType(for: id) ?? type
        let device = Device(id: id, name: savedName, type: savedType)
        devices[id] = device
        // During startup paired devices load one by one; keep a stored selection
        // that may refer to a device loaded later. Only auto-select when no
        // selection exists yet.
        if selectedDeviceId == nil {
            reconcileSelectedDevice()
        }
        return device
    }

    /// Update device state and force SwiftUI refresh
    private func updateDeviceState(_ device: Device, to state: ConnectionState) {
        device.connectionState = state
        // Force dictionary mutation so @Published triggers SwiftUI update
        devices[device.id] = device
        objectWillChange.send()
    }

    private func loadPairedDevices() {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let dir = appSupport.appendingPathComponent("Apfelbindung/PairedDevices")
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }

        for file in files where file.hasSuffix(".der") {
            let deviceId = String(file.dropLast(4))
            let name = Config.shared.savedDeviceName(for: deviceId) ?? deviceId
            let type = Config.shared.savedDeviceType(for: deviceId) ?? "phone"
            let device = getOrCreateDevice(id: deviceId, name: name, type: type)
            self.updateDeviceState(device, to: .disconnected)
            KLog.log("[DeviceManager] Loaded paired device: \(name) (\(type))")
        }
        reconcileSelectedDevice()
    }

    /// Gracefully stop all services, timers, and connections. Called on app termination.
    func stopServices() {
        KLog.log("[DeviceManager] Stopping all services...")

        // Invalidate broadcast timer
        broadcastTimer?.invalidate()
        broadcastTimer = nil

        // Remove sleep/wake observers
        if let observer = willSleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            willSleepObserver = nil
        }
        if let observer = sleepWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            sleepWakeObserver = nil
        }

        // Cancel network monitor
        networkMonitor?.cancel()
        networkMonitor = nil

        // Stop UDP discovery and TCP server
        udpDiscovery.stop()
        tcpServer.stop()

        // Close all connections gracefully
        for (_, conn) in connections {
            conn.disconnect()
        }
        connections.removeAll()
        tlsEstablishedDeviceIds.removeAll()
        connectingDeviceIds.removeAll()

        // Stop plugins for all devices
        for (_, device) in devices {
            stopAllPlugins(for: device)
            device.plugins.removeAll()
            device.kdeConn = nil
        }

        // Close any presenter window and release its input before quitting.
        PresenterWindowManager.shared.close(releasingInput: true)

        // Safety net: never leave remote input, held buttons, input capture or
        // a screensaver/sleep assertion orphaned on quit.
        InputEventController.shared.shutdown()
        InputCaptureController.stopAllActiveControllers()
        ScreensaverInhibitController.shared.releaseAll()

        KLog.log("[DeviceManager] All services stopped")
    }

    func connectToDirectIP(_ ip: String) {
        guard !ip.isEmpty else { return }
        connectDirectToHost(host: ip, port: directConnectTargetPort(for: ip))
    }
}
