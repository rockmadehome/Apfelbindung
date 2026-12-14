import Foundation
import CryptoKit
import Darwin

#if !APFELBINDUNG_LOGIC_TESTS
import Combine
import Security
#endif

// MARK: - Pure transfer model and decisions (shared with Tools/LogicTests)

enum PayloadTransferDirection: String, Codable, Equatable {
    case send
    case receive
}

enum PayloadTransferPurpose: String, Codable, Equatable {
    case share
    case clipboardFile
    case smsAttachment
}

enum PayloadTransferState: String, Codable, Equatable {
    case queued
    case active
    case completed
    case failed
    case cancelled
}

struct PayloadTransferRecord: Identifiable, Equatable, Codable {
    let id: String
    let deviceId: String
    let direction: PayloadTransferDirection
    let purpose: PayloadTransferPurpose
    var filename: String
    var expectedBytes: Int64
    var transferredBytes: Int64
    var state: PayloadTransferState
    var errorMessage: String?
    var localURL: URL?
    let createdAt: Date
    var updatedAt: Date
    var sha256: String?
    var retryCount: Int

    init(
        id: String = UUID().uuidString,
        deviceId: String,
        direction: PayloadTransferDirection,
        purpose: PayloadTransferPurpose,
        filename: String,
        expectedBytes: Int64,
        localURL: URL? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.deviceId = deviceId
        self.direction = direction
        self.purpose = purpose
        self.filename = filename
        self.expectedBytes = max(0, expectedBytes)
        self.transferredBytes = 0
        self.state = .queued
        self.errorMessage = nil
        self.localURL = localURL
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.sha256 = nil
        self.retryCount = 0
    }

    var progressFraction: Double {
        guard expectedBytes > 0 else {
            return state == .completed ? 1 : 0
        }
        return min(1, max(0, Double(transferredBytes) / Double(expectedBytes)))
    }

    var progressPercent: Int {
        if state == .completed { return 100 }
        return min(100, max(0, Int((progressFraction * 100).rounded(.down))))
    }

    var canCancel: Bool {
        state == .queued || state == .active
    }

    var canRetry: Bool {
        state == .failed || state == .cancelled
    }

    @discardableResult
    mutating func markActive(at now: Date = Date()) -> Bool {
        guard state == .queued else { return false }
        state = .active
        transferredBytes = 0
        errorMessage = nil
        sha256 = nil
        updatedAt = now
        return true
    }

    @discardableResult
    mutating func updateProgress(_ bytes: Int64, at now: Date = Date()) -> Bool {
        guard state == .active else { return false }
        transferredBytes = min(max(0, bytes), expectedBytes)
        updatedAt = now
        return true
    }

    @discardableResult
    mutating func markCompleted(sha256: String, at now: Date = Date()) -> Bool {
        guard state == .active,
              expectedBytes > 0,
              transferredBytes == expectedBytes,
              PayloadIntegrity.isValidSHA256(sha256) else { return false }
        state = .completed
        self.sha256 = sha256
        errorMessage = nil
        updatedAt = now
        return true
    }

    @discardableResult
    mutating func markFailed(_ message: String, at now: Date = Date()) -> Bool {
        guard state == .queued || state == .active else { return false }
        state = .failed
        errorMessage = message.isEmpty ? String(localized: "Transfer failed") : message
        updatedAt = now
        return true
    }

    @discardableResult
    mutating func markCancelled(at now: Date = Date()) -> Bool {
        guard state == .queued || state == .active else { return false }
        state = .cancelled
        errorMessage = nil
        updatedAt = now
        return true
    }

    @discardableResult
    mutating func markQueuedForRetry(at now: Date = Date()) -> Bool {
        guard canRetry else { return false }
        state = .queued
        transferredBytes = 0
        errorMessage = nil
        sha256 = nil
        retryCount += 1
        updatedAt = now
        return true
    }
}

struct PayloadTransferLimits: Equatable {
    static let maxFileSizeBytes: Int64 = 2_147_483_648 // 2 GiB
    static let maxFilenameBytes: Int = 250
    static let maxPathComponentBytes: Int = 120
    static let clipboardInlineImageMaxBytes: Int64 = 50 * 1024 * 1024
}

enum PayloadSizeValidation: Equatable {
    case valid
    case missing
    case nonPositive
    case tooLarge(limit: Int64)

    var errorMessage: String? {
        switch self {
        case .valid: return nil
        case .missing: return String(localized: "Missing payload size")
        case .nonPositive: return String(localized: "Invalid payload size")
        case .tooLarge(let limit):
            let gib = Double(limit) / 1_073_741_824
            return gib >= 1 ? String(format: String(localized: "File too large (max %.0f GB)"), gib) : String(localized: "File too large")
        }
    }
}

enum PayloadTransferValidation {
    static func validateSize(
        _ size: Int64?,
        maxBytes: Int64 = PayloadTransferLimits.maxFileSizeBytes
    ) -> PayloadSizeValidation {
        guard let size else { return .missing }
        guard size > 0 else { return .nonPositive }
        guard size <= maxBytes else { return .tooLarge(limit: maxBytes) }
        return .valid
    }

    static func validatePort(_ port: UInt16?) -> Bool {
        guard let port else { return false }
        return port >= 1
    }

    static func parsePort(_ raw: Any?) -> UInt16? {
        guard let raw else { return nil }
        if raw is Bool { return nil }

        if let value = raw as? Int64 { return validPort(Int64(value)) }
        if let value = raw as? Int { return validPort(Int64(value)) }
        if let value = raw as? UInt16 { return value >= 1 ? value : nil }
        if let value = raw as? UInt32 { return validPort(Int64(value)) }
        if let value = raw as? Int32 { return validPort(Int64(value)) }
        if let value = raw as? NSNumber {
            // Reject boolean NSNumber values (CFBooleanTrue / CFBooleanFalse).
            let objCType = String(cString: value.objCType)
            if objCType == "c" || objCType == "B" { return nil }
            let doubleValue = value.doubleValue
            guard doubleValue.isFinite, doubleValue == doubleValue.rounded(),
                  doubleValue >= 1, doubleValue <= 65_535 else { return nil }
            return UInt16(doubleValue)
        }
        if let value = raw as? Double {
            guard value.isFinite, value == value.rounded(), value >= 1, value <= 65_535 else { return nil }
            return UInt16(value)
        }
        if let text = raw as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let value = UInt16(trimmed), value >= 1 else { return nil }
            return value
        }
        return nil
    }

    private static func validPort(_ value: Int64) -> UInt16? {
        guard value >= 1, value <= 65_535 else { return nil }
        return UInt16(value)
    }

    static func sanitizeFilename(_ name: String) -> String {
        var value = name.precomposedStringWithCanonicalMapping
        value = value.replacingOccurrences(of: "\0", with: "")
        value = value.components(separatedBy: .controlCharacters).joined(separator: "_")
        value = value.replacingOccurrences(of: "..", with: "_")
        value = value.replacingOccurrences(of: "/", with: "_")
        value = value.replacingOccurrences(of: "\\", with: "_")
        value = value.replacingOccurrences(of: ":", with: "_")
        while value.hasPrefix(".") { value.removeFirst() }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { value = "download" }

        if value.utf8.count > PayloadTransferLimits.maxFilenameBytes {
            let ns = value as NSString
            let ext = ns.pathExtension
            let stem = ns.deletingPathExtension
            if !ext.isEmpty, ext.utf8.count + 1 < PayloadTransferLimits.maxFilenameBytes {
                let budget = PayloadTransferLimits.maxFilenameBytes - ext.utf8.count - 1
                let truncatedStem = truncateUTF8(stem, maxBytes: budget)
                value = truncatedStem.isEmpty ? truncateUTF8(ext, maxBytes: PayloadTransferLimits.maxFilenameBytes) : "\(truncatedStem).\(ext)"
            } else {
                value = truncateUTF8(value, maxBytes: PayloadTransferLimits.maxFilenameBytes)
            }
        }
        if value.isEmpty { value = "download" }
        return value
    }

    static func safePathComponent(_ value: String, fallback: String = "item") -> String {
        var sanitized = value.precomposedStringWithCanonicalMapping
        sanitized = sanitized.replacingOccurrences(of: "\0", with: "")
        sanitized = sanitized.components(separatedBy: .controlCharacters).joined(separator: "_")
        sanitized = sanitized.replacingOccurrences(of: "..", with: "_")
        sanitized = sanitized.replacingOccurrences(of: "/", with: "_")
        sanitized = sanitized.replacingOccurrences(of: "\\", with: "_")
        sanitized = sanitized.replacingOccurrences(of: ":", with: "_")
        while sanitized.hasPrefix(".") { sanitized.removeFirst() }
        sanitized = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
        if sanitized.isEmpty { sanitized = fallback }
        sanitized = truncateUTF8(sanitized, maxBytes: PayloadTransferLimits.maxPathComponentBytes)
        return sanitized.isEmpty ? fallback : sanitized
    }

    static func uniqueFilename(_ filename: String, exists: (String) -> Bool, maxAttempts: Int = 10_000) -> String {
        let sanitized = sanitizeFilename(filename)
        guard exists(sanitized) else { return sanitized }
        let ns = sanitized as NSString
        let stem = ns.deletingPathExtension
        let ext = ns.pathExtension
        for counter in 1...max(1, maxAttempts) {
            let candidate = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            if !exists(candidate) { return candidate }
        }
        return "\(UUID().uuidString)-\(sanitized)"
    }

    static func isPath(_ path: String, containedIn directory: String) -> Bool {
        let standardizedPath = URL(fileURLWithPath: path).standardizedFileURL.path
        let standardizedDirectory = URL(fileURLWithPath: directory).standardizedFileURL.path
        let prefix = standardizedDirectory.hasSuffix("/") ? standardizedDirectory : standardizedDirectory + "/"
        return standardizedPath.hasPrefix(prefix) && standardizedPath.count > prefix.count
    }

    static func resolveDestination(directory: URL, filename: String) -> URL? {
        let sanitized = sanitizeFilename(filename)
        let candidate = directory.appendingPathComponent(sanitized).standardizedFileURL
        return isPath(candidate.path, containedIn: directory.path) ? candidate : nil
    }

    static func partialURL(for destinationURL: URL, token: UUID) -> URL {
        destinationURL
            .deletingLastPathComponent()
            .appendingPathComponent(".\(destinationURL.lastPathComponent).\(token.uuidString).partial")
    }

    static func isValidIPv4(_ host: String) -> Bool {
        var addr = in_addr()
        return inet_pton(AF_INET, host, &addr) == 1
    }

    private static func truncateUTF8(_ value: String, maxBytes: Int) -> String {
        guard maxBytes > 0 else { return "" }
        var result = value
        while result.utf8.count > maxBytes && !result.isEmpty {
            result.removeLast()
        }
        return result
    }
}

enum PayloadTransferCleanup {
    @discardableResult
    static func removePartial(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return false
        }
    }
}

enum PayloadChecksum {
    static func sha256Hex(_ data: Data) -> String {
        hexString(SHA256.hash(data: data))
    }

    static func sha256Hex(fileURL: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk: Data
            do {
                guard let read = try handle.read(upToCount: 65_536), !read.isEmpty else { break }
                chunk = read
            } catch {
                return nil
            }
            hasher.update(data: chunk)
        }
        return hexString(hasher.finalize())
    }

    static func hexString(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

enum PayloadIntegrityResult: Equatable {
    case complete(sha256: String)
    case sizeMismatch(expected: Int64, received: Int64)
    case invalidChecksum

    var isComplete: Bool {
        if case .complete = self { return true }
        return false
    }
}

enum PayloadIntegrity {
    static func isValidSHA256(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 97 && scalar.value <= 102)
                || (scalar.value >= 65 && scalar.value <= 70)
        }
    }

    static func evaluate(
        expectedBytes: Int64,
        receivedBytes: Int64,
        computedSHA256: String?
    ) -> PayloadIntegrityResult {
        guard expectedBytes > 0, receivedBytes == expectedBytes else {
            return .sizeMismatch(expected: expectedBytes, received: receivedBytes)
        }
        guard let hash = computedSHA256, isValidSHA256(hash) else {
            return .invalidChecksum
        }
        return .complete(sha256: hash)
    }
}

enum PayloadTransferError: LocalizedError, Equatable {
    case notPaired
    case missingPinnedCertificate
    case noConnection
    case invalidPort
    case invalidSize
    case tooLarge(limit: Int64)
    case invalidFilename
    case invalidPeerAddress
    case sourceNotFound
    case destinationNotWritable
    case listenerFailed
    case peerNeverConnected
    case tlsHandshakeFailed
    case certificateMismatch
    case streamFailed
    case incomplete(expected: Int64, received: Int64)
    case fileFinalizeFailed

    var errorDescription: String? {
        switch self {
        case .notPaired: return String(localized: "Device is not paired")
        case .missingPinnedCertificate: return String(localized: "Missing pinned certificate for device")
        case .noConnection: return String(localized: "No connection to device")
        case .invalidPort: return String(localized: "Invalid transfer port")
        case .invalidSize: return String(localized: "Invalid payload size")
        case .tooLarge(let limit): return PayloadSizeValidation.tooLarge(limit: limit).errorMessage
        case .invalidFilename: return String(localized: "Invalid filename")
        case .invalidPeerAddress: return String(localized: "Invalid peer address")
        case .sourceNotFound: return String(localized: "File not found or unreadable")
        case .destinationNotWritable: return String(localized: "Destination folder is not writable")
        case .listenerFailed: return String(localized: "Failed to open transfer port")
        case .peerNeverConnected: return String(localized: "Phone did not connect. Check firewall settings.")
        case .tlsHandshakeFailed: return String(localized: "TLS handshake failed")
        case .certificateMismatch: return String(localized: "Peer certificate verification failed")
        case .streamFailed: return String(localized: "Transfer interrupted")
        case .incomplete(let expected, let received):
            return String(format: String(localized: "Transfer incomplete (%lld/%lld bytes)"), received, expected)
        case .fileFinalizeFailed: return String(localized: "Failed to save received file")
        }
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

// MARK: - Runtime cancellation handle

final class TransferCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var fds = Set<Int32>()

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func register(fd: Int32) {
        guard fd >= 0 else { return }
        lock.lock()
        let alreadyCancelled = cancelled
        if !alreadyCancelled { fds.insert(fd) }
        lock.unlock()
        if alreadyCancelled { Darwin.shutdown(fd, SHUT_RDWR) }
    }

    func unregister(fd: Int32) {
        guard fd >= 0 else { return }
        lock.lock()
        fds.remove(fd)
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        for fd in fds where fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
        }
        lock.unlock()
    }
}

private enum PayloadTransferOutcome {
    case completed(sha256: String)
    case failed(String)
    case cancelled
}

// MARK: - Networking/TLS engine (streams file data, never loads whole files)

private enum PayloadTransferEngine {
    static func createListener() -> (fd: Int32, port: UInt16)? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var nosigpipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = INADDR_ANY.bigEndian

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            Darwin.close(fd)
            return nil
        }

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = getsockname(fd, $0, &addrLen)
            }
        }
        let port = UInt16(bigEndian: boundAddr.sin_port)
        guard port >= 1, listen(fd, 1) == 0 else {
            Darwin.close(fd)
            return nil
        }
        return (fd, port)
    }

    static func sendFile(
        listenerFd: Int32,
        sourceURL: URL,
        expectedSize: Int64,
        pinnedCert: Data,
        cancellation: TransferCancellation,
        onProgress: @escaping (Int64) -> Void
    ) -> PayloadTransferOutcome {
        var listenerOpen = true
        defer {
            if listenerOpen {
                cancellation.unregister(fd: listenerFd)
                Darwin.close(listenerFd)
            }
        }

        // Wait up to 60s for the phone to connect, checking cancellation regularly.
        let acceptDeadline = Date().addingTimeInterval(60)
        var clientFd: Int32 = -1
        while clientFd < 0 {
            if cancellation.isCancelled { return .cancelled }
            let remaining = acceptDeadline.timeIntervalSinceNow
            if remaining <= 0 { return .failed(PayloadTransferError.peerNeverConnected.localizedDescription) }
            var pfd = pollfd(fd: listenerFd, events: Int16(POLLIN), revents: 0)
            let pollResult = poll(&pfd, 1, 250)
            if pollResult == 0 { continue }
            if pollResult < 0 {
                if errno == EINTR { continue }
                return .failed(PayloadTransferError.listenerFailed.localizedDescription)
            }
            if (pfd.revents & Int16(POLLIN)) != 0 {
                var clientAddr = sockaddr_storage()
                var clientLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
                clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        accept(listenerFd, $0, &clientLen)
                    }
                }
                if clientFd < 0 && errno == EINTR { continue }
            } else if (pfd.revents & Int16(POLLERR | POLLHUP | POLLNVAL)) != 0 {
                return .failed(PayloadTransferError.listenerFailed.localizedDescription)
            }
        }

        cancellation.unregister(fd: listenerFd)
        Darwin.close(listenerFd)
        listenerOpen = false
        cancellation.register(fd: clientFd)
        defer {
            cancellation.unregister(fd: clientFd)
            Darwin.close(clientFd)
        }

        if cancellation.isCancelled { return .cancelled }

        var nosigpipe: Int32 = 1
        setsockopt(clientFd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))
        var nodelay: Int32 = 1
        setsockopt(clientFd, IPPROTO_TCP, TCP_NODELAY, &nodelay, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(clientFd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(clientFd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var handshakeTimeout = timeval(tv_sec: 15, tv_usec: 0)
        setsockopt(clientFd, SOL_SOCKET, SO_SNDTIMEO, &handshakeTimeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(clientFd, SOL_SOCKET, SO_RCVTIMEO, &handshakeTimeout, socklen_t(MemoryLayout<timeval>.size))

        guard let ctx = SSLCreateContext(nil, .serverSide, .streamType) else {
            return .failed(PayloadTransferError.tlsHandshakeFailed.localizedDescription)
        }
        let fdPtr = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
        defer { fdPtr.deallocate() }
        fdPtr.pointee = clientFd
        SSLSetIOFuncs(ctx, payloadSSLRead, payloadSSLWrite)
        SSLSetConnection(ctx, UnsafeMutableRawPointer(fdPtr))
        SSLSetClientSideAuthenticate(ctx, .tryAuthenticate)
        SSLSetProtocolVersionMin(ctx, .tlsProtocol12)
        SSLSetSessionOption(ctx, .breakOnServerAuth, true)
        SSLSetSessionOption(ctx, .breakOnClientAuth, true)
        guard let transferIdentity = CertificateManager.shared.freshTransferIdentity() else {
            SSLClose(ctx)
            return .failed(PayloadTransferError.missingPinnedCertificate.localizedDescription)
        }
        SSLSetCertificate(ctx, [transferIdentity.identity] as CFArray)

        let handshake = performHandshake(ctx: ctx, cancellation: cancellation)
        if handshake == .cancelled {
            SSLClose(ctx)
            return .cancelled
        }
        if handshake == .failed {
            SSLClose(ctx)
            return .failed(PayloadTransferError.tlsHandshakeFailed.localizedDescription)
        }

        guard validatePeerCertificate(ctx: ctx, pinnedCert: pinnedCert) else {
            SSLClose(ctx)
            return .failed(PayloadTransferError.certificateMismatch.localizedDescription)
        }

        // Restore streaming timeouts.
        setsockopt(clientFd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(clientFd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        guard let fileHandle = try? FileHandle(forReadingFrom: sourceURL) else {
            SSLClose(ctx)
            return .failed(PayloadTransferError.sourceNotFound.localizedDescription)
        }
        defer { try? fileHandle.close() }

        var hasher = SHA256()
        var totalWritten: Int64 = 0
        var lastReported: Int64 = -1
        let chunkSize = 65_536

        while totalWritten < expectedSize {
            if cancellation.isCancelled {
                SSLClose(ctx)
                return .cancelled
            }
            let chunk: Data
            do {
                guard let read = try fileHandle.read(upToCount: chunkSize), !read.isEmpty else {
                    SSLClose(ctx)
                    return .failed(PayloadTransferError.incomplete(expected: expectedSize, received: totalWritten).localizedDescription)
                }
                chunk = read
            } catch {
                SSLClose(ctx)
                return .failed(PayloadTransferError.streamFailed.localizedDescription)
            }

            let toSend = chunk.prefix(Int(min(Int64(chunk.count), expectedSize - totalWritten)))
            let sendResult = writeTLS(ctx: ctx, data: Data(toSend), cancellation: cancellation)
            switch sendResult {
            case .cancelled:
                SSLClose(ctx)
                return .cancelled
            case .failure:
                SSLClose(ctx)
                return .failed(PayloadTransferError.streamFailed.localizedDescription)
            case .success:
                break
            }
            let sentData = Data(toSend)
            hasher.update(data: sentData)
            totalWritten += Int64(sentData.count)
            if totalWritten == expectedSize || lastReported < 0 || totalWritten - lastReported >= 262_144 {
                lastReported = totalWritten
                onProgress(totalWritten)
            }
        }

        SSLClose(ctx)
        if totalWritten != expectedSize {
            return .failed(PayloadTransferError.incomplete(expected: expectedSize, received: totalWritten).localizedDescription)
        }
        let digest = PayloadChecksum.hexString(hasher.finalize())
        return .completed(sha256: digest)
    }

    static func receiveFile(
        host: String,
        port: UInt16,
        destinationURL: URL,
        partialURL: URL,
        expectedSize: Int64,
        pinnedCert: Data,
        cancellation: TransferCancellation,
        onProgress: @escaping (Int64) -> Void
    ) -> PayloadTransferOutcome {
        var removedPartial = false
        defer {
            if !removedPartial {
                PayloadTransferCleanup.removePartial(at: partialURL)
            }
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else {
            return .failed(PayloadTransferError.invalidPeerAddress.localizedDescription)
        }

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            return .failed(PayloadTransferError.noConnection.localizedDescription)
        }
        cancellation.register(fd: fd)
        defer {
            cancellation.unregister(fd: fd)
            Darwin.close(fd)
        }
        var nosigpipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))
        var nodelay: Int32 = 1
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &nodelay, socklen_t(MemoryLayout<Int32>.size))

        // Non-blocking connect with cancellation and a 15s deadline.
        let originalFlags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, originalFlags | O_NONBLOCK)
        var connectResult: Int32 = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connectResult != 0 {
            if errno != EINPROGRESS {
                return .failed(PayloadTransferError.noConnection.localizedDescription)
            }
            let deadline = Date().addingTimeInterval(15)
            var connected = false
            while Date() < deadline {
                if cancellation.isCancelled { return .cancelled }
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let pollResult = poll(&pfd, 1, 250)
                if pollResult == 0 { continue }
                if pollResult < 0 {
                    if errno == EINTR { continue }
                    return .failed(PayloadTransferError.noConnection.localizedDescription)
                }
                var soError: Int32 = 0
                var soErrorLen = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &soErrorLen)
                if soError == 0 {
                    connected = true
                    break
                }
                connectResult = -1
                return .failed(PayloadTransferError.noConnection.localizedDescription)
            }
            guard connected else {
                return .failed(PayloadTransferError.noConnection.localizedDescription)
            }
        }
        _ = fcntl(fd, F_SETFL, originalFlags)
        if cancellation.isCancelled { return .cancelled }

        var timeout = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var handshakeTimeout = timeval(tv_sec: 15, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &handshakeTimeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &handshakeTimeout, socklen_t(MemoryLayout<timeval>.size))

        guard let ctx = SSLCreateContext(nil, .clientSide, .streamType) else {
            return .failed(PayloadTransferError.tlsHandshakeFailed.localizedDescription)
        }
        let fdPtr = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
        defer { fdPtr.deallocate() }
        fdPtr.pointee = fd
        SSLSetIOFuncs(ctx, payloadSSLRead, payloadSSLWrite)
        SSLSetConnection(ctx, UnsafeMutableRawPointer(fdPtr))
        SSLSetProtocolVersionMin(ctx, .tlsProtocol12)
        SSLSetSessionOption(ctx, .breakOnServerAuth, true)
        SSLSetSessionOption(ctx, .breakOnClientAuth, true)
        guard let transferIdentity = CertificateManager.shared.freshTransferIdentity() else {
            SSLClose(ctx)
            return .failed(PayloadTransferError.missingPinnedCertificate.localizedDescription)
        }
        SSLSetCertificate(ctx, [transferIdentity.identity] as CFArray)

        let handshake = performHandshake(ctx: ctx, cancellation: cancellation)
        if handshake == .cancelled {
            SSLClose(ctx)
            return .cancelled
        }
        if handshake == .failed {
            SSLClose(ctx)
            return .failed(PayloadTransferError.tlsHandshakeFailed.localizedDescription)
        }

        guard validatePeerCertificate(ctx: ctx, pinnedCert: pinnedCert) else {
            SSLClose(ctx)
            return .failed(PayloadTransferError.certificateMismatch.localizedDescription)
        }

        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        _ = PayloadTransferCleanup.removePartial(at: partialURL)
        guard FileManager.default.createFile(atPath: partialURL.path, contents: nil) else {
            SSLClose(ctx)
            return .failed(PayloadTransferError.destinationNotWritable.localizedDescription)
        }
        guard let fileHandle = try? FileHandle(forWritingTo: partialURL) else {
            PayloadTransferCleanup.removePartial(at: partialURL)
            removedPartial = true
            SSLClose(ctx)
            return .failed(PayloadTransferError.destinationNotWritable.localizedDescription)
        }
        do {
            try fileHandle.truncate(atOffset: 0)
        } catch {
            try? fileHandle.close()
            PayloadTransferCleanup.removePartial(at: partialURL)
            removedPartial = true
            SSLClose(ctx)
            return .failed(PayloadTransferError.destinationNotWritable.localizedDescription)
        }

        var totalReceived: Int64 = 0
        var buffer = [UInt8](repeating: 0, count: 65_536)
        var consecutiveErrors = 0
        var hasher = SHA256()
        var lastReported: Int64 = -1
        var aborted = false
        var cancelled = false
        let maxConsecutiveErrors = 10

        while totalReceived < expectedSize {
            if cancellation.isCancelled {
                cancelled = true
                break
            }
            var bytesRead = 0
            let toRead = min(buffer.count, Int(expectedSize - totalReceived))
            let readStatus = SSLRead(ctx, &buffer, toRead, &bytesRead)
            if bytesRead > 0 {
                let data = Data(buffer[0..<bytesRead])
                do {
                    try fileHandle.write(contentsOf: data)
                } catch {
                    aborted = true
                    break
                }
                hasher.update(data: data)
                totalReceived += Int64(bytesRead)
                consecutiveErrors = 0
                if totalReceived == expectedSize || lastReported < 0 || totalReceived - lastReported >= 262_144 {
                    lastReported = totalReceived
                    onProgress(totalReceived)
                }
            }
            if cancelled { break }
            if readStatus == errSSLClosedGraceful || readStatus == errSSLClosedAbort {
                break
            }
            if readStatus == errSSLWouldBlock {
                consecutiveErrors += 1
                if consecutiveErrors >= maxConsecutiveErrors { aborted = true; break }
                usleep(10_000)
                continue
            }
            if readStatus != errSecSuccess {
                consecutiveErrors += 1
                if consecutiveErrors >= maxConsecutiveErrors { aborted = true; break }
                usleep(10_000)
                continue
            }
            if bytesRead == 0 && readStatus == errSecSuccess {
                break
            }
        }

        do {
            try fileHandle.close()
        } catch {
            aborted = true
        }
        SSLClose(ctx)

        if cancelled || cancellation.isCancelled {
            PayloadTransferCleanup.removePartial(at: partialURL)
            removedPartial = true
            return .cancelled
        }
        if aborted {
            PayloadTransferCleanup.removePartial(at: partialURL)
            removedPartial = true
            return .failed(PayloadTransferError.streamFailed.localizedDescription)
        }
        if totalReceived != expectedSize {
            PayloadTransferCleanup.removePartial(at: partialURL)
            removedPartial = true
            return .failed(PayloadTransferError.incomplete(expected: expectedSize, received: totalReceived).localizedDescription)
        }

        let digest = PayloadChecksum.hexString(hasher.finalize())
        guard case .complete(let verifiedHash) = PayloadIntegrity.evaluate(
            expectedBytes: expectedSize,
            receivedBytes: totalReceived,
            computedSHA256: digest
        ) else {
            PayloadTransferCleanup.removePartial(at: partialURL)
            removedPartial = true
            return .failed(PayloadTransferError.streamFailed.localizedDescription)
        }

        // Verify the bytes actually on disk match before exposing the destination.
        if let attrs = try? FileManager.default.attributesOfItem(atPath: partialURL.path),
           let onDisk = attrs[.size] as? NSNumber,
           onDisk.int64Value != expectedSize {
            PayloadTransferCleanup.removePartial(at: partialURL)
            removedPartial = true
            return .failed(PayloadTransferError.incomplete(expected: expectedSize, received: onDisk.int64Value).localizedDescription)
        }

        do {
            try FileManager.default.createDirectory(
                at: destinationURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: partialURL)
            } else {
                try FileManager.default.moveItem(at: partialURL, to: destinationURL)
            }
            removedPartial = true
        } catch {
            PayloadTransferCleanup.removePartial(at: partialURL)
            removedPartial = true
            return .failed(PayloadTransferError.fileFinalizeFailed.localizedDescription)
        }
        return .completed(sha256: verifiedHash)
    }

    private enum HandshakeResult { case success, failed, cancelled }

    private static func performHandshake(ctx: SSLContext, cancellation: TransferCancellation) -> HandshakeResult {
        let deadline = Date().addingTimeInterval(15)
        let informational: Set<OSStatus> = [-9841, -9851, -9810]
        while true {
            if cancellation.isCancelled { return .cancelled }
            let status = SSLHandshake(ctx)
            if status == errSecSuccess { return .success }
            if status == errSSLWouldBlock || informational.contains(status) {
                if Date() > deadline { return .failed }
                usleep(5_000)
                continue
            }
            if cancellation.isCancelled { return .cancelled }
            return .failed
        }
    }

    private static func validatePeerCertificate(ctx: SSLContext, pinnedCert: Data) -> Bool {
        var trust: SecTrust?
        SSLCopyPeerTrust(ctx, &trust)
        guard let peerTrust = trust,
              let certs = SecTrustCopyCertificateChain(peerTrust) as? [SecCertificate],
              let peerCert = certs.first else {
            return false
        }
        let peerData = SecCertificateCopyData(peerCert) as Data
        let decision = ConnectionSecurityPolicy.evaluate(
            isPaired: true,
            storedCertificate: pinnedCert,
            peerCertificate: peerData
        )
        return decision.authorizesPairedSession
    }

    private enum WriteResult { case success, failure, cancelled }

    private static func writeTLS(ctx: SSLContext, data: Data, cancellation: TransferCancellation) -> WriteResult {
        var offset = 0
        var stuck = 0
        while offset < data.count {
            if cancellation.isCancelled { return .cancelled }
            var written = 0
            let status: OSStatus = data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return errSecParam }
                return SSLWrite(ctx, base + offset, data.count - offset, &written)
            }
            if written > 0 {
                offset += written
                stuck = 0
            }
            if status == errSecSuccess {
                if written == 0 && offset < data.count { return .failure }
                continue
            }
            if status == errSSLWouldBlock {
                if written == 0 {
                    stuck += 1
                    if stuck > 3000 { return .failure }
                    usleep(1_000)
                }
                continue
            }
            return .failure
        }
        return .success
    }
}

private func payloadSSLRead(connection: SSLConnectionRef, data: UnsafeMutableRawPointer, dataLength: UnsafeMutablePointer<Int>) -> OSStatus {
    let fdPtr = connection.assumingMemoryBound(to: Int32.self)
    let requested = dataLength.pointee
    let count = Darwin.read(fdPtr.pointee, data, requested)
    if count > 0 {
        dataLength.pointee = count
        return count < requested ? errSSLWouldBlock : errSecSuccess
    }
    if count == 0 {
        dataLength.pointee = 0
        return errSSLClosedGraceful
    }
    dataLength.pointee = 0
    let code = errno
    if code == EAGAIN || code == EWOULDBLOCK || code == ETIMEDOUT || code == EINTR {
        return errSSLWouldBlock
    }
    return errSecIO
}

private func payloadSSLWrite(connection: SSLConnectionRef, data: UnsafeRawPointer, dataLength: UnsafeMutablePointer<Int>) -> OSStatus {
    let fdPtr = connection.assumingMemoryBound(to: Int32.self)
    let requested = dataLength.pointee
    let count = Darwin.write(fdPtr.pointee, data, requested)
    if count > 0 {
        dataLength.pointee = count
        return count < requested ? errSSLWouldBlock : errSecSuccess
    }
    if count == 0 {
        dataLength.pointee = 0
        return errSSLClosedGraceful
    }
    dataLength.pointee = 0
    let code = errno
    if code == EAGAIN || code == EWOULDBLOCK || code == ETIMEDOUT || code == EINTR {
        return errSSLWouldBlock
    }
    return errSecIO
}

// MARK: - Observable transfer manager

@MainActor
final class TransferManager: ObservableObject {
    static let shared = TransferManager()

    typealias TransferCompletion = (PayloadTransferRecord) -> Void

    private struct TransferJob {
        let deviceId: String
        let direction: PayloadTransferDirection
        let purpose: PayloadTransferPurpose
        var filename: String
        let packetType: String?
        let extraBody: [String: AnyCodable]
        let sourceURL: URL?
        var destinationURL: URL?
        let host: String?
        let port: UInt16?
        var expectedBytes: Int64
        let cleanupSourceOnCompletion: Bool
    }

    @Published private(set) var transfers: [PayloadTransferRecord] = []
    private var jobs: [String: TransferJob] = [:]
    private var completions: [String: TransferCompletion] = [:]
    private var progressHandlers: [String: TransferCompletion] = [:]
    private var activeOperations: [String: TransferCancellation] = [:]
    private var attemptTokens: [String: UUID] = [:]

    private init() {}

    func transfers(forDevice deviceId: String) -> [PayloadTransferRecord] {
        transfers.filter { $0.deviceId == deviceId }
    }

    func transfers(forDevice deviceId: String, purpose: PayloadTransferPurpose) -> [PayloadTransferRecord] {
        transfers.filter { $0.deviceId == deviceId && $0.purpose == purpose }
    }

    func record(id: String) -> PayloadTransferRecord? {
        transfers.first { $0.id == id }
    }

    // MARK: Send

    @discardableResult
    func sendFile(
        device: Device,
        sourceURL: URL,
        filename: String? = nil,
        packetType: String = "kdeconnect.share.request",
        extraBody: [String: AnyCodable] = [:],
        purpose: PayloadTransferPurpose = .share,
        cleanupSourceOnCompletion: Bool = false,
        completion: TransferCompletion? = nil,
        progress: TransferCompletion? = nil
    ) -> String {
        let requestedName = filename ?? sourceURL.lastPathComponent
        let safeName = PayloadTransferValidation.sanitizeFilename(requestedName)
        let id = UUID().uuidString
        var record = PayloadTransferRecord(
            id: id,
            deviceId: device.id,
            direction: .send,
            purpose: purpose,
            filename: safeName,
            expectedBytes: 0,
            localURL: sourceURL
        )
        transfers.append(record)
        completions[id] = completion
        progressHandlers[id] = progress
        jobs[id] = TransferJob(
            deviceId: device.id,
            direction: .send,
            purpose: purpose,
            filename: safeName,
            packetType: packetType,
            extraBody: extraBody,
            sourceURL: sourceURL,
            destinationURL: nil,
            host: nil,
            port: nil,
            expectedBytes: 0,
            cleanupSourceOnCompletion: cleanupSourceOnCompletion
        )

        guard Config.shared.isPaired(deviceId: device.id) else {
            failBeforeStart(id: id, message: PayloadTransferError.notPaired.localizedDescription)
            return id
        }
        guard let pinnedCert = Config.shared.loadPairedDeviceCert(id: device.id),
              pinnedCert.count > 1 else {
            failBeforeStart(id: id, message: PayloadTransferError.missingPinnedCertificate.localizedDescription)
            return id
        }
        guard device.kdeConn != nil else {
            failBeforeStart(id: id, message: PayloadTransferError.noConnection.localizedDescription)
            return id
        }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: sourceURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.int64Value else {
            failBeforeStart(id: id, message: PayloadTransferError.sourceNotFound.localizedDescription)
            return id
        }
        switch PayloadTransferValidation.validateSize(fileSize) {
        case .valid: break
        case .tooLarge(let limit):
            failBeforeStart(id: id, message: PayloadTransferError.tooLarge(limit: limit).localizedDescription)
            return id
        case .missing, .nonPositive:
            failBeforeStart(id: id, message: PayloadTransferError.invalidSize.localizedDescription)
            return id
        }

        record.expectedBytes = fileSize
        updateRecord(id: id) { $0 = record }
        jobs[id]?.expectedBytes = fileSize
        _ = pinnedCert // validated; loaded fresh again at attempt start
        startSendAttempt(id: id)
        return id
    }

    // MARK: Receive

    @discardableResult
    func receiveFile(
        device: Device,
        peerHost: String? = nil,
        port: UInt16?,
        filename: String?,
        expectedSize: Int64?,
        destinationDirectory: URL,
        purpose: PayloadTransferPurpose,
        completion: TransferCompletion? = nil,
        progress: TransferCompletion? = nil
    ) -> String {
        let id = UUID().uuidString
        let safeName = filename.map { PayloadTransferValidation.sanitizeFilename($0) } ?? "download"
        var record = PayloadTransferRecord(
            id: id,
            deviceId: device.id,
            direction: .receive,
            purpose: purpose,
            filename: safeName,
            expectedBytes: max(0, expectedSize ?? 0),
            localURL: nil
        )
        transfers.append(record)
        completions[id] = completion
        progressHandlers[id] = progress
        jobs[id] = TransferJob(
            deviceId: device.id,
            direction: .receive,
            purpose: purpose,
            filename: safeName,
            packetType: nil,
            extraBody: [:],
            sourceURL: nil,
            destinationURL: nil,
            host: peerHost ?? device.kdeConn?.host,
            port: port,
            expectedBytes: max(0, expectedSize ?? 0),
            cleanupSourceOnCompletion: false
        )

        guard Config.shared.isPaired(deviceId: device.id) else {
            failBeforeStart(id: id, message: PayloadTransferError.notPaired.localizedDescription)
            return id
        }
        guard let pinnedCert = Config.shared.loadPairedDeviceCert(id: device.id),
              pinnedCert.count > 1 else {
            failBeforeStart(id: id, message: PayloadTransferError.missingPinnedCertificate.localizedDescription)
            return id
        }
        _ = pinnedCert
        guard let filename, !filename.isEmpty else {
            failBeforeStart(id: id, message: PayloadTransferError.invalidFilename.localizedDescription)
            return id
        }
        guard PayloadTransferValidation.validatePort(port) else {
            failBeforeStart(id: id, message: PayloadTransferError.invalidPort.localizedDescription)
            return id
        }
        guard let host = (peerHost ?? device.kdeConn?.host), !host.isEmpty else {
            failBeforeStart(id: id, message: PayloadTransferError.invalidPeerAddress.localizedDescription)
            return id
        }
        guard PayloadTransferValidation.isValidIPv4(host) else {
            failBeforeStart(id: id, message: PayloadTransferError.invalidPeerAddress.localizedDescription)
            return id
        }
        switch PayloadTransferValidation.validateSize(expectedSize) {
        case .valid: break
        case .tooLarge(let limit):
            failBeforeStart(id: id, message: PayloadTransferError.tooLarge(limit: limit).localizedDescription)
            return id
        case .missing, .nonPositive:
            failBeforeStart(id: id, message: PayloadTransferError.invalidSize.localizedDescription)
            return id
        }
        guard let expectedSize else {
            failBeforeStart(id: id, message: PayloadTransferError.invalidSize.localizedDescription)
            return id
        }

        do {
            try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        } catch {
            failBeforeStart(id: id, message: PayloadTransferError.destinationNotWritable.localizedDescription)
            return id
        }
        guard FileManager.default.isWritableFile(atPath: destinationDirectory.path) else {
            failBeforeStart(id: id, message: PayloadTransferError.destinationNotWritable.localizedDescription)
            return id
        }
        let uniqueName = PayloadTransferValidation.uniqueFilename(safeName) { candidate in
            FileManager.default.fileExists(atPath: destinationDirectory.appendingPathComponent(candidate).path)
        }
        guard let destinationURL = PayloadTransferValidation.resolveDestination(
            directory: destinationDirectory,
            filename: uniqueName
        ) else {
            failBeforeStart(id: id, message: PayloadTransferError.invalidFilename.localizedDescription)
            return id
        }

        record.filename = uniqueName
        record.expectedBytes = expectedSize
        record.localURL = destinationURL
        updateRecord(id: id) { $0 = record }
        jobs[id]?.filename = uniqueName
        jobs[id]?.destinationURL = destinationURL
        jobs[id]?.expectedBytes = expectedSize
        startReceiveAttempt(id: id)
        return id
    }

    // MARK: Cancel / retry

    func cancelTransfer(id: String) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        guard transfers[index].canCancel else { return }
        attemptTokens[id] = nil
        activeOperations[id]?.cancel()
        activeOperations[id] = nil
        transfers[index].markCancelled()
        notifyCompletion(for: transfers[index])
    }

    func cancelTransfers(forDevice deviceId: String, purpose: PayloadTransferPurpose? = nil) {
        let ids = transfers.filter {
            $0.deviceId == deviceId && $0.canCancel && (purpose == nil || $0.purpose == purpose)
        }.map { $0.id }
        for id in ids { cancelTransfer(id: id) }
    }

    func retryTransfer(id: String) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        guard transfers[index].canRetry, let job = jobs[id] else { return }
        guard transfers[index].markQueuedForRetry() else { return }

        switch job.direction {
        case .send:
            guard let sourceURL = job.sourceURL else {
                failBeforeStart(id: id, message: PayloadTransferError.sourceNotFound.localizedDescription)
                return
            }
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: sourceURL.path),
                  let fileSize = (attrs[.size] as? NSNumber)?.int64Value else {
                failBeforeStart(id: id, message: PayloadTransferError.sourceNotFound.localizedDescription)
                return
            }
            switch PayloadTransferValidation.validateSize(fileSize) {
            case .valid: break
            case .tooLarge(let limit):
                failBeforeStart(id: id, message: PayloadTransferError.tooLarge(limit: limit).localizedDescription)
                return
            case .missing, .nonPositive:
                failBeforeStart(id: id, message: PayloadTransferError.invalidSize.localizedDescription)
                return
            }
            updateRecord(id: id) { $0.expectedBytes = fileSize }
            jobs[id]?.expectedBytes = fileSize
            startSendAttempt(id: id)
        case .receive:
            guard job.destinationURL != nil else {
                failBeforeStart(id: id, message: PayloadTransferError.destinationNotWritable.localizedDescription)
                return
            }
            startReceiveAttempt(id: id)
        }
    }

    // MARK: Local failure record

    @discardableResult
    func reportFailure(
        deviceId: String,
        direction: PayloadTransferDirection,
        purpose: PayloadTransferPurpose,
        filename: String,
        errorMessage: String,
        localURL: URL? = nil,
        completion: TransferCompletion? = nil
    ) -> String {
        let id = UUID().uuidString
        var record = PayloadTransferRecord(
            id: id,
            deviceId: deviceId,
            direction: direction,
            purpose: purpose,
            filename: PayloadTransferValidation.sanitizeFilename(filename),
            expectedBytes: 0,
            localURL: localURL
        )
        _ = record.markFailed(errorMessage)
        transfers.append(record)
        KLog.log("[Transfer] \(direction.rawValue) \(record.filename) failed: \(record.errorMessage ?? errorMessage)")
        completion?(record)
        return id
    }

    // MARK: Attempt lifecycle

    private func startSendAttempt(id: String) {
        guard let job = jobs[id] else { return }
        guard Config.shared.isPaired(deviceId: job.deviceId),
              let pinnedCert = Config.shared.loadPairedDeviceCert(id: job.deviceId),
              pinnedCert.count > 1 else {
            failBeforeStart(id: id, message: PayloadTransferError.missingPinnedCertificate.localizedDescription)
            return
        }
        guard let device = DeviceManager.shared.devices[job.deviceId], device.kdeConn != nil else {
            failBeforeStart(id: id, message: PayloadTransferError.noConnection.localizedDescription)
            return
        }
        guard let sourceURL = job.sourceURL else {
            failBeforeStart(id: id, message: PayloadTransferError.sourceNotFound.localizedDescription)
            return
        }
        guard let listener = PayloadTransferEngine.createListener() else {
            failBeforeStart(id: id, message: PayloadTransferError.listenerFailed.localizedDescription)
            return
        }
        let cancellation = TransferCancellation()
        let token = UUID()
        attemptTokens[id] = token
        activeOperations[id] = cancellation
        cancellation.register(fd: listener.fd)
        guard updateRecordReturning(id: id, { $0.markActive() }) else {
            cancellation.unregister(fd: listener.fd)
            Darwin.close(listener.fd)
            activeOperations[id] = nil
            attemptTokens[id] = nil
            return
        }

        var body = job.extraBody
        body["filename"] = AnyCodable(PayloadTransferValidation.sanitizeFilename(job.filename))
        let packet = {
            var packet = NetworkPacket(type: job.packetType ?? "kdeconnect.share.request", body: body)
            packet.payloadSize = job.expectedBytes
            packet.payloadTransferInfo = ["port": AnyCodable(Int(listener.port))]
            return packet
        }()
        device.send(packet)
        KLog.log("[Transfer] Send packet \(packet.type) port \(listener.port) size \(job.expectedBytes)")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = PayloadTransferEngine.sendFile(
                listenerFd: listener.fd,
                sourceURL: sourceURL,
                expectedSize: job.expectedBytes,
                pinnedCert: pinnedCert,
                cancellation: cancellation,
                onProgress: { bytes in
                    Task { @MainActor [weak self] in
                        self?.handleProgress(id: id, token: token, bytes: bytes)
                    }
                }
            )
            Task { @MainActor [weak self] in
                self?.finishAttempt(id: id, token: token, outcome: outcome)
            }
        }
    }

    private func startReceiveAttempt(id: String) {
        guard let job = jobs[id] else { return }
        guard Config.shared.isPaired(deviceId: job.deviceId),
              let pinnedCert = Config.shared.loadPairedDeviceCert(id: job.deviceId),
              pinnedCert.count > 1 else {
            failBeforeStart(id: id, message: PayloadTransferError.missingPinnedCertificate.localizedDescription)
            return
        }
        guard let host = job.host, PayloadTransferValidation.isValidIPv4(host) else {
            failBeforeStart(id: id, message: PayloadTransferError.invalidPeerAddress.localizedDescription)
            return
        }
        guard let port = job.port, PayloadTransferValidation.validatePort(port) else {
            failBeforeStart(id: id, message: PayloadTransferError.invalidPort.localizedDescription)
            return
        }
        guard let destinationURL = job.destinationURL else {
            failBeforeStart(id: id, message: PayloadTransferError.destinationNotWritable.localizedDescription)
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: destinationURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } catch {
            failBeforeStart(id: id, message: PayloadTransferError.destinationNotWritable.localizedDescription)
            return
        }
        guard FileManager.default.isWritableFile(atPath: destinationURL.deletingLastPathComponent().path) else {
            failBeforeStart(id: id, message: PayloadTransferError.destinationNotWritable.localizedDescription)
            return
        }

        let cancellation = TransferCancellation()
        let token = UUID()
        attemptTokens[id] = token
        activeOperations[id] = cancellation
        guard updateRecordReturning(id: id, { $0.markActive() }) else {
            activeOperations[id] = nil
            attemptTokens[id] = nil
            return
        }
        let partialURL = PayloadTransferValidation.partialURL(for: destinationURL, token: token)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = PayloadTransferEngine.receiveFile(
                host: host,
                port: port,
                destinationURL: destinationURL,
                partialURL: partialURL,
                expectedSize: job.expectedBytes,
                pinnedCert: pinnedCert,
                cancellation: cancellation,
                onProgress: { bytes in
                    Task { @MainActor [weak self] in
                        self?.handleProgress(id: id, token: token, bytes: bytes)
                    }
                }
            )
            Task { @MainActor [weak self] in
                self?.finishAttempt(id: id, token: token, outcome: outcome)
            }
        }
    }

    private func handleProgress(id: String, token: UUID, bytes: Int64) {
        guard attemptTokens[id] == token else { return }
        updateRecord(id: id) { $0.updateProgress(bytes) }
        if let record = record(id: id) {
            progressHandlers[id]?(record)
        }
    }

    private func finishAttempt(id: String, token: UUID, outcome: PayloadTransferOutcome) {
        guard attemptTokens[id] == token else { return }
        attemptTokens[id] = nil
        activeOperations[id] = nil
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        switch outcome {
        case .completed(let sha256):
            _ = transfers[index].updateProgress(transfers[index].expectedBytes)
            if !transfers[index].markCompleted(sha256: sha256) {
                transfers[index].markFailed(PayloadTransferError.streamFailed.localizedDescription)
            }
        case .failed(let message):
            transfers[index].markFailed(message)
        case .cancelled:
            transfers[index].markCancelled()
        }
        let finished = transfers[index]
        if finished.state == .completed,
           let job = jobs[id],
           job.cleanupSourceOnCompletion,
           let source = job.sourceURL,
           source.path.hasPrefix(FileManager.default.temporaryDirectory.path) {
            try? FileManager.default.removeItem(at: source)
        }
        KLog.log("[Transfer] \(finished.direction.rawValue) \(finished.filename) \(finished.state.rawValue) \(finished.transferredBytes)/\(finished.expectedBytes)")
        notifyCompletion(for: finished)
    }

    private func failBeforeStart(id: String, message: String) {
        attemptTokens[id] = nil
        activeOperations[id]?.cancel()
        activeOperations[id] = nil
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        if transfers[index].state == .active {
            _ = transfers[index].markFailed(message)
        } else if transfers[index].state == .queued {
            _ = transfers[index].markFailed(message)
        }
        let failed = transfers[index]
        KLog.log("[Transfer] Failed before start: \(failed.errorMessage ?? message)")
        notifyCompletion(for: failed)
    }

    private func updateRecord(id: String, _ body: (inout PayloadTransferRecord) -> Void) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        body(&transfers[index])
    }

    private func updateRecordReturning(id: String, _ body: (inout PayloadTransferRecord) -> Bool) -> Bool {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return false }
        return body(&transfers[index])
    }

    private func notifyCompletion(for record: PayloadTransferRecord) {
        completions[record.id]?(record)
    }
}

#endif
