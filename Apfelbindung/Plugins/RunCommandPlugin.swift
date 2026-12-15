import Foundation

// MARK: - Pure run-command protocol, policy, state and process helpers (shared with Tools/LogicTests)

enum RunCommandPacketCodec {
    static let listType = "kdeconnect.runcommand"
    static let requestType = "kdeconnect.runcommand.request"
    static let outputType = "kdeconnect.runcommand.output"

    static let maxIdentifierBytes = 256
    static let maxListNameBytes = 256
    static let maxOutputLinesPerPacket = 5

    struct ListEntry: Equatable {
        let id: String
        let name: String
    }

    enum Request: Equatable {
        case requestCommandList
        case stop
        case setup
        case run(String)
        case invalid
    }

    /// Display-only command string sent in the Android/desktop list packet and
    /// `commandStarted` packet. Never executed through a shell: process launch
    /// always uses `RunCommandProcessSpec` (`executableURL` + exact arguments).
    static func displayCommandString(for command: RunCommand) -> String {
        ([command.executable] + command.arguments).map(displayQuote).joined(separator: " ")
    }

    private static func displayQuote(_ value: String) -> String {
        if value.isEmpty { return "''" }
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@%+=:,./-")
        if value.unicodeScalars.allSatisfy({ safe.contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Android/desktop list packet body: `commandList` is a JSON string mapping
    /// command key -> {"name": displayName, "command": displayCommand}.
    /// `canAddCommand` stays false because remote setup/add is not implemented.
    static func encodeListBody(_ commands: [RunCommand], canAddCommand: Bool = false) -> [String: Any] {
        var commandMap: [String: [String: String]] = [:]
        for command in commands {
            commandMap[command.id] = [
                "name": command.name,
                "command": displayCommandString(for: command)
            ]
        }
        let data = (try? JSONSerialization.data(withJSONObject: commandMap, options: [.sortedKeys])) ?? Data("{}".utf8)
        return [
            "commandList": String(decoding: data, as: UTF8.self),
            "canAddCommand": canAddCommand
        ]
    }

    /// Tolerantly decodes a command list from the Android JSON string,
    /// direct `commandList` containers, legacy nested `commands`/`commandlist`
    /// maps/arrays or the legacy flat id -> name map. Invalid entries are
    /// ignored; duplicates keep the first occurrence.
    static func parseListBody(_ body: [String: Any]) -> [ListEntry] {
        var entries: [ListEntry] = []
        var seen = Set<String>()

        func append(idCandidate: Any?, nameCandidate: Any?) {
            guard let rawId = idCandidate as? String,
                  let id = sanitizeIdentifier(rawId),
                  let rawName = nameCandidate as? String else { return }
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.utf8.count <= maxListNameBytes else { return }
            guard seen.insert(id).inserted else { return }
            entries.append(ListEntry(id: id, name: name))
        }

        func parseMapOrArray(_ container: Any) {
            if let dict = container as? [String: Any] {
                for (key, value) in dict {
                    if let object = value as? [String: Any] {
                        append(
                            idCandidate: key,
                            nameCandidate: object["name"] ?? object["label"] ?? object["command"]
                        )
                    } else {
                        append(idCandidate: key, nameCandidate: value)
                    }
                }
            } else if let array = container as? [Any] {
                for item in array {
                    guard let object = item as? [String: Any] else { continue }
                    append(
                        idCandidate: object["id"] ?? object["key"],
                        nameCandidate: object["name"] ?? object["label"]
                    )
                }
            }
        }

        func parseContainer(_ container: Any) {
            if let string = container as? String {
                guard let data = string.data(using: .utf8),
                      let parsed = try? JSONSerialization.jsonObject(with: data, options: []) else { return }
                parseMapOrArray(parsed)
                return
            }
            parseMapOrArray(container)
        }

        if let commandList = body["commandList"] {
            parseContainer(commandList)
        } else if let nested = body["commands"] ?? body["commandlist"] {
            parseContainer(nested)
        } else {
            for (key, value) in body where key != "canAddCommand" {
                append(idCandidate: key, nameCandidate: value)
            }
        }

        return entries.sorted { $0.id < $1.id }
    }

    /// Parses `kdeconnect.runcommand.request` bodies from Android/desktop and
    /// legacy peers: `requestCommandList`, `stop`, `setup`, or a command key
    /// (`key`, with legacy `command` fallback).
    static func parseRequest(_ body: [String: Any]) -> Request {
        if isTruthy(body["requestCommandList"]) { return .requestCommandList }
        if let rawKey = present(body, "key") {
            guard let string = rawKey as? String, let id = sanitizeIdentifier(string) else { return .invalid }
            return .run(id)
        }
        if let rawLegacy = present(body, "command") {
            guard let string = rawLegacy as? String, let id = sanitizeIdentifier(string) else { return .invalid }
            return .run(id)
        }
        if isTruthy(body["setup"]) { return .setup }
        if isTruthy(body["stop"]) { return .stop }
        return .invalid
    }

    /// Returns the run identifier for a `key`/legacy `command` request only;
    /// control requests return nil.
    static func parseRequestIdentifier(_ body: [String: Any]) -> String? {
        if case .run(let id) = parseRequest(body) { return id }
        return nil
    }

    static func encodeStartedBody(commandDisplay: String, executionId: Int) -> [String: Any] {
        ["commandStarted": true, "command": commandDisplay, "id": executionId]
    }

    static func encodeOutputBody(stdout: [String], stderr: [String], executionId: Int) -> [String: Any] {
        ["commandOutput": true, "stdout": stdout, "stderr": stderr, "id": executionId]
    }

    static func encodeFinishedBody(success: Bool, exitCode: Int, executionId: Int) -> [String: Any] {
        ["commandFinished": true, "success": success, "exitCode": exitCode, "id": executionId]
    }

    static func encodeFinishedBody(outcome: RunCommandOutcome, executionId: Int) -> [String: Any] {
        encodeFinishedBody(success: outcome.succeeded, exitCode: Int(outcome.exitCode), executionId: executionId)
    }

    /// Splits process output into output lines without trailing line endings.
    static func lineChunks(_ text: String, maxLines: Int = maxOutputLinesPerPacket) -> [[String]] {
        guard maxLines > 0, !text.isEmpty else { return [] }
        var lines = text.components(separatedBy: "\n")
        if let last = lines.last, last.isEmpty { lines.removeLast() }
        lines = lines.map { line in line.hasSuffix("\r") ? String(line.dropLast()) : line }
        guard !lines.isEmpty else { return [] }
        var chunks: [[String]] = []
        var index = 0
        while index < lines.count {
            let end = min(index + maxLines, lines.count)
            chunks.append(Array(lines[index..<end]))
            index = end
        }
        return chunks
    }

    /// Chunked `commandOutput` packets (at most 5 lines each) for an outcome.
    static func encodeOutputBodies(outcome: RunCommandOutcome, executionId: Int) -> [[String: Any]] {
        var bodies: [[String: Any]] = []
        for chunk in lineChunks(outcome.stdout) {
            bodies.append(encodeOutputBody(stdout: chunk, stderr: [], executionId: executionId))
        }
        for chunk in lineChunks(outcome.stderr) {
            bodies.append(encodeOutputBody(stdout: [], stderr: chunk, executionId: executionId))
        }
        return bodies
    }

    static func sanitizeIdentifier(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maxIdentifierBytes else { return nil }
        let hasUnsafeScalar = trimmed.unicodeScalars.contains { scalar in
            scalar.value == 0 || scalar.value < 0x20 || scalar.value == 0x7F
        }
        guard !hasUnsafeScalar else { return nil }
        return trimmed
    }

    private static func present(_ body: [String: Any], _ key: String) -> Any? {
        guard let value = body[key], !(value is NSNull) else { return nil }
        return value
    }

    private static func isTruthy(_ value: Any?) -> Bool {
        guard let value, !(value is NSNull) else { return false }
        if let bool = value as? Bool { return bool }
        if let string = value as? String {
            switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes": return true
            default: return false
            }
        }
        if let number = value as? NSNumber {
            let type = String(cString: number.objCType)
            if type == "c" || type == "B" { return number.boolValue }
            return number.doubleValue != 0
        }
        return false
    }
}

enum RunCommandDecision: Equatable {
    case rejectInvalid
    case rejectUnknown
    case execute(RunCommand)
    case requireConfirmation(RunCommand)
}

/// Resolves a requested command id/name against the configured list. Unknown
/// or ambiguous identifiers are rejected without execution.
enum RunCommandPolicy {
    static func decision(body: [String: Any], commands: [RunCommand]) -> RunCommandDecision {
        guard let identifier = RunCommandPacketCodec.parseRequestIdentifier(body) else {
            return .rejectInvalid
        }
        return decision(identifier: identifier, commands: commands)
    }

    static func decision(identifier: String, commands: [RunCommand]) -> RunCommandDecision {
        if let match = commands.first(where: { $0.id == identifier }) {
            return match.requiresConfirmation ? .requireConfirmation(match) : .execute(match)
        }
        let nameMatches = commands.filter { $0.name == identifier }
        guard nameMatches.count == 1, let match = nameMatches.first else {
            return .rejectUnknown
        }
        return match.requiresConfirmation ? .requireConfirmation(match) : .execute(match)
    }
}

struct RunCommandPendingConfirmation: Equatable {
    let commandId: String
    let commandName: String
    let deviceId: String
    let requestedAt: Date
}

enum RunCommandRequestHandling: Equatable {
    case ignoredUnpaired
    case ignoredDisconnected
    case requestCommandList
    case stopRequested
    case setupIgnored
    case rejectedInvalid
    case rejectedUnknown
    case rejectedConfirmationPending
    case awaitingConfirmation(RunCommandPendingConfirmation)
    case execute(RunCommand)
}

enum RunCommandConfirmationResolution: Equatable {
    case noPending
    case cancelled(RunCommandPendingConfirmation)
    case commandRemoved(RunCommandPendingConfirmation)
    case execute(RunCommand)
}

/// Per-device run-command state: configured command snapshot, at most one
/// pending confirmation, and the last execution outcome. Commands marked
/// `requiresConfirmation` never transition to `.execute` without an explicit
/// `resolvePending(allow: true)` call from the local UI.
struct RunCommandStateMachine {
    private(set) var commands: [RunCommand] = []
    private(set) var pendingConfirmation: RunCommandPendingConfirmation?
    private(set) var lastOutcome: RunCommandOutcome?

    init(commands: [RunCommand] = []) {
        self.commands = commands
    }

    mutating func updateCommands(_ commands: [RunCommand]) {
        self.commands = commands
        if let pending = pendingConfirmation,
           !commands.contains(where: { $0.id == pending.commandId }) {
            pendingConfirmation = nil
        }
    }

    mutating func handleRequest(
        isPaired: Bool,
        isConnected: Bool,
        body: [String: Any],
        deviceId: String,
        now: Date
    ) -> RunCommandRequestHandling {
        guard isPaired else { return .ignoredUnpaired }
        guard isConnected else { return .ignoredDisconnected }
        switch RunCommandPacketCodec.parseRequest(body) {
        case .requestCommandList:
            return .requestCommandList
        case .stop:
            return .stopRequested
        case .setup:
            return .setupIgnored
        case .run(let identifier):
            switch RunCommandPolicy.decision(identifier: identifier, commands: commands) {
            case .rejectInvalid:
                return .rejectedInvalid
            case .rejectUnknown:
                return .rejectedUnknown
            case .execute(let command):
                return .execute(command)
            case .requireConfirmation(let command):
                if pendingConfirmation != nil {
                    return .rejectedConfirmationPending
                }
                let pending = RunCommandPendingConfirmation(
                    commandId: command.id,
                    commandName: command.name,
                    deviceId: deviceId,
                    requestedAt: now
                )
                pendingConfirmation = pending
                return .awaitingConfirmation(pending)
            }
        case .invalid:
            return .rejectedInvalid
        }
    }

    mutating func resolvePending(allow: Bool) -> RunCommandConfirmationResolution {
        guard let pending = pendingConfirmation else { return .noPending }
        pendingConfirmation = nil
        guard allow else { return .cancelled(pending) }
        guard let command = commands.first(where: { $0.id == pending.commandId }) else {
            return .commandRemoved(pending)
        }
        return .execute(command)
    }

    @discardableResult
    mutating func clearPending() -> RunCommandPendingConfirmation? {
        let pending = pendingConfirmation
        pendingConfirmation = nil
        return pending
    }

    mutating func recordOutcome(_ outcome: RunCommandOutcome) {
        lastOutcome = outcome
    }
}

enum RunCommandExitCodes {
    static let launchFailed: Int32 = -1
    static let cancelledByUser: Int32 = -2
    static let notConfigured: Int32 = -3
    static let timedOut: Int32 = 124
}

/// Per-plugin incrementing integer execution IDs used by the Android/desktop
/// `commandStarted` / `commandOutput` / `commandFinished` packets.
struct RunCommandExecutionIDGenerator: Equatable {
    private(set) var nextID: Int = 1

    mutating func allocate() -> Int {
        let id = nextID
        nextID = nextID == Int.max ? 1 : nextID + 1
        return id
    }
}

enum RunCommandTimeoutPolicy {
    /// A non-positive timeout disables the deadline. Non-finite values never
    /// trigger termination.
    static func shouldTerminate(elapsed: TimeInterval, timeout: TimeInterval) -> Bool {
        guard timeout > 0, timeout.isFinite, elapsed.isFinite else { return false }
        return elapsed >= timeout
    }
}

enum RunCommandOutputFormatter {
    static func combinedOutput(
        stdout: String,
        stderr: String,
        truncated: Bool,
        timedOut: Bool,
        timeoutSeconds: Int
    ) -> String {
        var text = stdout
        if !stderr.isEmpty {
            if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
            text += stderr
        }
        if truncated {
            if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
            text += String(localized: "[output truncated]")
        }
        if timedOut {
            if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
            text += String(format: String(localized: "[command timed out after %llds]"), timeoutSeconds)
        }
        return text
    }
}

/// Thread-safe bounded byte buffer for command output. Bytes beyond the limit
/// are discarded and `truncated` becomes true; memory stays bounded no matter
/// how much a process writes.
final class RunCommandOutputBuffer: @unchecked Sendable {
    let maxBytes: Int
    private let lock = NSLock()
    private var storage = Data()
    private var didTruncate = false

    init(maxBytes: Int = RunCommandLimits.maxOutputBytesPerStream) {
        self.maxBytes = max(0, maxBytes)
    }

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        let remaining = maxBytes - storage.count
        if remaining <= 0 {
            didTruncate = true
            return
        }
        if chunk.count <= remaining {
            storage.append(chunk)
        } else {
            storage.append(contentsOf: chunk.prefix(remaining))
            didTruncate = true
        }
    }

    var isTruncated: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didTruncate
    }

    var byteCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }

    var string: String {
        lock.lock()
        let copy = storage
        lock.unlock()
        return String(decoding: copy, as: UTF8.self)
    }

    func snapshot() -> (data: Data, truncated: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (storage, didTruncate)
    }
}

/// Launch specification derived only from the configured executable path and
/// exact argument strings. The runner uses `executableURL` + `arguments`
/// directly and never invokes a shell or interpolates command lines.
struct RunCommandProcessSpec: Equatable, Sendable {
    let executableURL: URL
    let arguments: [String]

    static func make(
        for command: RunCommand,
        homeDirectory: String = NSHomeDirectory()
    ) -> RunCommandProcessSpec? {
        guard let path = RunCommandValidator.resolvedExecutablePath(
            command.executable,
            homeDirectory: homeDirectory
        ) else {
            return nil
        }
        return RunCommandProcessSpec(
            executableURL: URL(fileURLWithPath: path),
            arguments: command.arguments
        )
    }
}

struct RunCommandOutcome: Equatable, Sendable {
    let commandId: String
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let truncated: Bool
    let timedOut: Bool
    let cancelled: Bool
    let timeoutSeconds: Int

    var succeeded: Bool {
        exitCode == 0 && !timedOut && !cancelled
    }

    var outputText: String {
        RunCommandOutputFormatter.combinedOutput(
            stdout: stdout,
            stderr: stderr,
            truncated: truncated,
            timedOut: timedOut,
            timeoutSeconds: timeoutSeconds
        )
    }

    static func launchFailed(commandId: String, message: String) -> RunCommandOutcome {
        RunCommandOutcome(
            commandId: commandId,
            exitCode: RunCommandExitCodes.launchFailed,
            stdout: "",
            stderr: message,
            truncated: false,
            timedOut: false,
            cancelled: false,
            timeoutSeconds: 0
        )
    }

    static func cancelledByUser(commandId: String) -> RunCommandOutcome {
        RunCommandOutcome(
            commandId: commandId,
            exitCode: RunCommandExitCodes.cancelledByUser,
            stdout: "",
            stderr: String(localized: "Command cancelled by user"),
            truncated: false,
            timedOut: false,
            cancelled: true,
            timeoutSeconds: 0
        )
    }

    static func notConfigured(commandId: String) -> RunCommandOutcome {
        RunCommandOutcome(
            commandId: commandId,
            exitCode: RunCommandExitCodes.notConfigured,
            stdout: "",
            stderr: String(localized: "Command is no longer configured"),
            truncated: false,
            timedOut: false,
            cancelled: false,
            timeoutSeconds: 0
        )
    }
}

/// Cancellation handle that terminates a running `Process` when the plugin is
/// stopped, disabled, or the device disconnects.
final class RunCommandProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func attach(_ process: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return false }
        self.process = process
        return true
    }

    func detach() {
        lock.lock()
        process = nil
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let running = process
        lock.unlock()
        if let running, running.isRunning {
            RunCommandProcessRunner.terminate(running)
        }
    }
}

enum RunCommandProcessRunner {
    /// Runs exactly `spec.executableURL` with `spec.arguments` (no shell, no
    /// command-line parsing), captures bounded stdout/stderr concurrently, and
    /// terminates the process when the timeout elapses or cancellation fires.
    static func run(
        spec: RunCommandProcessSpec,
        commandId: String,
        timeout: TimeInterval = RunCommandLimits.defaultTimeoutSeconds,
        maxOutputBytes: Int = RunCommandLimits.maxOutputBytesPerStream,
        handle: RunCommandProcessHandle? = nil
    ) -> RunCommandOutcome {
        let process = Process()
        process.executableURL = spec.executableURL
        process.arguments = spec.arguments
        process.standardInput = FileHandle.nullDevice

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdoutBuffer = RunCommandOutputBuffer(maxBytes: maxOutputBytes)
        let stderrBuffer = RunCommandOutputBuffer(maxBytes: maxOutputBytes)

        if let handle {
            guard handle.attach(process), !handle.isCancelled else {
                handle.detach()
                return cancelledOutcome(commandId: commandId)
            }
        }

        do {
            try process.run()
        } catch {
            handle?.detach()
            try? stdoutPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForReading.close()
            return .launchFailed(commandId: commandId, message: error.localizedDescription)
        }

        if let handle, handle.isCancelled {
            terminate(process)
        }

        let stateLock = NSLock()
        var timedOut = false

        let readGroup = DispatchGroup()
        let readQueue = DispatchQueue.global(qos: .utility)
        readGroup.enter()
        readQueue.async {
            readLoop(handle: stdoutPipe.fileHandleForReading, buffer: stdoutBuffer)
            readGroup.leave()
        }
        readGroup.enter()
        readQueue.async {
            readLoop(handle: stderrPipe.fileHandleForReading, buffer: stderrBuffer)
            readGroup.leave()
        }

        let timeoutWorkItem = DispatchWorkItem {
            guard process.isRunning else { return }
            stateLock.lock()
            timedOut = true
            stateLock.unlock()
            terminate(process)
        }
        if timeout > 0 {
            DispatchQueue.global(qos: .utility).asyncAfter(
                deadline: .now() + timeout,
                execute: timeoutWorkItem
            )
        }

        process.waitUntilExit()
        timeoutWorkItem.cancel()
        readGroup.wait()
        handle?.detach()

        let didCancel = handle?.isCancelled ?? false
        if didCancel {
            return cancelledOutcome(commandId: commandId)
        }

        stateLock.lock()
        let didTimeOut = timedOut
        stateLock.unlock()

        let exitCode: Int32 = didTimeOut ? RunCommandExitCodes.timedOut : process.terminationStatus
        return RunCommandOutcome(
            commandId: commandId,
            exitCode: exitCode,
            stdout: stdoutBuffer.string,
            stderr: stderrBuffer.string,
            truncated: stdoutBuffer.isTruncated || stderrBuffer.isTruncated,
            timedOut: didTimeOut,
            cancelled: false,
            timeoutSeconds: didTimeOut ? Int(ceil(max(timeout, 0))) : 0
        )
    }

    static func terminate(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.75) {
            if process.isRunning {
                kill(pid, SIGKILL)
            }
        }
    }

    private static func cancelledOutcome(commandId: String) -> RunCommandOutcome {
        RunCommandOutcome(
            commandId: commandId,
            exitCode: RunCommandExitCodes.cancelledByUser,
            stdout: "",
            stderr: "",
            truncated: false,
            timedOut: false,
            cancelled: true,
            timeoutSeconds: 0
        )
    }

    private static func readLoop(handle: FileHandle, buffer: RunCommandOutputBuffer) {
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
        }
        try? handle.close()
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

import Combine

@MainActor
final class RunCommandPlugin: PluginProtocol, ObservableObject {
    let device: Device

    @Published private(set) var commands: [RunCommand] = []
    @Published private(set) var pendingConfirmation: RunCommandPendingConfirmation?
    @Published private(set) var lastResult: RunCommandOutcome?
    @Published private(set) var isRunning = false

    private let store: RunCommandStore
    private var state = RunCommandStateMachine()
    private var storeObserver: NSObjectProtocol?
    private var executionIDs = RunCommandExecutionIDGenerator()
    private var activeHandles: [Int: RunCommandProcessHandle] = [:]
    private var isActive = false
    private let executionQueue = DispatchQueue(
        label: "apfelbindung.runcommand",
        qos: .userInitiated,
        attributes: .concurrent
    )

    init(device: Device, store: RunCommandStore = .shared) {
        self.device = device
        self.store = store
        self.state.updateCommands(store.all)
        syncFromState()
    }

    // MARK: - PluginProtocol

    func canHandle(type: String) -> Bool {
        type == RunCommandPacketCodec.requestType
    }

    func start() {
        isActive = true
        installStoreObserver()
        state.updateCommands(store.all)
        syncFromState()
    }

    func stop() {
        isActive = false
        removeStoreObserver()
        _ = state.clearPending()
        cancelAndClearActiveExecutions()
        syncFromState()
    }

    func onDeviceReady() {
        guard isActive else { return }
        if storeObserver == nil { installStoreObserver() }
        state.updateCommands(store.all)
        syncFromState()
        announceCommandList()
    }

    func onDisconnect() {
        isActive = false
        removeStoreObserver()
        _ = state.clearPending()
        cancelAndClearActiveExecutions()
        syncFromState()
    }

    func handle(packet: NetworkPacket) {
        guard packet.type == RunCommandPacketCodec.requestType else { return }
        let body = packet.body.mapValues { $0.value }
        let handling = state.handleRequest(
            isPaired: isDevicePaired,
            isConnected: isDeviceConnected,
            body: body,
            deviceId: device.id,
            now: Date()
        )
        syncFromState()
        switch handling {
        case .ignoredUnpaired:
            KLog.log("[RunCommand] Ignoring request from unpaired device")
        case .ignoredDisconnected:
            KLog.log("[RunCommand] Ignoring request while disconnected")
        case .requestCommandList:
            KLog.log("[RunCommand] Received requestCommandList")
            announceCommandList()
        case .stopRequested:
            KLog.log("[RunCommand] Stop requested")
            cancelActiveExecutions()
        case .setupIgnored:
            KLog.log("[RunCommand] Ignored setup request")
        case .rejectedInvalid:
            KLog.log("[RunCommand] Rejected invalid command request")
        case .rejectedUnknown:
            KLog.log("[RunCommand] Rejected unknown command request")
        case .rejectedConfirmationPending:
            KLog.log("[RunCommand] Rejected request while another confirmation is pending")
        case .awaitingConfirmation(let pending):
            KLog.log("[RunCommand] Awaiting confirmation commandId=\(pending.commandId)")
        case .execute(let command):
            KLog.log("[RunCommand] Executing commandId=\(command.id)")
            execute(command)
        }
    }

    // MARK: - Local confirmation API (used by the macOS UI)

    /// Resolves the pending confirmation request. `allow: false` cancels it
    /// without executing; `allow: true` executes the configured command now.
    /// Returns true when a pending request was handled.
    @discardableResult
    func confirmPending(allow: Bool) -> Bool {
        guard isDevicePaired else {
            _ = state.clearPending()
            syncFromState()
            KLog.log("[RunCommand] Clearing pending confirmation for unpaired device")
            return false
        }
        let resolution = state.resolvePending(allow: allow)
        syncFromState()
        switch resolution {
        case .noPending:
            return false
        case .cancelled(let pending):
            KLog.log("[RunCommand] Confirmation denied commandId=\(pending.commandId)")
            let executionId = executionIDs.allocate()
            finish(RunCommandOutcome.cancelledByUser(commandId: pending.commandId), executionId: executionId)
            return true
        case .commandRemoved(let pending):
            KLog.log("[RunCommand] Confirmed command is no longer configured commandId=\(pending.commandId)")
            let executionId = executionIDs.allocate()
            finish(RunCommandOutcome.notConfigured(commandId: pending.commandId), executionId: executionId)
            return true
        case .execute(let command):
            guard isActive, isDeviceConnected else {
                KLog.log("[RunCommand] Not executing confirmed command while disconnected commandId=\(command.id)")
                return false
            }
            KLog.log("[RunCommand] Confirmed commandId=\(command.id)")
            execute(command)
            return true
        }
    }

    // MARK: - Command list announcements

    private var isDevicePaired: Bool {
        device.connectionState == .paired && Config.shared.isPaired(deviceId: device.id)
    }

    private var isDeviceConnected: Bool {
        device.kdeConn?.running == true
    }

    private func installStoreObserver() {
        guard storeObserver == nil else { return }
        storeObserver = NotificationCenter.default.addObserver(
            forName: RunCommandStore.didChangeNotification,
            object: store,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadCommandsAndAnnounce()
            }
        }
    }

    private func removeStoreObserver() {
        if let observer = storeObserver {
            NotificationCenter.default.removeObserver(observer)
            storeObserver = nil
        }
    }

    private func reloadCommandsAndAnnounce() {
        guard isActive else { return }
        state.updateCommands(store.all)
        syncFromState()
        announceCommandList()
    }

    private func announceCommandList() {
        guard isActive, isDevicePaired, isDeviceConnected else { return }
        let rawBody = RunCommandPacketCodec.encodeListBody(state.commands, canAddCommand: false)
        let body = rawBody.mapValues { AnyCodable($0) }
        device.send(NetworkPacket(type: RunCommandPacketCodec.listType, body: body))
        KLog.log("[RunCommand] Announced \(state.commands.count) commands")
    }

    // MARK: - Execution

    private func execute(_ command: RunCommand) {
        guard isActive, isDevicePaired, isDeviceConnected else { return }
        let executionId = executionIDs.allocate()
        let displayCommand = RunCommandPacketCodec.displayCommandString(for: command)
        sendOutputBody(RunCommandPacketCodec.encodeStartedBody(
            commandDisplay: displayCommand,
            executionId: executionId
        ))
        KLog.log("[RunCommand] Started commandId=\(command.id) execution=\(executionId)")
        guard let spec = RunCommandProcessSpec.make(for: command) else {
            finish(RunCommandOutcome.launchFailed(
                commandId: command.id,
                message: String(localized: "Invalid executable path")
            ), executionId: executionId)
            return
        }
        let handle = RunCommandProcessHandle()
        activeHandles[executionId] = handle
        isRunning = true
        executionQueue.async { [weak self] in
            let outcome = RunCommandProcessRunner.run(
                spec: spec,
                commandId: command.id,
                timeout: RunCommandLimits.defaultTimeoutSeconds,
                maxOutputBytes: RunCommandLimits.maxOutputBytesPerStream,
                handle: handle
            )
            DispatchQueue.main.async { [weak self] in
                self?.completeExecution(executionId: executionId, commandId: command.id, outcome: outcome)
            }
        }
    }

    private func completeExecution(executionId: Int, commandId: String, outcome: RunCommandOutcome) {
        activeHandles.removeValue(forKey: executionId)
        isRunning = !activeHandles.isEmpty
        KLog.log("[RunCommand] Finished commandId=\(commandId) execution=\(executionId) exit=\(outcome.exitCode)")
        guard isActive else { return }
        state.recordOutcome(outcome)
        syncFromState()
        emitCompletion(outcome, executionId: executionId)
    }

    private func finish(_ outcome: RunCommandOutcome, executionId: Int) {
        state.recordOutcome(outcome)
        syncFromState()
        emitCompletion(outcome, executionId: executionId)
    }

    private func emitCompletion(_ outcome: RunCommandOutcome, executionId: Int) {
        guard isActive, isDevicePaired, isDeviceConnected else { return }
        for body in RunCommandPacketCodec.encodeOutputBodies(outcome: outcome, executionId: executionId) {
            sendOutputBody(body)
        }
        sendOutputBody(RunCommandPacketCodec.encodeFinishedBody(outcome: outcome, executionId: executionId))
        KLog.log("[RunCommand] Sent output commandId=\(outcome.commandId) execution=\(executionId) exit=\(outcome.exitCode)")
    }

    private func sendOutputBody(_ rawBody: [String: Any]) {
        guard isActive, isDevicePaired, isDeviceConnected else { return }
        let body = rawBody.mapValues { AnyCodable($0) }
        device.send(NetworkPacket(type: RunCommandPacketCodec.outputType, body: body))
    }

    private func cancelActiveExecutions() {
        for (_, handle) in activeHandles {
            handle.cancel()
        }
    }

    private func cancelAndClearActiveExecutions() {
        cancelActiveExecutions()
        activeHandles.removeAll()
        isRunning = false
    }

    private func syncFromState() {
        commands = state.commands
        pendingConfirmation = state.pendingConfirmation
        lastResult = state.lastOutcome
    }
}

#endif
