import Foundation

// MARK: - Pure SFTP protocol, validation, confinement and policies (shared with Tools/LogicTests)

enum SFTPProtocol {
    static let requestType = "kdeconnect.sftp.request"
    static let responseType = "kdeconnect.sftp"
    static let handledTypes: [String] = [requestType, responseType]
    static let outgoingTypes: [String] = [requestType]
    static let defaultPort: UInt16 = 22
    static let defaultRemotePath = "/"
    static let maxHostBytes = 255
    static let maxUserBytes = 128
    static let maxPasswordBytes = 4096
    static let maxRemotePathBytes = 4096

    /// Body sent to a paired device to ask it to start browsing.
    static func browseRequestBody() -> [String: Any] {
        ["startBrowsing": true]
    }
}

enum SFTPMessages {
    static var sshfsMissing = String(localized: "SFTP mounts require macFUSE and sshfs. Install sshfs (for example with Homebrew), then try again.")
    static var incomingServerUnsupported = String(localized: "This Mac cannot act as an SFTP server. Install sshfs on the Mac and request browsing from the Mac instead.")
    static var unpaired = String(localized: "Pair with this device before using SFTP.")
    static var disabled = String(localized: "SFTP is disabled for this device.")
    static var noSession = String(localized: "No SFTP connection details are available. Request browsing first.")
    static var invalidSession = String(localized: "The SFTP connection details from the device are invalid.")
    static var mountFailed = String(localized: "Could not mount the SFTP session.")
    static var unmountFailed = String(localized: "The SFTP mount could not be unmounted cleanly.")
    static var invalidMountPoint = String(localized: "The SFTP mount directory is not confined to Application Support.")
    static var timeout = String(localized: "Timed out mounting the SFTP session.")
}

enum SFTPRejectReason: Equatable {
    case unsupportedType
    case empty
    case malformed
    case missingHost
    case invalidHost
    case invalidPort
    case invalidUser
    case invalidPassword
    case invalidPath
}

struct SFTPConnectionInfo: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let host: String
    let port: UInt16
    let user: String
    let password: String?
    let remotePath: String

    init(
        host: String,
        port: UInt16 = SFTPProtocol.defaultPort,
        user: String = "",
        password: String? = nil,
        remotePath: String = SFTPProtocol.defaultRemotePath
    ) {
        self.host = host
        self.port = port
        self.user = user
        self.password = password
        self.remotePath = remotePath
    }

    var hasPassword: Bool {
        guard let password else { return false }
        return !password.isEmpty
    }

    /// Never includes the password. Safe for logs and UI descriptions.
    var redactedSummary: String {
        let userText = user.isEmpty ? "<default>" : user
        let passwordText = hasPassword ? "<redacted>" : "<none>"
        return "SFTP(host: \(host), port: \(port), user: \(userText), password: \(passwordText), path: \(remotePath))"
    }

    var description: String { redactedSummary }
    var debugDescription: String { redactedSummary }
}

enum SFTPIncoming: Equatable {
    case startBrowsingRequest
    case session(SFTPConnectionInfo)
    case malformed(SFTPRejectReason)
    case unsupportedType
}

enum SFTPValidation {
    private static let hostAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-:")
    private static let userAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
    private static let alphanumerics = CharacterSet.alphanumerics

    static func containsControlOrNUL(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            scalar.value == 0 || scalar.value < 0x20 || scalar.value == 0x7F
        }
    }

    static func isValidHost(_ host: String) -> Bool {
        guard !host.isEmpty,
              host.utf8.count <= SFTPProtocol.maxHostBytes,
              !host.hasPrefix("-"),
              host != ".",
              !host.contains("..") else {
            return false
        }
        guard host.unicodeScalars.allSatisfy({ $0.isASCII && hostAllowed.contains($0) }) else {
            return false
        }
        return host.unicodeScalars.contains(where: { alphanumerics.contains($0) })
    }

    static func isValidUser(_ user: String) -> Bool {
        guard !user.isEmpty,
              user.utf8.count <= SFTPProtocol.maxUserBytes,
              !user.hasPrefix("-"),
              user != ".",
              user != ".." else {
            return false
        }
        return user.unicodeScalars.allSatisfy { $0.isASCII && userAllowed.contains($0) }
    }

    static func isValidPassword(_ password: String?) -> Bool {
        guard let password, !password.isEmpty else { return true }
        guard password.utf8.count <= SFTPProtocol.maxPasswordBytes else { return false }
        return !containsControlOrNUL(password)
    }

    static func isValidRemotePath(_ path: String) -> Bool {
        guard !path.isEmpty,
              path.hasPrefix("/"),
              path.utf8.count <= SFTPProtocol.maxRemotePathBytes,
              !containsControlOrNUL(path) else {
            return false
        }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        return !components.contains("..")
    }
}

enum SFTPPacketParser {
    private static let connectionKeys = ["ip", "host", "port", "user", "username", "password", "path"]

    static func parse(type: String, body: [String: Any]) -> SFTPIncoming {
        guard SFTPProtocol.handledTypes.contains(type) else { return .unsupportedType }

        let hasConnectionFields = connectionKeys.contains { present(body, $0) != nil }
        let rawStartBrowsing = present(body, "startBrowsing") ?? present(body, "start_browsing")

        if type == SFTPProtocol.requestType {
            // Request shape: connection details are tolerated in either packet type.
            if hasConnectionFields && rawStartBrowsing == nil {
                return parseSession(body)
            }
            if let rawStartBrowsing, parseBool(rawStartBrowsing) == nil {
                return .malformed(.malformed)
            }
            // A missing startBrowsing flag is tolerated as a browse request.
            return .startBrowsingRequest
        }

        // Response packet type: a browse request shape is tolerated as well.
        if let rawStartBrowsing, !hasConnectionFields {
            if parseBool(rawStartBrowsing) == nil {
                return .malformed(.malformed)
            }
            return .startBrowsingRequest
        }
        return parseSession(body)
    }

    private static func parseSession(_ body: [String: Any]) -> SFTPIncoming {
        let rawHost = present(body, "ip") ?? present(body, "host")
        guard let rawHost else { return .malformed(.missingHost) }
        guard let hostString = rawHost as? String else { return .malformed(.invalidHost) }
        let host = hostString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SFTPValidation.isValidHost(host) else { return .malformed(.invalidHost) }

        var port = SFTPProtocol.defaultPort
        if let rawPort = present(body, "port") {
            guard let parsed = parseInteger(rawPort), let safePort = UInt16(exactly: parsed),
                  safePort > 0 else {
                return .malformed(.invalidPort)
            }
            port = safePort
        }

        var user = ""
        if let rawUser = present(body, "user") ?? present(body, "username") {
            guard let userString = rawUser as? String else { return .malformed(.invalidUser) }
            let trimmed = userString.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                guard SFTPValidation.isValidUser(trimmed) else { return .malformed(.invalidUser) }
                user = trimmed
            }
        }

        var password: String?
        if let rawPassword = present(body, "password") {
            guard let passwordString = rawPassword as? String,
                  SFTPValidation.isValidPassword(passwordString) else {
                return .malformed(.invalidPassword)
            }
            password = passwordString.isEmpty ? nil : passwordString
        }

        var remotePath = SFTPProtocol.defaultRemotePath
        if let rawPath = present(body, "path") {
            guard let pathString = rawPath as? String else { return .malformed(.invalidPath) }
            let trimmed = pathString.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                remotePath = SFTPProtocol.defaultRemotePath
            } else {
                guard SFTPValidation.isValidRemotePath(trimmed) else { return .malformed(.invalidPath) }
                remotePath = trimmed
            }
        }

        return .session(SFTPConnectionInfo(
            host: host,
            port: port,
            user: user,
            password: password,
            remotePath: remotePath
        ))
    }

    private static func present(_ body: [String: Any], _ key: String) -> Any? {
        guard let value = body[key], !(value is NSNull) else { return nil }
        return value
    }

    private static func parseBool(_ value: Any?) -> Bool? {
        guard let value, !(value is NSNull) else { return nil }
        if let flag = value as? Bool { return flag }
        if let integer = parseInteger(value) {
            if integer == 0 { return false }
            if integer == 1 { return true }
            return nil
        }
        if let string = value as? String {
            switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes":
                return true
            case "false", "0", "no":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    private static func parseInteger(_ value: Any) -> Int? {
        guard !(value is Bool) else { return nil }
        if let integer = value as? Int { return integer }
        if let integer = value as? Int64 { return Int(exactly: integer) }
        if let double = value as? Double {
            guard double.isFinite, double == double.rounded() else { return nil }
            return Int(exactly: double)
        }
        if let string = value as? String {
            return Int(string.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }
}

enum SFTPPathPolicy {
    static let rootFolderName = "Apfelbindung"
    static let sftpFolderName = "SFTP"
    static let maxDeviceIdBytes = 128
    static let invalidDeviceId = "_invalid_"

    /// Maps any device ID to a single safe path component. Only ASCII letters,
    /// digits, `-` and `_` survive; everything else (including `.`, `/`, `\`,
    /// `:`, NUL and Unicode separators) becomes `_`, so traversal is impossible.
    static func sanitizedDeviceId(_ raw: String) -> String {
        var result = ""
        for scalar in raw.unicodeScalars {
            let value = scalar.value
            let isAllowed = (value >= 48 && value <= 57)
                || (value >= 65 && value <= 90)
                || (value >= 97 && value <= 122)
                || value == 45 // -
                || value == 95 // _
            if isAllowed {
                result.unicodeScalars.append(scalar)
            } else {
                result.append("_")
            }
        }
        if result.isEmpty { return invalidDeviceId }
        if result.utf8.count > maxDeviceIdBytes {
            result = String(result.prefix(maxDeviceIdBytes))
            if result.isEmpty { return invalidDeviceId }
        }
        if result == "." || result == ".." { return invalidDeviceId }
        return result
    }

    static func sftpBaseDirectory(appSupportRoot: URL) -> URL {
        appSupportRoot
            .appendingPathComponent(rootFolderName, isDirectory: true)
            .appendingPathComponent(sftpFolderName, isDirectory: true)
    }

    static func mountDirectory(for deviceId: String, appSupportRoot: URL) -> URL {
        sftpBaseDirectory(appSupportRoot: appSupportRoot)
            .appendingPathComponent(sanitizedDeviceId(deviceId), isDirectory: true)
    }

    /// True only when `candidate` is a strict descendant of `base` lexically,
    /// with no `..`, `.` or empty components in the relative path.
    static func isConfined(_ candidate: URL, under base: URL) -> Bool {
        let baseComponents = base.standardizedFileURL.pathComponents
        let candidateComponents = candidate.standardizedFileURL.pathComponents
        guard candidateComponents.count > baseComponents.count else { return false }
        guard Array(candidateComponents.prefix(baseComponents.count)) == baseComponents else { return false }
        let relative = candidateComponents.dropFirst(baseComponents.count)
        return !relative.isEmpty && !relative.contains { component in
            component.isEmpty || component == "." || component == ".."
        }
    }
}

enum SSHFSLocator {
    static let standardPaths: [String] = [
        "/opt/homebrew/bin/sshfs",
        "/usr/local/bin/sshfs",
        "/usr/bin/sshfs"
    ]

    static func locate(isExecutable: (String) -> Bool) -> String? {
        standardPaths.first(where: isExecutable)
    }

    static func locate() -> String? {
        locate { path in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                && !isDirectory.boolValue
                && FileManager.default.isExecutableFile(atPath: path)
        }
    }
}

enum SFTPState: Equatable {
    case unavailable(reason: String)
    case ready
    case mounting
    case mounted(path: String)
    case failed(reason: String)

    var isMounted: Bool {
        if case .mounted = self { return true }
        return false
    }
}

enum SFTPPolicy {
    enum IncomingDecision: Equatable {
        case ignoreUnpaired
        case ignoreDisabled
        case ignoreUnsupportedType
        case unsupportedServerRequest
        /// Validated session details are stored as pending; mounting requires an
        /// explicit local user action and never happens automatically.
        case storeSession
        case rejectMalformed(SFTPRejectReason)
    }

    enum OutgoingDecision: Equatable {
        case ignoreUnpaired
        case ignoreDisabled
        case unavailable(reason: String)
        case sendBrowseRequest
        case mount
    }

    static func incomingDecision(
        for incoming: SFTPIncoming,
        isPaired: Bool,
        isPluginEnabled: Bool
    ) -> IncomingDecision {
        guard isPaired else { return .ignoreUnpaired }
        guard isPluginEnabled else { return .ignoreDisabled }
        switch incoming {
        case .startBrowsingRequest:
            return .unsupportedServerRequest
        case .session:
            // Never auto-mount an incoming session; store it so the user can
            // explicitly confirm mounting from the UI.
            return .storeSession
        case .malformed(let reason):
            return .rejectMalformed(reason)
        case .unsupportedType:
            return .ignoreUnsupportedType
        }
    }

    static func requestBrowsingDecision(
        isPaired: Bool,
        isPluginEnabled: Bool,
        sshfsPath: String?
    ) -> OutgoingDecision {
        guard isPaired else { return .ignoreUnpaired }
        guard isPluginEnabled else { return .ignoreDisabled }
        guard sshfsPath != nil else { return .unavailable(reason: SFTPMessages.sshfsMissing) }
        return .sendBrowseRequest
    }

    static func mountDecision(
        isPaired: Bool,
        isPluginEnabled: Bool,
        sshfsPath: String?,
        hasSession: Bool
    ) -> OutgoingDecision {
        guard isPaired else { return .ignoreUnpaired }
        guard isPluginEnabled else { return .ignoreDisabled }
        guard sshfsPath != nil else { return .unavailable(reason: SFTPMessages.sshfsMissing) }
        guard hasSession else { return .unavailable(reason: SFTPMessages.noSession) }
        return .mount
    }
}

struct SFTPLifecycle: Equatable {
    private(set) var state: SFTPState
    private(set) var session: SFTPConnectionInfo?
    private(set) var mountPath: String?
    private(set) var sshfsPath: String?

    var hasSession: Bool { session != nil }

    init(sshfsPath: String?) {
        self.sshfsPath = sshfsPath
        self.state = sshfsPath == nil
            ? .unavailable(reason: SFTPMessages.sshfsMissing)
            : .ready
    }

    mutating func refreshAvailability(sshfsPath: String?) {
        self.sshfsPath = sshfsPath
        if sshfsPath == nil {
            switch state {
            case .mounted, .mounting:
                return
            default:
                state = .unavailable(reason: SFTPMessages.sshfsMissing)
            }
        } else if case .unavailable = state {
            state = .ready
        }
    }

    mutating func acceptSession(_ info: SFTPConnectionInfo) {
        session = info
        if sshfsPath == nil {
            state = .unavailable(reason: SFTPMessages.sshfsMissing)
        } else {
            switch state {
            case .mounted, .mounting:
                break
            default:
                state = .ready
            }
        }
    }

    @discardableResult
    mutating func beginMount(at mountPoint: URL) -> Bool {
        guard sshfsPath != nil else {
            state = .unavailable(reason: SFTPMessages.sshfsMissing)
            return false
        }
        guard session != nil else {
            state = .failed(reason: SFTPMessages.noSession)
            return false
        }
        mountPath = mountPoint.path
        state = .mounting
        return true
    }

    mutating func markMounted(path: String) {
        mountPath = path
        state = .mounted(path: path)
    }

    mutating func markMountFailed(reason: String) {
        mountPath = nil
        state = .failed(reason: reason)
    }

    @discardableResult
    mutating func markUnsupportedServerRequest() -> SFTPState {
        switch state {
        case .mounted, .mounting:
            break
        default:
            state = .unavailable(reason: SFTPMessages.incomingServerUnsupported)
        }
        return state
    }

    @discardableResult
    mutating func cleanup() -> SFTPState {
        session = nil
        mountPath = nil
        state = sshfsPath == nil
            ? .unavailable(reason: SFTPMessages.sshfsMissing)
            : .ready
        return state
    }
}

struct SSHFSMountCommand: Equatable {
    let executablePath: String
    let arguments: [String]
    let mountPoint: String
    let usesPasswordStdin: Bool
}

enum SSHFSCommandBuilder {
    static func build(
        info: SFTPConnectionInfo,
        mountPoint: URL,
        sshfsPath: String
    ) -> SSHFSMountCommand? {
        guard SFTPValidation.isValidHost(info.host),
              info.port > 0,
              info.user.isEmpty || SFTPValidation.isValidUser(info.user),
              SFTPValidation.isValidPassword(info.password),
              SFTPValidation.isValidRemotePath(info.remotePath),
              sshfsPath.hasPrefix("/"),
              !SFTPValidation.containsControlOrNUL(sshfsPath),
              mountPoint.path.hasPrefix("/"),
              !SFTPValidation.containsControlOrNUL(mountPoint.path) else {
            return nil
        }
        let source = sourceSpec(user: info.user, host: info.host, remotePath: info.remotePath)
        var arguments: [String] = [
            source,
            mountPoint.path,
            "-p", String(info.port),
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "reconnect",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=3",
            "-o", "NumberOfPasswordPrompts=1",
            "-o", "ConnectTimeout=15"
        ]
        let usesPasswordStdin = info.hasPassword
        if usesPasswordStdin {
            arguments.append(contentsOf: ["-o", "password_stdin"])
        }
        return SSHFSMountCommand(
            executablePath: sshfsPath,
            arguments: arguments,
            mountPoint: mountPoint.path,
            usesPasswordStdin: usesPasswordStdin
        )
    }

    static func sourceSpec(user: String, host: String, remotePath: String) -> String {
        let hostPart: String
        if host.contains(":") && !(host.hasPrefix("[") && host.hasSuffix("]")) {
            hostPart = "[\(host)]"
        } else {
            hostPart = host
        }
        let target = user.isEmpty ? hostPart : "\(user)@\(hostPart)"
        return "\(target):\(remotePath)"
    }

    /// Password bytes are written to sshfs stdin (`-o password_stdin`), never
    /// passed in argv or environment, and never written to a temp file.
    static func passwordStdinData(for info: SFTPConnectionInfo) -> Data? {
        guard let password = info.password, !password.isEmpty else { return nil }
        return Data((password + "\n").utf8)
    }
}

struct SFTPUnmountCommand: Equatable {
    let executablePath: String
    let arguments: [String]
}

enum SFTPUnmountCommandBuilder {
    static let umountPath = "/sbin/umount"

    static func build(mountPoint: URL) -> SFTPUnmountCommand? {
        let path = mountPoint.path
        guard path.hasPrefix("/"),
              !SFTPValidation.containsControlOrNUL(path) else {
            return nil
        }
        return SFTPUnmountCommand(executablePath: umountPath, arguments: [path])
    }
}

enum SFTPRedactor {
    static let placeholder = "<redacted>"

    static func redact(_ text: String, secrets: [String], maxLength: Int = 512) -> String {
        var result = text
        for secret in secrets where !secret.isEmpty {
            result = result.replacingOccurrences(of: secret, with: placeholder)
        }
        guard result.utf8.count > maxLength else { return result }
        var bounded = ""
        var used = 0
        for character in result {
            let piece = String(character)
            let bytes = piece.utf8.count
            if used + bytes > maxLength { break }
            bounded.append(character)
            used += bytes
        }
        return bounded
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

private final class SFTPStderrBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let limit: Int

    init(limit: Int = 4096) {
        self.limit = limit
    }

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard data.count < limit else { return }
        let remaining = limit - data.count
        data.append(chunk.prefix(remaining))
    }

    func snapshot() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

@MainActor
final class SFTPService {
    private var lifecycle: SFTPLifecycle
    private var activeProcess: Process?
    private var mountTimeoutWorkItem: DispatchWorkItem?
    private let locateSSHFS: () -> String?
    private let appSupportRoot: URL
    private let deviceId: String
    private let mountTimeout: TimeInterval

    private(set) var lastError: String?
    var onStateChange: ((SFTPState, String?, String?) -> Void)?

    var state: SFTPState { lifecycle.state }
    var sshfsPath: String? { lifecycle.sshfsPath }
    var mountPath: String? { lifecycle.mountPath }
    var sessionSummary: String? { lifecycle.session?.redactedSummary }
    var hasSession: Bool { lifecycle.hasSession }

    init(
        deviceId: String,
        locateSSHFS: @escaping () -> String? = { SSHFSLocator.locate() },
        appSupportRoot: URL? = nil,
        mountTimeout: TimeInterval = 20
    ) {
        let locatedPath = locateSSHFS()
        self.deviceId = deviceId
        self.locateSSHFS = locateSSHFS
        self.appSupportRoot = appSupportRoot ?? SFTPService.defaultAppSupportRoot()
        self.mountTimeout = mountTimeout
        self.lifecycle = SFTPLifecycle(sshfsPath: locatedPath)
    }

    static func defaultAppSupportRoot() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support")
    }

    func refreshAvailability() {
        let path = locateSSHFS()
        lifecycle.refreshAvailability(sshfsPath: path)
        if path == nil {
            lastError = SFTPMessages.sshfsMissing
        } else if lastError == SFTPMessages.sshfsMissing {
            lastError = nil
        }
        publish()
    }

    func acceptSession(_ info: SFTPConnectionInfo) {
        lifecycle.acceptSession(info)
        lastError = lifecycle.sshfsPath == nil ? SFTPMessages.sshfsMissing : nil
        if lifecycle.sshfsPath == nil {
            KLog.log("[SFTP] Session received but sshfs is unavailable", level: .warn)
        }
        publish()
    }

    func mountSession() {
        if case .mounting = lifecycle.state { return }
        if case .mounted = lifecycle.state { return }
        guard let sshfsPath = lifecycle.sshfsPath else {
            reportUnavailable(SFTPMessages.sshfsMissing)
            return
        }
        guard let info = lifecycle.session else {
            lifecycle.markMountFailed(reason: SFTPMessages.noSession)
            lastError = SFTPMessages.noSession
            publish()
            return
        }

        let baseDirectory = SFTPPathPolicy.sftpBaseDirectory(appSupportRoot: appSupportRoot)
        let mountDirectory = SFTPPathPolicy.mountDirectory(for: deviceId, appSupportRoot: appSupportRoot)
        guard SFTPPathPolicy.isConfined(mountDirectory, under: baseDirectory) else {
            lifecycle.markMountFailed(reason: SFTPMessages.invalidMountPoint)
            lastError = SFTPMessages.invalidMountPoint
            publish()
            KLog.log("[SFTP] Refusing mount outside confined directory", level: .error)
            return
        }

        do {
            try FileManager.default.createDirectory(
                at: baseDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.createDirectory(
                at: mountDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            let message = "\(SFTPMessages.mountFailed) \(error.localizedDescription)"
            lifecycle.markMountFailed(reason: message)
            lastError = message
            publish()
            KLog.log("[SFTP] Could not create confined mount directory", level: .error)
            return
        }
        guard SFTPPathPolicy.isConfined(mountDirectory, under: baseDirectory) else {
            lifecycle.markMountFailed(reason: SFTPMessages.invalidMountPoint)
            lastError = SFTPMessages.invalidMountPoint
            publish()
            return
        }

        guard let command = SSHFSCommandBuilder.build(
            info: info,
            mountPoint: mountDirectory,
            sshfsPath: sshfsPath
        ) else {
            let message = SFTPMessages.invalidSession
            lifecycle.markMountFailed(reason: message)
            lastError = message
            publish()
            KLog.log("[SFTP] Refusing to mount with invalid session details", level: .warn)
            return
        }

        guard lifecycle.beginMount(at: mountDirectory) else {
            lastError = SFTPMessages.noSession
            publish()
            return
        }
        lastError = nil
        publish()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.executablePath)
        process.arguments = command.arguments
        process.standardOutput = FileHandle.nullDevice

        let stderrPipe = Pipe()
        let stderrBuffer = SFTPStderrBuffer()
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                stderrBuffer.append(chunk)
            }
        }
        process.standardError = stderrPipe
        var stdinPipe: Pipe?
        if command.usesPasswordStdin {
            let pipe = Pipe()
            process.standardInput = pipe
            stdinPipe = pipe
        } else {
            process.standardInput = FileHandle.nullDevice
        }

        let secret = info.password
        let mountPath = mountDirectory.path
        activeProcess = process

        process.terminationHandler = { [weak self] finishedProcess in
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            let stderrData = stderrBuffer.snapshot()
            try? stderrPipe.fileHandleForReading.close()
            let stderrText = String(data: stderrData, encoding: .utf8) ?? ""
            let status = finishedProcess.terminationStatus
            let reason = finishedProcess.terminationReason
            let finishedPID = finishedProcess.processIdentifier
            let redacted = SFTPRedactor.redact(stderrText, secrets: [secret ?? ""])
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.activeProcess?.processIdentifier == finishedPID else { return }
                self.activeProcess = nil
                self.mountTimeoutWorkItem?.cancel()
                self.mountTimeoutWorkItem = nil
                if status == 0 && reason == .exit {
                    self.lifecycle.markMounted(path: mountPath)
                    self.lastError = nil
                    self.publish()
                    KLog.log("[SFTP] Mounted SFTP session in confined directory")
                } else {
                    let message = redacted.isEmpty
                        ? SFTPMessages.mountFailed
                        : "\(SFTPMessages.mountFailed) \(redacted)"
                    self.lifecycle.markMountFailed(reason: message)
                    self.lastError = message
                    self.publish()
                    KLog.log("[SFTP] Mount failed (exit \(status)): \(redacted)", level: .error)
                }
            }
        }

        do {
            try process.run()
            if let stdinPipe {
                if let data = SSHFSCommandBuilder.passwordStdinData(for: info) {
                    try? stdinPipe.fileHandleForWriting.write(contentsOf: data)
                }
                try? stdinPipe.fileHandleForWriting.close()
            }
        } catch {
            activeProcess = nil
            process.terminationHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            if let stdinPipe { try? stdinPipe.fileHandleForWriting.close() }
            try? stderrPipe.fileHandleForReading.close()
            let message = "\(SFTPMessages.mountFailed) \(error.localizedDescription)"
            lifecycle.markMountFailed(reason: message)
            lastError = message
            publish()
            KLog.log("[SFTP] Could not launch sshfs", level: .error)
            return
        }

        if mountTimeout > 0 {
            let workItem = DispatchWorkItem { [weak self, weak process] in
                Task { @MainActor [weak self] in
                    guard let self, let process, self.activeProcess === process, process.isRunning else { return }
                    process.terminate()
                    self.activeProcess = nil
                    self.mountTimeoutWorkItem = nil
                    self.lifecycle.markMountFailed(reason: SFTPMessages.timeout)
                    self.lastError = SFTPMessages.timeout
                    self.publish()
                    KLog.log("[SFTP] Mount timed out", level: .error)
                }
            }
            mountTimeoutWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + mountTimeout, execute: workItem)
        }
    }

    func unmount() {
        mountTimeoutWorkItem?.cancel()
        mountTimeoutWorkItem = nil
        if let process = activeProcess {
            process.terminationHandler = nil
            if process.isRunning { process.terminate() }
            activeProcess = nil
        }

        var unmountFailed = false
        if case .mounted(let path) = lifecycle.state {
            unmountFailed = !performUnmount(at: path)
        }
        _ = lifecycle.cleanup()
        lastError = unmountFailed ? SFTPMessages.unmountFailed : nil
        if unmountFailed {
            KLog.log("[SFTP] Unmount failed", level: .warn)
        }
        publish()
    }

    func reportUnavailable(_ reason: String) {
        lastError = reason
        if reason == SFTPMessages.sshfsMissing {
            lifecycle.refreshAvailability(sshfsPath: nil)
        }
        publish()
    }

    func reportUnsupportedServerRequest() {
        lastError = SFTPMessages.incomingServerUnsupported
        _ = lifecycle.markUnsupportedServerRequest()
        publish()
    }

    func rejectInvalidSession(reason: String) {
        lastError = reason
        switch lifecycle.state {
        case .mounted, .mounting:
            break
        default:
            lifecycle.markMountFailed(reason: reason)
        }
        publish()
    }

    private func performUnmount(at path: String) -> Bool {
        guard let command = SFTPUnmountCommandBuilder.build(mountPoint: URL(fileURLWithPath: path)) else {
            return false
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.executablePath)
        process.arguments = command.arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return false }
        if let contents = try? FileManager.default.contentsOfDirectory(atPath: path), contents.isEmpty {
            try? FileManager.default.removeItem(atPath: path)
        }
        return true
    }

    private func publish() {
        onStateChange?(lifecycle.state, lastError, sessionSummary)
    }
}

#endif
