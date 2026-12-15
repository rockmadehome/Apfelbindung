import Foundation
import CryptoKit
#if !APFELBINDUNG_LOGIC_TESTS
import AppKit
import Contacts
#endif

// MARK: - Pure contact policy and matching (shared with Tools/LogicTests)

enum ContactsAuthorizationState: Equatable {
    case notDetermined
    case denied
    case restricted
    case authorized
}

enum ContactsRequestKind: Equatable {
    case allUIDTimestamps
    case vCards
}

enum ContactsRequestAction: Equatable {
    case ignoreUnpaired
    case respondEmpty
    case serveData
}

/// Decides whether a contacts request may be served. Only paired devices get
/// a response; denied/restricted/notDetermined access produces an empty safe
/// response. Remote requests NEVER trigger a macOS permission prompt; Contacts
/// access is requested only from an explicit local user action (onboarding or
/// Permissions panel).
enum ContactsRequestPolicy {
    static func decision(
        isPaired: Bool,
        authorization: ContactsAuthorizationState,
        request: ContactsRequestKind
    ) -> ContactsRequestAction {
        guard isPaired else { return .ignoreUnpaired }
        switch authorization {
        case .authorized:
            return .serveData
        case .notDetermined, .denied, .restricted:
            return .respondEmpty
        }
    }
}

/// Decides the data returned for a request that is ready to answer. Unpaired
/// devices get no response at all; every non-authorized state gets empty data.
enum ContactsResponsePolicy {
    static func uidTimestamps(
        isPaired: Bool,
        authorization: ContactsAuthorizationState,
        snapshot: ContactsSnapshot
    ) -> [ContactsUIDTimestamp]? {
        guard isPaired else { return nil }
        guard authorization == .authorized else { return [] }
        return snapshot.uidTimestamps()
    }

    static func vCards(
        requestedUIDs: [String],
        isPaired: Bool,
        authorization: ContactsAuthorizationState,
        snapshot: ContactsSnapshot
    ) -> [ContactsVCardEntry]? {
        guard isPaired else { return nil }
        guard authorization == .authorized else { return [] }
        return snapshot.vCardEntries(forUIDs: requestedUIDs)
    }
}

enum ContactsPhoneNumber {
    static let minimumMatchDigits = 7
    static let maximumMatchDigits = 18
    static let maximumCountryCodeDigits = 3

    /// Canonical digits for a phone-number-like string. Supports spaces,
    /// dashes, parentheses, dots, slashes and an optional leading `+`.
    /// Returns nil when the input contains letters or other non-phone symbols.
    static func normalize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var digits = ""
        var index = 0
        for character in trimmed {
            if character.isASCII && character.isNumber {
                digits.append(character)
            } else if character == "+" {
                guard index == 0 else { return nil }
            } else if isFormatting(character) {
                // Formatting characters are ignored.
            } else {
                return nil
            }
            index += 1
        }
        guard !digits.isEmpty else { return nil }
        if digits.hasPrefix("00") && digits.count > 2 {
            digits.removeFirst(2)
        }
        return digits.isEmpty ? nil : digits
    }

    static func isPhoneNumberLike(_ raw: String) -> Bool {
        guard let digits = normalize(raw) else { return false }
        return digits.count >= minimumMatchDigits && digits.count <= maximumMatchDigits
    }

    static func matchKeys(_ raw: String) -> [String] {
        guard let digits = normalize(raw) else { return [] }
        var keys = [digits]
        if digits.hasPrefix("0") {
            let stripped = String(digits.drop(while: { $0 == "0" }))
            if !stripped.isEmpty && stripped != digits {
                keys.append(stripped)
            }
        }
        return keys
    }

    static func safeSuffixMatch(_ lhs: String, _ rhs: String) -> Bool {
        guard lhs != rhs else { return false }
        let longer = lhs.count > rhs.count ? lhs : rhs
        let shorter = lhs.count > rhs.count ? rhs : lhs
        guard shorter.count >= minimumMatchDigits,
              !shorter.hasPrefix("0"),
              longer.count - shorter.count <= maximumCountryCodeDigits,
              longer.hasSuffix(shorter) else { return false }
        return true
    }

    private static func isFormatting(_ character: Character) -> Bool {
        if character.isWhitespace { return true }
        return "-()./–—,".contains(character)
    }
}

/// Resolves a phone number to a contact display name using exact matching
/// first, then a conservative country-code suffix match. Ambiguous matches
/// return nil instead of guessing a possibly wrong name.
struct ContactsPhoneIndex {
    struct Entry: Equatable {
        let name: String
        let keys: [String]
    }

    private let entries: [Entry]

    init(contacts: [(name: String, phoneNumbers: [String])]) {
        var result: [Entry] = []
        for contact in contacts {
            let name = contact.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            var keys: [String] = []
            for phone in contact.phoneNumbers {
                for key in ContactsPhoneNumber.matchKeys(phone) where !keys.contains(key) {
                    keys.append(key)
                }
            }
            guard !keys.isEmpty else { continue }
            result.append(Entry(name: name, keys: keys))
        }
        self.entries = result
    }

    func displayName(for raw: String) -> String? {
        let queryKeys = ContactsPhoneNumber.matchKeys(raw)
        guard let primary = queryKeys.first, primary.count >= 5 else { return nil }

        let exact = entries.filter { entry in
            entry.keys.contains { queryKeys.contains($0) }
        }
        if !exact.isEmpty {
            let names = Set(exact.map { $0.name })
            return names.count == 1 ? names.first : nil
        }

        guard queryKeys.contains(where: { $0.count >= ContactsPhoneNumber.minimumMatchDigits }) else {
            return nil
        }
        let suffix = entries.filter { entry in
            entry.keys.contains { key in
                queryKeys.contains { query in
                    ContactsPhoneNumber.safeSuffixMatch(query, key)
                }
            }
        }
        let names = Set(suffix.map { $0.name })
        return names.count == 1 ? names.first : nil
    }
}

struct ContactsRawContact: Equatable {
    let uid: String
    let vcard: String
    let displayName: String
    let phoneNumbers: [String]

    init(
        uid: String,
        vcard: String,
        displayName: String = "",
        phoneNumbers: [String] = []
    ) {
        self.uid = uid
        self.vcard = vcard
        self.displayName = displayName
        self.phoneNumbers = phoneNumbers
    }
}

struct ContactsTimestampRecord: Equatable {
    let contentHash: String
    let timestamp: Int64
}

struct ContactsSnapshotEntry: Equatable {
    let uid: String
    let timestamp: Int64
    let contentHash: String
    let vcard: String
    let displayName: String
    let phoneNumbers: [String]
}

struct ContactsSnapshot {
    let entries: [ContactsSnapshotEntry]
    let timestampsByUID: [String: Int64]
    let vcardsByUID: [String: String]
    private let phoneIndex: ContactsPhoneIndex

    static let empty = ContactsSnapshot(
        entries: [],
        timestampsByUID: [:],
        vcardsByUID: [:],
        phoneIndex: ContactsPhoneIndex(contacts: [])
    )

    init(
        entries: [ContactsSnapshotEntry],
        timestampsByUID: [String: Int64],
        vcardsByUID: [String: String],
        phoneIndex: ContactsPhoneIndex
    ) {
        self.entries = entries
        self.timestampsByUID = timestampsByUID
        self.vcardsByUID = vcardsByUID
        self.phoneIndex = phoneIndex
    }

    func displayName(forPhoneNumber raw: String) -> String? {
        phoneIndex.displayName(for: raw)
    }

    func uidTimestamps() -> [ContactsUIDTimestamp] {
        entries.map { ContactsUIDTimestamp(uid: $0.uid, timestamp: $0.timestamp) }
    }

    func vCardEntries(forUIDs uids: [String]) -> [ContactsVCardEntry] {
        let wanted = Set(uids)
        return entries
            .filter { wanted.contains($0.uid) }
            .map { ContactsVCardEntry(uid: $0.uid, vcard: $0.vcard) }
    }
}

/// Builds the cached contact snapshot. A contact's timestamp is kept while
/// its vCard content hash is unchanged and advanced when the vCard changes.
enum ContactsSnapshotBuilder {
    static func contentHash(for vcard: String) -> String {
        let digest = SHA256.hash(data: Data(vcard.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func previousRecords(from snapshot: ContactsSnapshot) -> [String: ContactsTimestampRecord] {
        var records: [String: ContactsTimestampRecord] = [:]
        for entry in snapshot.entries {
            records[entry.uid] = ContactsTimestampRecord(
                contentHash: entry.contentHash,
                timestamp: entry.timestamp
            )
        }
        return records
    }

    static func build(
        contacts: [ContactsRawContact],
        previous: [String: ContactsTimestampRecord] = [:],
        nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> ContactsSnapshot {
        let baseNow = max(0, nowMillis)
        var seen = Set<String>()
        var entries: [ContactsSnapshotEntry] = []

        for contact in contacts {
            let uid = contact.uid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uid.isEmpty, !contact.vcard.isEmpty, seen.insert(uid).inserted else { continue }
            let hash = contentHash(for: contact.vcard)
            let previousRecord = previous[uid]
            let timestamp: Int64
            if let previousRecord, previousRecord.contentHash == hash {
                timestamp = previousRecord.timestamp
            } else {
                timestamp = max(baseNow, (previousRecord?.timestamp ?? 0) + 1)
            }
            entries.append(ContactsSnapshotEntry(
                uid: uid,
                timestamp: timestamp,
                contentHash: hash,
                vcard: contact.vcard,
                displayName: contact.displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                phoneNumbers: contact.phoneNumbers
            ))
        }

        entries.sort { $0.uid < $1.uid }
        var timestamps: [String: Int64] = [:]
        var vcards: [String: String] = [:]
        for entry in entries {
            timestamps[entry.uid] = entry.timestamp
            vcards[entry.uid] = entry.vcard
        }
        let phoneIndex = ContactsPhoneIndex(contacts: entries.map {
            (name: $0.displayName, phoneNumbers: $0.phoneNumbers)
        })
        return ContactsSnapshot(
            entries: entries,
            timestampsByUID: timestamps,
            vcardsByUID: vcards,
            phoneIndex: phoneIndex
        )
    }
}

struct ContactsUIDTimestamp: Equatable {
    let uid: String
    let timestamp: Int64
}

struct ContactsVCardEntry: Equatable {
    let uid: String
    let vcard: String
}

/// Tolerant codec for the KDE Connect contacts packets. Upstream sends a
/// `uids` array plus flat `uid -> value` body entries; some implementations
/// use `timestamps`/`vcards` maps or parallel arrays and numeric UIDs or
/// string timestamps, so both shapes are accepted when parsing.
enum ContactsPacketCodec {
    static let maxRequestedUIDs = 2000
    static let maxUIDLength = 256

    private static let reservedKeys: Set<String> = ["uids", "timestamps", "vcards"]

    static func parseRequestedUIDs(body: [String: Any]) -> [String] {
        var result = parseUIDCollection(body["uids"], limit: maxRequestedUIDs)
        if result.isEmpty {
            for key in body.keys.sorted() where !reservedKeys.contains(key) {
                appendUID(key, to: &result, limit: maxRequestedUIDs)
            }
        }
        return result
    }

    static func parseUIDTimestamps(body: [String: Any]) -> [ContactsUIDTimestamp] {
        let uids = parseUIDCollection(body["uids"], limit: maxRequestedUIDs)
        var nestedMap: [String: Int64] = [:]
        var aligned: [Int64?] = []

        if let rawTimestamps = body["timestamps"] {
            if let dict = rawTimestamps as? [String: Any] {
                for (key, value) in dict {
                    if let uid = stringValue(key), let timestamp = int64Value(value) {
                        nestedMap[uid] = timestamp
                    }
                }
            } else if let array = rawTimestamps as? [Any] {
                for element in array {
                    if let timestamp = int64Value(element) {
                        aligned.append(timestamp)
                    } else if let dict = element as? [String: Any],
                              let uid = stringValue(dict["uid"] ?? dict["id"]),
                              let timestamp = int64Value(dict["timestamp"] ?? dict["value"]) {
                        nestedMap[uid] = timestamp
                        aligned.append(timestamp)
                    } else {
                        aligned.append(nil)
                    }
                }
            } else if let timestamp = int64Value(rawTimestamps), let first = uids.first {
                nestedMap[first] = timestamp
            }
        }

        // Tolerate `uids` as a map of uid -> timestamp.
        if let uidMap = body["uids"] as? [String: Any] {
            for (key, value) in uidMap {
                if let uid = stringValue(key), nestedMap[uid] == nil, let timestamp = int64Value(value) {
                    nestedMap[uid] = timestamp
                }
            }
        }

        var flatMap: [String: Int64] = [:]
        for (key, value) in body where !reservedKeys.contains(key) {
            if let uid = stringValue(key), let timestamp = int64Value(value) {
                flatMap[uid] = timestamp
            }
        }

        var result: [ContactsUIDTimestamp] = []
        if !uids.isEmpty {
            for (index, uid) in uids.enumerated() {
                let timestamp = nestedMap[uid]
                    ?? flatMap[uid]
                    ?? (index < aligned.count ? aligned[index] : nil)
                if let timestamp {
                    result.append(ContactsUIDTimestamp(uid: uid, timestamp: timestamp))
                }
            }
        } else {
            var combined = nestedMap
            for (uid, timestamp) in flatMap where combined[uid] == nil {
                combined[uid] = timestamp
            }
            for uid in combined.keys.sorted() {
                if let timestamp = combined[uid] {
                    result.append(ContactsUIDTimestamp(uid: uid, timestamp: timestamp))
                }
            }
        }
        return result.sorted { $0.uid < $1.uid }
    }

    static func parseVCards(body: [String: Any]) -> [ContactsVCardEntry] {
        let uids = parseUIDCollection(body["uids"], limit: maxRequestedUIDs)
        var result: [ContactsVCardEntry] = []
        var seen = Set<String>()

        func append(_ rawUID: String?, _ rawVCard: Any?) {
            guard let rawUID else { return }
            let uid = rawUID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uid.isEmpty, uid.count <= maxUIDLength, seen.insert(uid).inserted else { return }
            guard let vcard = vCardString(rawVCard) else { return }
            result.append(ContactsVCardEntry(uid: uid, vcard: vcard))
        }

        if let rawVCards = body["vcards"] {
            if let dict = rawVCards as? [String: Any] {
                for key in dict.keys.sorted() {
                    if let nested = dict[key] as? [String: Any] {
                        let uid = stringValue(nested["uid"]) ?? key
                        append(uid, nested["vcard"] ?? nested["data"] ?? nested["value"])
                    } else {
                        append(key, dict[key])
                    }
                }
            } else if let array = rawVCards as? [Any] {
                for (index, element) in array.enumerated() {
                    if element is String {
                        append(index < uids.count ? uids[index] : nil, element)
                    } else if let dict = element as? [String: Any] {
                        let uid = stringValue(dict["uid"])
                            ?? stringValue(dict["id"])
                            ?? (index < uids.count ? uids[index] : nil)
                        append(uid, dict["vcard"] ?? dict["data"] ?? dict["value"])
                    }
                }
            } else if let vcard = rawVCards as? String, let first = uids.first {
                append(first, vcard)
            }
        }

        // Upstream canonical shape: `uids` array plus flat `uid -> vcard` keys.
        for uid in uids {
            guard let raw = body[uid] else { continue }
            if let dict = raw as? [String: Any] {
                append(uid, dict["vcard"] ?? dict["data"] ?? dict["value"])
            } else {
                append(uid, raw)
            }
        }

        if result.isEmpty && uids.isEmpty {
            for key in body.keys.sorted() where !reservedKeys.contains(key) {
                append(key, body[key])
            }
        }
        return result.sorted { $0.uid < $1.uid }
    }

    static func responseUIDsTimestampsBody(
        entries: [ContactsUIDTimestamp],
        nested: Bool = false
    ) -> [String: Any] {
        var unique: [String: Int64] = [:]
        for entry in entries {
            let uid = entry.uid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uid.isEmpty, uid.count <= maxUIDLength else { continue }
            unique[uid] = entry.timestamp
        }
        let uids = unique.keys.sorted()
        var body: [String: Any] = ["uids": uids]
        if nested {
            var timestamps: [String: Int64] = [:]
            for uid in uids {
                if let timestamp = unique[uid] { timestamps[uid] = timestamp }
            }
            body["timestamps"] = timestamps
        } else {
            for uid in uids {
                if let timestamp = unique[uid] {
                    body[uid] = timestamp
                }
            }
        }
        return body
    }

    static func responseVCardsBody(
        entries: [ContactsVCardEntry],
        nested: Bool = false
    ) -> [String: Any] {
        var unique: [String: String] = [:]
        for entry in entries {
            let uid = entry.uid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uid.isEmpty, uid.count <= maxUIDLength else { continue }
            guard let vcard = vCardString(entry.vcard) else { continue }
            unique[uid] = vcard
        }
        let uids = unique.keys.sorted()
        var body: [String: Any] = ["uids": uids]
        if nested {
            var vcards: [String: String] = [:]
            for uid in uids {
                if let vcard = unique[uid] { vcards[uid] = vcard }
            }
            body["vcards"] = vcards
        } else {
            for uid in uids {
                if let vcard = unique[uid] {
                    body[uid] = vcard
                }
            }
        }
        return body
    }

    // MARK: Helpers

    private static func parseUIDCollection(_ raw: Any?, limit: Int) -> [String] {
        guard let raw, !(raw is NSNull) else { return [] }
        var result: [String] = []
        if let array = raw as? [Any] {
            for element in array {
                if let uid = uidFromElement(element) {
                    appendUID(uid, to: &result, limit: limit)
                }
            }
        } else if let dict = raw as? [String: Any] {
            for key in dict.keys.sorted() {
                appendUID(key, to: &result, limit: limit)
            }
        } else if let uid = uidFromElement(raw) {
            appendUID(uid, to: &result, limit: limit)
        }
        return result
    }

    private static func uidFromElement(_ element: Any) -> String? {
        if let direct = stringValue(element) { return direct }
        if let dict = element as? [String: Any] {
            return stringValue(dict["uid"]) ?? stringValue(dict["id"])
        }
        return nil
    }

    private static func appendUID(_ raw: String?, to list: inout [String], limit: Int) {
        guard list.count < limit, let raw else { return }
        let uid = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uid.isEmpty, uid.count <= maxUIDLength, !list.contains(uid) else { return }
        list.append(uid)
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        if value is Bool { return nil }
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = value as? NSNumber {
            let type = String(cString: number.objCType)
            if type == "c" || type == "B" { return nil }
            let doubleValue = number.doubleValue
            guard doubleValue.isFinite else { return nil }
            if doubleValue == doubleValue.rounded(), let integer = Int64(exactly: doubleValue) {
                return String(integer)
            }
            return String(doubleValue)
        }
        if let number = value as? Int64 { return String(number) }
        if let number = value as? Int { return String(number) }
        if let number = value as? Double, number.isFinite {
            if number == number.rounded(), let integer = Int64(exactly: number) {
                return String(integer)
            }
            return String(number)
        }
        return nil
    }

    private static func int64Value(_ value: Any?) -> Int64? {
        guard let value, !(value is NSNull) else { return nil }
        if value is Bool { return nil }
        if let number = value as? NSNumber {
            let type = String(cString: number.objCType)
            if type == "c" || type == "B" { return nil }
            let doubleValue = number.doubleValue
            guard doubleValue.isFinite, doubleValue == doubleValue.rounded() else { return nil }
            return Int64(exactly: doubleValue)
        }
        if let number = value as? Int64 { return number }
        if let number = value as? Int { return Int64(number) }
        if let number = value as? Int32 { return Int64(number) }
        if let number = value as? UInt64, number <= UInt64(Int64.max) { return Int64(number) }
        if let number = value as? Double {
            guard number.isFinite, number == number.rounded() else { return nil }
            return Int64(exactly: number)
        }
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let integer = Int64(trimmed) { return integer }
            if let doubleValue = Double(trimmed),
               doubleValue.isFinite,
               doubleValue == doubleValue.rounded() {
                return Int64(exactly: doubleValue)
            }
        }
        return nil
    }

    private static func vCardString(_ value: Any?) -> String? {
        guard let value, !(value is NSNull), !(value is Bool) else { return nil }
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return stringValue(value)
    }
}

enum ContactTitleEnrichment {
    /// Replaces a phone-number-like notification title with a matching contact
    /// name. Unknown numbers and non-phone titles are left untouched.
    static func enrichedTitle(_ title: String, resolver: (String) -> String?) -> String {
        guard ContactsPhoneNumber.isPhoneNumberLike(title) else { return title }
        guard let name = resolver(title)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return title }
        return name
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

// MARK: - Contacts.framework integration

@MainActor
final class ContactsService: ObservableObject {
    static let shared = ContactsService()

    @Published private(set) var authorizationState: ContactsAuthorizationState
    @Published private(set) var revision = 0

    private(set) var snapshot: ContactsSnapshot = .empty
    private let store = CNContactStore()
    private var observers: [UUID: () -> Void] = [:]
    private var didStart = false
    private var storeChangeObserver: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var refreshTask: Task<Void, Never>?
    private var hasLoadedSnapshot = false
    private var lastRefreshAt: Date?

    private init() {
        authorizationState = ContactsService.mapAuthorization(CNContactStore.authorizationStatus(for: .contacts))
    }

    /// Registers change observers and loads an already-authorized cache. Never
    /// prompts for Contacts access at app start.
    func start() {
        guard !didStart else { return }
        didStart = true
        storeChangeObserver = NotificationCenter.default.addObserver(
            forName: .CNContactStoreDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleStoreChange()
            }
        }
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshIfAuthorized()
            }
        }
        refreshAuthorizationState()
        if authorizationState == .authorized {
            scheduleRefresh(debounceNanoseconds: 0)
        }
    }

    func addObserver(_ handler: @escaping () -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    func removeObserver(_ token: UUID) {
        observers.removeValue(forKey: token)
    }

    /// Called by onboarding/settings when the user grants or revokes access.
    func refreshIfAuthorized() {
        let previous = authorizationState
        refreshAuthorizationState()
        if authorizationState == .authorized && (previous != .authorized || !hasLoadedSnapshot) {
            scheduleRefresh(debounceNanoseconds: 0)
        }
    }

    /// Requests Contacts access only from an explicit local user action
    /// (onboarding / Permissions panel), never from remote phone requests.
    /// Returns the resulting authorization state.
    func requestAccessAndRefresh() async -> ContactsAuthorizationState {
        refreshAuthorizationState()
        switch authorizationState {
        case .authorized:
            if !hasLoadedSnapshot {
                await refresh()
            }
            return authorizationState
        case .denied, .restricted:
            return authorizationState
        case .notDetermined:
            let granted = await requestContactsAccess()
            refreshAuthorizationState()
            if granted || authorizationState == .authorized {
                await refresh()
            }
            return authorizationState
        }
    }

    /// Returns a snapshot for serving a phone request, refreshing when the
    /// cache is missing or older than `maxAge`.
    func snapshotForRequest(maxAge: TimeInterval = 1.0) async -> ContactsSnapshot {
        refreshAuthorizationState()
        guard authorizationState == .authorized else { return .empty }
        if hasLoadedSnapshot, let lastRefreshAt, Date().timeIntervalSince(lastRefreshAt) <= maxAge {
            return snapshot
        }
        await refresh()
        return snapshot
    }

    func displayName(forPhoneNumber raw: String) -> String? {
        guard authorizationState == .authorized else { return nil }
        return snapshot.displayName(forPhoneNumber: raw)
    }

    // MARK: Authorization & refresh

    private static func mapAuthorization(_ status: CNAuthorizationStatus) -> ContactsAuthorizationState {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .restricted:
            return .restricted
        case .denied:
            return .denied
        case .authorized:
            return .authorized
        @unknown default:
            return .denied
        }
    }

    private func refreshAuthorizationState() {
        let mapped = ContactsService.mapAuthorization(CNContactStore.authorizationStatus(for: .contacts))
        guard mapped != authorizationState else { return }
        authorizationState = mapped
        if mapped != .authorized {
            hasLoadedSnapshot = false
            lastRefreshAt = nil
            if !snapshot.entries.isEmpty {
                snapshot = .empty
            }
            revision += 1
            notifyObservers()
        }
    }

    private func requestContactsAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            store.requestAccess(for: .contacts) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }

    private func handleStoreChange() {
        let previous = authorizationState
        refreshAuthorizationState()
        if authorizationState == .authorized {
            if previous != .authorized || !hasLoadedSnapshot {
                scheduleRefresh(debounceNanoseconds: 0)
            } else {
                scheduleRefresh(debounceNanoseconds: 300_000_000)
            }
        }
    }

    private func scheduleRefresh(debounceNanoseconds: UInt64) {
        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            if debounceNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: debounceNanoseconds)
            }
            guard !Task.isCancelled, let self else { return }
            self.refreshAuthorizationState()
            guard self.authorizationState == .authorized else { return }
            await self.refresh()
        }
    }

    private func refresh() async {
        refreshAuthorizationState()
        guard authorizationState == .authorized else { return }
        guard let rawContacts = await ContactsService.fetchRawContacts(store: store) else { return }
        let previous = ContactsSnapshotBuilder.previousRecords(from: snapshot)
        let built = ContactsSnapshotBuilder.build(
            contacts: rawContacts,
            previous: previous,
            nowMillis: Int64(Date().timeIntervalSince1970 * 1000)
        )
        hasLoadedSnapshot = true
        lastRefreshAt = Date()
        applySnapshot(built)
    }

    private func applySnapshot(_ newSnapshot: ContactsSnapshot) {
        guard newSnapshot.entries != snapshot.entries else { return }
        snapshot = newSnapshot
        revision += 1
        notifyObservers()
    }

    private func notifyObservers() {
        for handler in observers.values {
            handler()
        }
    }

    nonisolated private static func fetchRawContacts(store: CNContactStore) async -> [ContactsRawContact]? {
        await Task.detached(priority: .utility) { () -> [ContactsRawContact]? in
            let keys: [CNKeyDescriptor] = [
                CNContactVCardSerialization.descriptorForRequiredKeys(),
                CNContactIdentifierKey as CNKeyDescriptor,
                CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                CNContactPhoneNumbersKey as CNKeyDescriptor
            ]
            let request = CNContactFetchRequest(keysToFetch: keys)
            request.sortOrder = .userDefault
            var results: [ContactsRawContact] = []
            do {
                try store.enumerateContacts(with: request) { contact, _ in
                    let uid = contact.identifier
                    guard !uid.isEmpty,
                          let data = try? CNContactVCardSerialization.data(with: [contact]),
                          let vcard = String(data: data, encoding: .utf8),
                          !vcard.isEmpty else { return }
                    let formatted = CNContactFormatter.string(from: contact, style: .fullName)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let organization = contact.organizationName
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let name: String
                    if let formatted, !formatted.isEmpty {
                        name = formatted
                    } else if !organization.isEmpty {
                        name = organization
                    } else {
                        name = ""
                    }
                    let phones = contact.phoneNumbers
                        .map { $0.value.stringValue }
                        .filter { !$0.isEmpty }
                    results.append(ContactsRawContact(
                        uid: uid,
                        vcard: vcard,
                        displayName: name,
                        phoneNumbers: phones
                    ))
                }
                return results
            } catch {
                KLog.log("[Contacts] Failed to read contacts", level: .error)
                return nil
            }
        }.value
    }
}

#endif
