import Foundation

// MARK: - Centralized log redaction

/// Privacy-safe message redactor applied to every log line before it is written.
/// Pure and side-effect free so it can be exercised by Tools/LogicTests.
enum LogRedactor {
    static let placeholder = "<redacted>"
    static let maxMessageBytes = 4096

    // Keys whose values are user content, contact data, credentials or secrets.
    private static let sensitiveExactKeys: Set<String> = [
        "body", "text", "title", "content", "password", "passwd", "passphrase",
        "pwd", "passcode", "token", "secret", "otp", "code", "pin", "phone",
        "mobile", "address", "email", "mail", "vcard", "contact", "name",
        "clipboard", "sms", "certificate", "cert", "privatekey", "authorization",
        "auth", "cookie", "session", "apikey", "accesskey", "credential",
        "credentials", "username", "user", "payload"
    ]

    private static let sensitiveSuffixes: [String] = [
        "body", "text", "title", "content", "password", "passwd", "passphrase",
        "passcode", "token", "secret", "otp", "code", "pin", "phone", "mobile",
        "address", "email", "mail", "vcard", "contactname", "displayname",
        "fullname", "firstname", "lastname", "nickname", "phonenumber",
        "privatekey", "secretkey", "certificate", "certdata", "apikey",
        "accesskey", "credential", "credentials", "authorization", "clipboard",
        "clipboardtext", "clipboardcontent", "smsbody", "smstext", "smsmessage"
    ]

    private static let sensitivePrefixes: [String] = [
        "phone", "contact", "clipboard", "vcard", "otp", "certificate", "cert",
        "privatekey", "secret", "password", "passphrase", "token", "sms",
        "notificationtitle", "notificationtext", "notificationbody",
        "notificationcontent", "email", "address", "verification", "credential",
        "auth", "session", "cookie"
    ]

    static func isSensitiveKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"'`"))
        let normalized = String(trimmed.lowercased().filter { $0.isLetter || $0.isNumber })
        guard !normalized.isEmpty else { return false }
        if sensitiveExactKeys.contains(normalized) { return true }
        if sensitiveSuffixes.contains(where: { normalized.hasSuffix($0) }) { return true }
        if sensitivePrefixes.contains(where: { normalized.hasPrefix($0) }) { return true }
        return false
    }

    /// Redacts sensitive values, secret-like tokens, e-mail addresses, phone numbers,
    /// OTP codes and vCard/private-key blocks, then bounds the message size.
    static func redact(_ message: String) -> String {
        guard !message.isEmpty else { return message }
        var result = message

        result = replace(
            result,
            regex: vcardBlockRegex,
            template: "<redacted-vcard>"
        )
        result = replace(
            result,
            regex: privateKeyBlockRegex,
            template: "<redacted-private-key>"
        )
        result = replace(
            result,
            regex: certificateBlockRegex,
            template: "<redacted-certificate>"
        )
        result = replace(result, regex: notificationPostingRegex, template: "$1 <redacted>")
        result = redactSensitiveKeyValues(result)
        result = redactKnownSecretPatterns(result)
        result = redactOTPPhrases(result)
        result = redactEmails(result)
        result = redactPhoneNumbers(result)
        result = escapeLineBreaks(result)
        return boundUTF8(result, maxBytes: maxMessageBytes)
    }

    // MARK: Blocks and structured values

    private static let vcardBlockRegex = makeRegex(
        #"\bBEGIN:VCARD\b.*?(?:\bEND:VCARD\b|$)"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let privateKeyBlockRegex = makeRegex(
        #"-{5}BEGIN [A-Z0-9 ]*PRIVATE KEY-{5}.*?(?:-{5}END [A-Z0-9 ]*PRIVATE KEY-{5}|$)"#,
        options: [.dotMatchesLineSeparators]
    )

    private static let certificateBlockRegex = makeRegex(
        #"-{5}BEGIN CERTIFICATE-{5}.*?(?:-{5}END CERTIFICATE-{5}|$)"#,
        options: [.dotMatchesLineSeparators]
    )

    private static let notificationPostingRegex = makeRegex(
        #"(\bPosting notification:)[^\r\n]*"#,
        options: [.caseInsensitive]
    )

    private static let keyValueRegex = makeRegex(
        #"(?i)(?<![A-Za-z0-9_])(["']?)([A-Za-z_][A-Za-z0-9_.-]*(?:[ \t]+[A-Za-z][A-Za-z0-9_.-]*){0,2})\1[ \t]*[:=][ \t]*"#
    )

    private static func redactSensitiveKeyValues(_ text: String) -> String {
        var current = text
        for _ in 0..<8 {
            let next = redactSensitiveKeyValuesOnce(current)
            if next == current { return next }
            current = next
        }
        return current
    }

    private static func redactSensitiveKeyValuesOnce(_ text: String) -> String {
        let ns = text as NSString
        let matches = keyValueRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }

        var edits: [(range: NSRange, replacement: String)] = []
        var coveredUntil = 0

        for match in matches {
            guard match.range.location >= coveredUntil else { continue }
            guard match.numberOfRanges >= 3,
                  let keyRange = Range(match.range(at: 2), in: text) else { continue }
            let key = String(text[keyRange])
            guard isSensitiveKey(key) else { continue }

            let valueStart = match.range.location + match.range.length
            let edit = scanValue(in: ns, from: valueStart)
            edits.append(edit)
            coveredUntil = max(coveredUntil, edit.range.location + edit.range.length)
        }

        guard !edits.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for edit in edits.reversed() {
            mutable.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        return mutable as String
    }

    private static func scanValue(
        in ns: NSString,
        from valueStart: Int
    ) -> (range: NSRange, replacement: String) {
        let length = ns.length
        guard valueStart < length else {
            return (NSRange(location: valueStart, length: 0), placeholder)
        }

        let first = ns.character(at: valueStart)
        if first == 34 || first == 39 { // " or '
            let quote = first
            var index = valueStart + 1
            while index < length {
                let character = ns.character(at: index)
                if character == 92 { // backslash
                    index += 2
                    continue
                }
                if character == quote {
                    let range = NSRange(location: valueStart, length: index - valueStart + 1)
                    let quoteString = String(UnicodeScalar(quote)!)
                    return (range, quoteString + placeholder + quoteString)
                }
                if character == 10 || character == 13 { break }
                index += 1
            }
            var end = valueStart
            while end < length {
                let character = ns.character(at: end)
                if character == 10 || character == 13 { break }
                end += 1
            }
            let quoteString = String(UnicodeScalar(quote)!)
            return (
                NSRange(location: valueStart, length: end - valueStart),
                quoteString + placeholder
            )
        }

        var index = valueStart
        var parenDepth = 0
        var end = valueStart
        while index < length {
            let character = ns.character(at: index)
            if character == 10 || character == 13 { break }
            if character == 40 { // (
                parenDepth += 1
            } else if character == 41 { // )
                if parenDepth > 0 {
                    parenDepth -= 1
                } else {
                    break
                }
            }
            if parenDepth == 0 {
                if character == 44 || character == 59 || character == 124
                    || character == 93 || character == 125 { // , ; | ] }
                    break
                }
                if character == 32 || character == 9 {
                    var next = index
                    while next < length {
                        let candidate = ns.character(at: next)
                        if candidate == 32 || candidate == 9 { next += 1 } else { break }
                    }
                    if next > index, startsNextKeyAssignment(in: ns, at: next) {
                        break
                    }
                }
            }
            index += 1
            end = index
        }

        while end > valueStart {
            let character = ns.character(at: end - 1)
            if character == 32 || character == 9 {
                end -= 1
            } else {
                break
            }
        }
        return (NSRange(location: valueStart, length: end - valueStart), placeholder)
    }

    private static func startsNextKeyAssignment(in ns: NSString, at index: Int) -> Bool {
        let length = ns.length
        guard index < length else { return false }
        var cursor = index
        let first = ns.character(at: cursor)
        guard (first >= 65 && first <= 90) || (first >= 97 && first <= 122) || first == 95 else {
            return false
        }
        cursor += 1
        while cursor < length {
            let character = ns.character(at: cursor)
            let isAlpha = (character >= 65 && character <= 90) || (character >= 97 && character <= 122)
            let isDigit = character >= 48 && character <= 57
            if isAlpha || isDigit || character == 95 || character == 46 || character == 45 {
                cursor += 1
            } else {
                break
            }
        }
        let wordRange = NSRange(location: index, length: cursor - index)
        let word = ns.substring(with: wordRange)
        var probe = cursor
        while probe < length {
            let character = ns.character(at: probe)
            if character == 32 || character == 9 { probe += 1 } else { break }
        }
        guard probe < length else { return false }
        let separator = ns.character(at: probe)
        if separator == 61 { return true } // =
        if separator == 58 { return isSensitiveKey(word) } // :
        return false
    }

    // MARK: Plain-text secret patterns

    private static let jwtRegex = makeRegex(
        #"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b"#
    )
    private static let githubTokenRegex = makeRegex(
        #"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b"#
    )
    private static let bearerRegex = makeRegex(
        #"\bBearer[ \t]+[A-Za-z0-9._~+/=-]{8,}"#,
        options: [.caseInsensitive]
    )
    private static let prefixedSecretRegex = makeRegex(
        #"\b(?:sk-[A-Za-z0-9_-]{16,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{20,}|(?:sk|rk|pk)_(?:live|test)_[A-Za-z0-9]{16,})\b"#
    )
    private static let longTokenRegex = makeRegex(
        #"\b[A-Za-z0-9+_=-]{32,}\b"#
    )
    private static let uuidRegex = makeRegex(
        #"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"#
    )

    private static func redactKnownSecretPatterns(_ text: String) -> String {
        var result = replace(text, regex: jwtRegex, template: placeholder)
        result = replace(result, regex: githubTokenRegex, template: placeholder)
        result = replace(result, regex: bearerRegex, template: "Bearer " + placeholder)
        result = replace(result, regex: prefixedSecretRegex, template: placeholder)
        result = replaceMatches(result, regex: longTokenRegex) { candidate in
            if uuidRegex.firstMatch(
                in: candidate,
                range: NSRange(location: 0, length: (candidate as NSString).length)
            ) != nil {
                return nil
            }
            let hasDigit = candidate.contains(where: { $0.isNumber })
            let hasLetter = candidate.contains(where: { $0.isLetter })
            guard candidate.count >= 32, hasDigit, hasLetter else { return nil }
            return placeholder
        }
        return result
    }

    // MARK: OTP, notification phrases, e-mail and phone

    private static let otpPhraseRegex = makeRegex(
        #"\b(otp|one[ -]?time(?:[ \t]+(?:password|code))?|verification[ \t]+code|security[ \t]+code|auth(?:entication)?[ \t]+code|passcode|pin|code)\b(\]?[ \t]*(?:is[ \t]+|[:=#-][ \t]*)?)(\d{4,8})\b"#,
        options: [.caseInsensitive]
    )

    private static func redactOTPPhrases(_ text: String) -> String {
        replace(text, regex: otpPhraseRegex, template: "$1$2<redacted>")
    }

    private static let emailRegex = makeRegex(
        #"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#
    )

    private static func redactEmails(_ text: String) -> String {
        replace(text, regex: emailRegex, template: "<redacted-email>")
    }

    private static let internationalPhoneRegex = makeRegex(
        #"(?<![\w+])\+\d[\d \t().-]{6,}\d(?!\w)"#
    )
    private static let localPhoneRegex = makeRegex(
        #"(?<![\w.])(?:\(\d{3}\)[ \t]?|\d{3}[-.\s])\d{3}[-.\s]\d{4}(?!\w)"#
    )
    private static let labeledPhoneRegex = makeRegex(
        #"\b(phone|tel|telephone|mobile|cell|sms|call(?:[ \t]+from|[ \t]+to)?)\b([ \t]*[:=#]?[ \t]*)(\+?\d[\d \t().-]{5,}\d)"#,
        options: [.caseInsensitive]
    )

    private static func redactPhoneNumbers(_ text: String) -> String {
        var result = replaceMatches(text, regex: internationalPhoneRegex) { candidate in
            let digits = candidate.filter { $0.isNumber }.count
            return (7...15).contains(digits) ? "<redacted-phone>" : nil
        }
        result = replace(result, regex: localPhoneRegex, template: "<redacted-phone>")
        let ns = result as NSString
        let matches = labeledPhoneRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return result }
        let mutable = NSMutableString(string: result)
        for match in matches.reversed() {
            guard match.numberOfRanges >= 4 else { continue }
            let candidate = ns.substring(with: match.range(at: 3))
            let digits = candidate.filter { $0.isNumber }.count
            guard (7...15).contains(digits) else { continue }
            let prefix = ns.substring(with: match.range(at: 1)) + ns.substring(with: match.range(at: 2))
            mutable.replaceCharacters(in: match.range, with: prefix + "<redacted-phone>")
        }
        return mutable as String
    }

    // MARK: Output hygiene

    private static func escapeLineBreaks(_ text: String) -> String {
        guard text.contains(where: { $0 == "\n" || $0 == "\r" }) else { return text }
        var result = ""
        result.reserveCapacity(text.count + 8)
        var previousWasCarriageReturn = false
        for character in text {
            if character == "\r" {
                result += "\\n"
                previousWasCarriageReturn = true
            } else if character == "\n" {
                if !previousWasCarriageReturn {
                    result += "\\n"
                }
                previousWasCarriageReturn = false
            } else {
                previousWasCarriageReturn = false
                result.append(character)
            }
        }
        return result
    }

    private static func boundUTF8(_ text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else { return text }
        let marker = "...<truncated>"
        let budget = max(0, maxBytes - marker.utf8.count)
        var bounded = ""
        var used = 0
        for character in text {
            let piece = String(character)
            let bytes = piece.utf8.count
            if used + bytes > budget { break }
            bounded.append(character)
            used += bytes
        }
        return bounded + marker
    }

    // MARK: Regex helpers

    private static func makeRegex(
        _ pattern: String,
        options: NSRegularExpression.Options = []
    ) -> NSRegularExpression {
        // Patterns are compile-time constants; failure would be a programmer error.
        return try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static func replace(
        _ text: String,
        regex: NSRegularExpression,
        template: String
    ) -> String {
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    private static func replaceMatches(
        _ text: String,
        regex: NSRegularExpression,
        replacement: (String) -> String?
    ) -> String {
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        var replacements: [(range: NSRange, value: String)] = []
        for match in matches {
            let matched = ns.substring(with: match.range)
            if let value = replacement(matched) {
                replacements.append((match.range, value))
            }
        }
        for item in replacements.reversed() {
            mutable.replaceCharacters(in: item.range, with: item.value)
        }
        return mutable as String
    }
}

// MARK: - File logger

class KLog {
    enum LogLevel: String {
        case debug = "DEBUG"
        case info = "INFO"
        case warn = "WARN"
        case error = "ERROR"
    }

    static let logPath: String = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("Apfelbindung/apfelbindung.log").path
    }()

    /// Rotate to a single `.1` backup once the active file would exceed this size.
    static let maxLogBytes = 2 * 1024 * 1024
    /// Restrictive permissions for the log directory and active log file.
    static let directoryPermissions = 0o700
    static let filePermissions = 0o600

    private static let queue = DispatchQueue(label: "apfelbindung.logger")
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func log(_ message: String, level: LogLevel = .info) {
        // Redaction happens once, centrally, before anything is formatted or written.
        let safeMessage = LogRedactor.redact(message)

        queue.async {
            let timestamp = formatter.string(from: Date())
            let line = "[\(timestamp)] [\(level.rawValue)] \(safeMessage)\n"
            let fileURL = URL(fileURLWithPath: logPath)
            let directoryURL = fileURL.deletingLastPathComponent()

            do {
                try FileManager.default.createDirectory(
                    at: directoryURL,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: directoryPermissions]
                )
                try? FileManager.default.setAttributes(
                    [.posixPermissions: directoryPermissions],
                    ofItemAtPath: directoryURL.path
                )

                if !FileManager.default.fileExists(atPath: fileURL.path) {
                    FileManager.default.createFile(
                        atPath: fileURL.path,
                        contents: nil,
                        attributes: [.posixPermissions: filePermissions]
                    )
                }
                try? FileManager.default.setAttributes(
                    [.posixPermissions: filePermissions],
                    ofItemAtPath: fileURL.path
                )

                try rotateIfNeeded(fileURL: fileURL, incomingBytes: line.utf8.count)

                if !FileManager.default.fileExists(atPath: fileURL.path) {
                    FileManager.default.createFile(
                        atPath: fileURL.path,
                        contents: nil,
                        attributes: [.posixPermissions: filePermissions]
                    )
                    try? FileManager.default.setAttributes(
                        [.posixPermissions: filePermissions],
                        ofItemAtPath: fileURL.path
                    )
                }

                let handle = try FileHandle(forWritingTo: fileURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                if let data = line.data(using: .utf8) {
                    try handle.write(contentsOf: data)
                }
            } catch {
                fputs("KLog write failed: \(error)\n", stderr)
            }
        }
    }

    private static func rotateIfNeeded(fileURL: URL, incomingBytes: Int) throws {
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let currentSize = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        guard currentSize > 0, currentSize + incomingBytes > maxLogBytes else { return }

        let backupURL = fileURL.appendingPathExtension("1")
        if FileManager.default.fileExists(atPath: backupURL.path) {
            try FileManager.default.removeItem(at: backupURL)
        }
        try FileManager.default.moveItem(at: fileURL, to: backupURL)
    }
}
