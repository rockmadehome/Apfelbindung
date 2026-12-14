import Foundation

// MARK: - Pure run-command model, validation and limits (shared with Tools/LogicTests)

struct RunCommand: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var name: String
    var executable: String
    var arguments: [String]
    var requiresConfirmation: Bool

    init(
        id: String = UUID().uuidString,
        name: String,
        executable: String,
        arguments: [String] = [],
        requiresConfirmation: Bool = false
    ) {
        self.id = id
        self.name = name
        self.executable = executable
        self.arguments = arguments
        self.requiresConfirmation = requiresConfirmation
    }
}

enum RunCommandLimits {
    static let maxCommands = 100
    static let maxIdBytes = 128
    static let maxNameBytes = 128
    static let maxExecutableBytes = 4096
    static let maxArguments = 64
    static let maxArgumentBytes = 4096
    static let maxTotalArgumentBytes = 32768
    static let maxOutputBytesPerStream = 16 * 1024
    static let defaultTimeoutSeconds: TimeInterval = 30
}

enum RunCommandValidationError: Error, Equatable {
    case emptyId
    case invalidId
    case emptyName
    case nameTooLong(limit: Int)
    case nullByteInName
    case emptyExecutable
    case nullByteInExecutable
    case executableTooLong(limit: Int)
    case invalidExecutablePath
    case tooManyArguments(limit: Int)
    case nullByteInArgument(index: Int)
    case argumentTooLong(index: Int, limit: Int)
    case argumentsTooLarge(limit: Int)
}

enum RunCommandStoreError: Error, Equatable {
    case validation(RunCommandValidationError)
    case duplicateId(String)
    case notFound(String)
    case tooManyCommands(limit: Int)
    case persistenceFailed(String)
}

enum RunCommandValidator {
    /// Resolves a configured executable to an absolute path. Accepts absolute
    /// paths and `~/...` paths expanded against the user's home directory.
    /// Relative paths, `~user` paths, NUL bytes and control characters are
    /// rejected so execution never depends on PATH lookup or shell expansion.
    static func resolvedExecutablePath(
        _ raw: String,
        homeDirectory: String = NSHomeDirectory()
    ) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard !containsControlCharacterOrNull(trimmed) else { return nil }

        let expanded: String
        if trimmed == "~" {
            expanded = homeDirectory
        } else if trimmed.hasPrefix("~/") {
            let home = homeDirectory.hasSuffix("/") ? String(homeDirectory.dropLast()) : homeDirectory
            guard !home.isEmpty else { return nil }
            expanded = home + String(trimmed.dropFirst(1))
        } else if trimmed.hasPrefix("~") {
            // ~otheruser paths are not resolved by the app.
            return nil
        } else {
            expanded = trimmed
        }

        guard expanded.hasPrefix("/"), expanded != "/" else { return nil }
        return expanded
    }

    static func validate(
        _ command: RunCommand,
        homeDirectory: String = NSHomeDirectory()
    ) -> RunCommandValidationError? {
        if command.id.isEmpty { return .emptyId }
        if command.id.utf8.count > RunCommandLimits.maxIdBytes
            || command.id.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F })
            || containsControlCharacterOrNull(command.id) {
            return .invalidId
        }

        let trimmedName = command.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty { return .emptyName }
        if command.name.unicodeScalars.contains(where: { $0.value == 0 }) { return .nullByteInName }
        if command.name.utf8.count > RunCommandLimits.maxNameBytes {
            return .nameTooLong(limit: RunCommandLimits.maxNameBytes)
        }

        let trimmedExecutable = command.executable.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedExecutable.isEmpty { return .emptyExecutable }
        if command.executable.unicodeScalars.contains(where: { $0.value == 0 }) {
            return .nullByteInExecutable
        }
        if command.executable.utf8.count > RunCommandLimits.maxExecutableBytes {
            return .executableTooLong(limit: RunCommandLimits.maxExecutableBytes)
        }
        guard resolvedExecutablePath(command.executable, homeDirectory: homeDirectory) != nil else {
            return .invalidExecutablePath
        }

        if command.arguments.count > RunCommandLimits.maxArguments {
            return .tooManyArguments(limit: RunCommandLimits.maxArguments)
        }
        var totalArgumentBytes = 0
        for (index, argument) in command.arguments.enumerated() {
            if argument.unicodeScalars.contains(where: { $0.value == 0 }) {
                return .nullByteInArgument(index: index)
            }
            let bytes = argument.utf8.count
            if bytes > RunCommandLimits.maxArgumentBytes {
                return .argumentTooLong(index: index, limit: RunCommandLimits.maxArgumentBytes)
            }
            totalArgumentBytes += bytes
            if totalArgumentBytes > RunCommandLimits.maxTotalArgumentBytes {
                return .argumentsTooLarge(limit: RunCommandLimits.maxTotalArgumentBytes)
            }
        }
        return nil
    }

    private static func containsControlCharacterOrNull(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            scalar.value == 0 || scalar.value < 0x20 || scalar.value == 0x7F
        }
    }
}

/// Persistent, user-managed list of remote commands stored as JSON in
/// Application Support. Writes are atomic and validation happens before the
/// in-memory list changes. A missing, unreadable or corrupt file loads as an
/// empty list (or salvages valid entries) without crashing the app.
final class RunCommandStore {
    static let didChangeNotification = Notification.Name("RunCommandStore.didChangeNotification")

    static let defaultFileURL: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("Apfelbindung", isDirectory: true)
            .appendingPathComponent("runcommands.json")
    }()

    static let shared = RunCommandStore()

    let fileURL: URL
    private let homeDirectory: String
    private(set) var commands: [RunCommand] = []

    init(fileURL: URL = RunCommandStore.defaultFileURL, homeDirectory: String = NSHomeDirectory()) {
        self.fileURL = fileURL
        self.homeDirectory = homeDirectory
        loadCommands()
    }

    var all: [RunCommand] { commands }

    func command(withId id: String) -> RunCommand? {
        commands.first { $0.id == id }
    }

    @discardableResult
    func add(
        name: String,
        executable: String,
        arguments: [String] = [],
        requiresConfirmation: Bool = false
    ) -> Result<RunCommand, RunCommandStoreError> {
        let command = RunCommand(
            name: name,
            executable: executable,
            arguments: arguments,
            requiresConfirmation: requiresConfirmation
        )
        return add(command)
    }

    @discardableResult
    func add(_ command: RunCommand) -> Result<RunCommand, RunCommandStoreError> {
        let normalized = normalized(command)
        if let error = RunCommandValidator.validate(normalized, homeDirectory: homeDirectory) {
            return .failure(.validation(error))
        }
        if commands.contains(where: { $0.id == normalized.id }) {
            return .failure(.duplicateId(normalized.id))
        }
        guard commands.count < RunCommandLimits.maxCommands else {
            return .failure(.tooManyCommands(limit: RunCommandLimits.maxCommands))
        }
        let candidate = commands + [normalized]
        if let persistenceError = persist(candidate) {
            return .failure(persistenceError)
        }
        commands = candidate
        notifyDidChange()
        return .success(normalized)
    }

    @discardableResult
    func update(_ command: RunCommand) -> Result<RunCommand, RunCommandStoreError> {
        let normalized = normalized(command)
        if let error = RunCommandValidator.validate(normalized, homeDirectory: homeDirectory) {
            return .failure(.validation(error))
        }
        guard let index = commands.firstIndex(where: { $0.id == normalized.id }) else {
            return .failure(.notFound(command.id))
        }
        var candidate = commands
        candidate[index] = normalized
        if let persistenceError = persist(candidate) {
            return .failure(persistenceError)
        }
        commands = candidate
        notifyDidChange()
        return .success(normalized)
    }

    @discardableResult
    func remove(id: String) -> Bool {
        guard let index = commands.firstIndex(where: { $0.id == id }) else { return false }
        var candidate = commands
        candidate.remove(at: index)
        if persist(candidate) != nil {
            return false
        }
        commands = candidate
        notifyDidChange()
        return true
    }

    // MARK: - Persistence

    private func loadCommands() {
        commands = []
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        guard let data = try? Data(contentsOf: fileURL) else { return }
        guard let decoded = try? JSONDecoder().decode([RunCommand].self, from: data) else {
            // Corrupt JSON: keep the file untouched and start with an empty list.
            return
        }
        var seen = Set<String>()
        var loaded: [RunCommand] = []
        for command in decoded {
            let normalized = normalized(command)
            guard RunCommandValidator.validate(normalized, homeDirectory: homeDirectory) == nil else {
                continue
            }
            guard seen.insert(normalized.id).inserted else { continue }
            guard loaded.count < RunCommandLimits.maxCommands else { break }
            loaded.append(normalized)
        }
        commands = loaded
    }

    private func persist(_ candidate: [RunCommand]) -> RunCommandStoreError? {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(candidate)
            try data.write(to: fileURL, options: .atomic)
            return nil
        } catch {
            return .persistenceFailed(error.localizedDescription)
        }
    }

    private func normalized(_ command: RunCommand) -> RunCommand {
        var copy = command
        copy.name = command.name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.executable = command.executable.trimmingCharacters(in: .whitespacesAndNewlines)
        // Arguments are preserved byte-for-byte: no trimming, quoting or interpolation.
        copy.arguments = command.arguments
        return copy
    }

    private func notifyDidChange() {
        NotificationCenter.default.post(name: RunCommandStore.didChangeNotification, object: self)
    }
}
