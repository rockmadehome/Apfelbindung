import Foundation

// MARK: - Pure SMS models and decisions (shared with Tools/LogicTests)

enum SMSDeliveryState: String, Codable, Equatable {
    case sending
    case sent
    case failed
    case unconfirmed
}

enum SMSAttachmentState: String, Codable, Equatable {
    case remote
    case downloading
    case downloaded
    case failed
    case cancelled
}

struct SMSConversation: Identifiable, Equatable, Codable {
    let id: Int64
    var name: String
    var phoneNumber: String
    var lastMessage: String
    var lastMessageDate: Date
    var unreadCount: Int
    var contactMatchedName: String? = nil

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

/// Pending attachment request metadata used for deterministic attachment_file matching.
struct SMSPendingAttachmentMatch: Equatable {
    let index: Int
    let threadId: Int64
    let messageId: Int64
    let attachmentId: String
    let partId: Int64
    let uniqueIdentifier: String
    let createdAt: Date
    /// Known names for the pending attachment (filename, unique id, display name).
    let attachmentNames: [String]
}

/// Matches an incoming `kdeconnect.sms.attachment_file` to exactly one pending
/// request using exact identifiers/filename. Ambiguous or conflicting metadata
/// is rejected (returns nil) instead of falling back to the oldest request.
enum SMSAttachmentRequestMatcher {
    static func match(
        pending: [SMSPendingAttachmentMatch],
        partId: Int64?,
        uniqueIdentifier: String?,
        threadId: Int64?,
        filename: String?
    ) -> Int? {
        guard !pending.isEmpty else { return nil }
        let trimmedFilename = filename?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedUnique = uniqueIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var candidates = Array(pending.indices)
        var usedIdentifier = false

        if let partId {
            usedIdentifier = true
            candidates = candidates.filter { pending[$0].partId == partId }
            if candidates.isEmpty { return nil }
        }
        if !trimmedUnique.isEmpty {
            usedIdentifier = true
            candidates = candidates.filter { pending[$0].uniqueIdentifier == trimmedUnique }
            if candidates.isEmpty { return nil }
        }
        if let threadId {
            usedIdentifier = true
            candidates = candidates.filter { pending[$0].threadId == threadId }
            if candidates.isEmpty { return nil }
        }

        if candidates.count == 1 {
            return pending[candidates[0]].index
        }
        if !trimmedFilename.isEmpty {
            let named = candidates.filter { pending[$0].attachmentNames.contains(trimmedFilename) }
            if named.count == 1 { return pending[named[0]].index }
            return nil
        }
        if !usedIdentifier && candidates.count == 1 {
            return pending[candidates[0]].index
        }
        return nil
    }
}

struct SMSAttachment: Identifiable, Equatable, Codable {
    let id: String
    var partId: Int64?
    var uniqueIdentifier: String?
    var mimeType: String?
    var name: String?
    var sizeBytes: Int64?
    var state: SMSAttachmentState
    var localPath: String?
    var progress: Double
    var downloadedBytes: Int64?
    var errorMessage: String?
    var transferId: String?

    init(
        id: String,
        partId: Int64? = nil,
        uniqueIdentifier: String? = nil,
        mimeType: String? = nil,
        name: String? = nil,
        sizeBytes: Int64? = nil,
        state: SMSAttachmentState = .remote,
        localPath: String? = nil,
        progress: Double = 0,
        downloadedBytes: Int64? = nil,
        errorMessage: String? = nil,
        transferId: String? = nil
    ) {
        self.id = id
        self.partId = partId
        self.uniqueIdentifier = uniqueIdentifier
        self.mimeType = mimeType
        self.name = name
        self.sizeBytes = sizeBytes
        self.state = state
        self.localPath = localPath
        self.progress = progress
        self.downloadedBytes = downloadedBytes
        self.errorMessage = errorMessage
        self.transferId = transferId
    }

    enum CodingKeys: String, CodingKey {
        case id, partId, uniqueIdentifier, mimeType, name, sizeBytes, state
        case localPath, progress, downloadedBytes, errorMessage, transferId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decode(String.self, forKey: .id)) ?? UUID().uuidString
        if let value = try? container.decode(Int64.self, forKey: .partId) { self.partId = value } else { self.partId = nil }
        if let value = try? container.decode(String.self, forKey: .uniqueIdentifier) { self.uniqueIdentifier = value } else { self.uniqueIdentifier = nil }
        if let value = try? container.decode(String.self, forKey: .mimeType) { self.mimeType = value } else { self.mimeType = nil }
        if let value = try? container.decode(String.self, forKey: .name) { self.name = value } else { self.name = nil }
        if let value = try? container.decode(Int64.self, forKey: .sizeBytes) { self.sizeBytes = value } else { self.sizeBytes = nil }
        self.state = (try? container.decode(SMSAttachmentState.self, forKey: .state)) ?? .remote
        if let value = try? container.decode(String.self, forKey: .localPath) { self.localPath = value } else { self.localPath = nil }
        self.progress = (try? container.decode(Double.self, forKey: .progress)) ?? 0
        if let value = try? container.decode(Int64.self, forKey: .downloadedBytes) { self.downloadedBytes = value } else { self.downloadedBytes = nil }
        if let value = try? container.decode(String.self, forKey: .errorMessage) { self.errorMessage = value } else { self.errorMessage = nil }
        if let value = try? container.decode(String.self, forKey: .transferId) { self.transferId = value } else { self.transferId = nil }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(partId, forKey: .partId)
        try container.encodeIfPresent(uniqueIdentifier, forKey: .uniqueIdentifier)
        try container.encodeIfPresent(mimeType, forKey: .mimeType)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(sizeBytes, forKey: .sizeBytes)
        try container.encode(state, forKey: .state)
        try container.encodeIfPresent(localPath, forKey: .localPath)
        try container.encode(progress, forKey: .progress)
        try container.encodeIfPresent(downloadedBytes, forKey: .downloadedBytes)
        try container.encodeIfPresent(errorMessage, forKey: .errorMessage)
        try container.encodeIfPresent(transferId, forKey: .transferId)
    }

    var displayName: String {
        if let name, !name.isEmpty { return name }
        if let uniqueIdentifier, !uniqueIdentifier.isEmpty { return uniqueIdentifier }
        return id
    }

    var canRetry: Bool {
        state == .remote || state == .failed || state == .cancelled
    }

    @discardableResult
    mutating func beginDownload(transferId: String? = nil, resetProgress: Bool = true) -> Bool {
        if state == .downloaded { return false }
        if state != .downloading {
            guard canRetry else { return false }
            state = .downloading
            localPath = nil
        }
        if resetProgress {
            progress = 0
            downloadedBytes = 0
        }
        errorMessage = nil
        self.transferId = transferId
        return true
    }

    @discardableResult
    mutating func updateProgress(downloadedBytes: Int64, expectedBytes: Int64) -> Bool {
        guard state == .downloading else { return false }
        let bounded = expectedBytes > 0 ? min(max(0, downloadedBytes), expectedBytes) : max(0, downloadedBytes)
        self.downloadedBytes = bounded
        if expectedBytes > 0 {
            progress = min(1, max(0, Double(bounded) / Double(expectedBytes)))
        }
        return true
    }

    @discardableResult
    mutating func markDownloaded(localPath: String, name: String? = nil) -> Bool {
        guard state == .downloading else { return false }
        state = .downloaded
        self.localPath = localPath
        if let name, !name.isEmpty { self.name = name }
        progress = 1
        errorMessage = nil
        return true
    }

    @discardableResult
    mutating func markFailed(_ message: String) -> Bool {
        guard state == .downloading else { return false }
        state = .failed
        errorMessage = message.isEmpty ? String(localized: "Download failed") : message
        return true
    }

    @discardableResult
    mutating func markCancelled() -> Bool {
        guard state == .downloading else { return false }
        state = .cancelled
        errorMessage = nil
        return true
    }

    static func parseList(_ raw: Any?, messageId: Int64) -> [SMSAttachment] {
        let items: [Any]
        if let array = raw as? [Any] {
            items = array
        } else if let dict = raw as? [String: Any] {
            items = [dict]
        } else {
            return []
        }
        var result: [SMSAttachment] = []
        for (index, item) in items.enumerated() {
            guard let dict = item as? [String: Any] else { continue }
            let partId = SMSParse.int64(dict, keys: ["part_id", "partId", "partID", "partid"])
            let unique = SMSParse.string(dict, keys: ["unique_identifier", "uniqueIdentifier", "unique_id", "uniqueId", "uniqueID"])
            let mime = SMSParse.string(dict, keys: ["mime_type", "mimeType", "mime"])
            let name = SMSParse.string(dict, keys: ["name", "filename", "fileName", "file_name", "displayName", "display_name"])
            let size = SMSParse.int64(dict, keys: ["size", "sizeBytes", "size_bytes", "length", "file_size", "fileSize"])
            guard partId != nil || unique != nil || mime != nil || name != nil else { continue }
            let id: String
            if let unique, !unique.isEmpty {
                id = unique
            } else if let partId {
                id = String(partId)
            } else {
                id = "\(messageId)-attachment-\(index)"
            }
            result.append(SMSAttachment(
                id: id,
                partId: partId,
                uniqueIdentifier: unique,
                mimeType: mime,
                name: name,
                sizeBytes: size,
                state: .remote,
                localPath: nil,
                progress: 0,
                downloadedBytes: nil,
                errorMessage: nil,
                transferId: nil
            ))
        }
        return result
    }

    static func merge(existing: [SMSAttachment], incoming: [SMSAttachment]) -> [SMSAttachment] {
        var result = existing
        var indexById: [String: Int] = [:]
        for (index, attachment) in result.enumerated() { indexById[attachment.id] = index }
        for newAttachment in incoming {
            if let index = indexById[newAttachment.id] {
                var old = result[index]
                if let value = newAttachment.partId { old.partId = value }
                if let value = newAttachment.uniqueIdentifier, !value.isEmpty { old.uniqueIdentifier = value }
                if let value = newAttachment.mimeType, !value.isEmpty { old.mimeType = value }
                if let value = newAttachment.name, !value.isEmpty,
                   old.name == nil || old.name?.isEmpty == true {
                    old.name = value
                }
                if let value = newAttachment.sizeBytes { old.sizeBytes = value }
                result[index] = old
            } else {
                result.append(newAttachment)
                indexById[newAttachment.id] = result.count - 1
            }
        }
        return result
    }
}

struct SMSMessage: Identifiable, Equatable, Codable {
    let id: Int64
    let threadId: Int64
    let address: String
    let body: String
    let date: Date
    let type: Int
    var read: Bool
    var attachments: [SMSAttachment]
    var deliveryState: SMSDeliveryState?
    var deliveryError: String?
    var localID: String?

    var isFromMe: Bool { type == 2 }

    var effectiveDeliveryState: SMSDeliveryState? {
        if let deliveryState { return deliveryState }
        return isFromMe ? .sent : nil
    }

    init(
        id: Int64,
        threadId: Int64,
        address: String,
        body: String,
        date: Date,
        type: Int,
        read: Bool,
        attachments: [SMSAttachment] = [],
        deliveryState: SMSDeliveryState? = nil,
        deliveryError: String? = nil,
        localID: String? = nil
    ) {
        self.id = id
        self.threadId = threadId
        self.address = address
        self.body = body
        self.date = date
        self.type = type
        self.read = read
        self.attachments = attachments
        self.deliveryState = deliveryState
        self.deliveryError = deliveryError
        self.localID = localID
    }

    enum CodingKeys: String, CodingKey {
        case id, threadId, address, body, date, type, read
        case attachments, deliveryState, deliveryError, localID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(Int64.self, forKey: .id)
        self.threadId = try container.decode(Int64.self, forKey: .threadId)
        self.address = (try? container.decode(String.self, forKey: .address)) ?? ""
        self.body = (try? container.decode(String.self, forKey: .body)) ?? ""
        if let value = try? container.decode(Date.self, forKey: .date) {
            self.date = value
        } else if let value = try? container.decode(Double.self, forKey: .date) {
            self.date = Date(timeIntervalSinceReferenceDate: value)
        } else {
            self.date = Date(timeIntervalSince1970: 0)
        }
        if let value = try? container.decode(Int.self, forKey: .type) {
            self.type = value
        } else if let value = try? container.decode(Int64.self, forKey: .type) {
            self.type = Int(value)
        } else {
            self.type = 1
        }
        if let value = try? container.decode(Bool.self, forKey: .read) {
            self.read = value
        } else if let value = try? container.decode(Int.self, forKey: .read) {
            self.read = value != 0
        } else {
            self.read = true
        }
        if let value = try? container.decode([SMSAttachment].self, forKey: .attachments) {
            self.attachments = value
        } else {
            self.attachments = []
        }
        self.deliveryState = try? container.decode(SMSDeliveryState.self, forKey: .deliveryState)
        self.deliveryError = try? container.decode(String.self, forKey: .deliveryError)
        self.localID = try? container.decode(String.self, forKey: .localID)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(threadId, forKey: .threadId)
        try container.encode(address, forKey: .address)
        try container.encode(body, forKey: .body)
        try container.encode(date, forKey: .date)
        try container.encode(type, forKey: .type)
        try container.encode(read, forKey: .read)
        if !attachments.isEmpty { try container.encode(attachments, forKey: .attachments) }
        try container.encodeIfPresent(deliveryState, forKey: .deliveryState)
        try container.encodeIfPresent(deliveryError, forKey: .deliveryError)
        try container.encodeIfPresent(localID, forKey: .localID)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

enum SMSDeliveryPolicy {
    static let confirmationClockSkewTolerance: TimeInterval = 300

    static func canRetry(_ state: SMSDeliveryState?) -> Bool {
        state == .failed || state == .unconfirmed
    }

    static func normalizeOnLoad(_ state: SMSDeliveryState?) -> SMSDeliveryState? {
        state == .sending ? .unconfirmed : state
    }

    static func normalizedPhone(_ value: String) -> String {
        let digits = value.filter { $0.isNumber }
        if !digits.isEmpty { return digits }
        return value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func matchesOutgoing(optimistic: SMSMessage, incoming: SMSMessage) -> Bool {
        guard optimistic.localID != nil, optimistic.isFromMe, incoming.isFromMe else { return false }
        guard let state = optimistic.deliveryState,
              state == .sending || state == .unconfirmed || state == .failed else { return false }
        guard !optimistic.body.isEmpty, optimistic.body == incoming.body else { return false }
        let optimisticAddress = normalizedPhone(optimistic.address)
        let incomingAddress = normalizedPhone(incoming.address)
        guard !optimisticAddress.isEmpty, optimisticAddress == incomingAddress else { return false }
        guard incoming.id > 0 else { return false }
        return incoming.date >= optimistic.date.addingTimeInterval(-confirmationClockSkewTolerance)
    }
}

struct SMSCache: Codable {
    var conversations: [SMSConversation]
    var messages: [Int64: [SMSMessage]]
    var readWatermarks: [String: Double]?

    init(
        conversations: [SMSConversation],
        messages: [Int64: [SMSMessage]],
        readWatermarks: [String: Double]? = nil
    ) {
        self.conversations = conversations
        self.messages = messages
        self.readWatermarks = readWatermarks
    }

    enum CodingKeys: String, CodingKey {
        case conversations, messages, readWatermarks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.conversations = (try? container.decode([SMSConversation].self, forKey: .conversations)) ?? []
        self.messages = (try? container.decode([Int64: [SMSMessage]].self, forKey: .messages)) ?? [:]
        self.readWatermarks = try? container.decode([String: Double].self, forKey: .readWatermarks)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(conversations, forKey: .conversations)
        try container.encode(messages, forKey: .messages)
        try container.encodeIfPresent(readWatermarks, forKey: .readWatermarks)
    }
}

struct SMSProcessResult: Equatable {
    let parsed: Int
    let skipped: Int
    let confirmedLocalIDs: [String]
}

struct SMSDeviceState: Equatable {
    var conversations: [SMSConversation] = []
    var messages: [Int64: [SMSMessage]] = [:]
    var readWatermarks: [String: Double] = [:]

    init() {}

    init(cache: SMSCache) {
        self.conversations = cache.conversations
        self.readWatermarks = cache.readWatermarks ?? [:]
        var loaded: [Int64: [SMSMessage]] = [:]
        for (threadId, rawMessages) in cache.messages {
            let normalized = rawMessages.map { original -> SMSMessage in
                var message = original
                if message.deliveryState == .sending {
                    message.deliveryState = .unconfirmed
                    message.deliveryError = String(localized: "Not confirmed by phone")
                }
                for index in message.attachments.indices where message.attachments[index].state == .downloading {
                    message.attachments[index].state = .failed
                    message.attachments[index].errorMessage = String(localized: "Download interrupted")
                    message.attachments[index].transferId = nil
                }
                return message
            }.sorted { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date < rhs.date }
                return lhs.id < rhs.id
            }
            loaded[threadId] = normalized
        }
        self.messages = loaded
        for index in conversations.indices {
            let threadId = conversations[index].id
            if let threadMessages = messages[threadId] {
                conversations[index].unreadCount = threadMessages.filter { !$0.isFromMe && !$0.read }.count
                if let latest = threadMessages.max(by: { lhs, rhs in
                    if lhs.date != rhs.date { return lhs.date < rhs.date }
                    return lhs.id < rhs.id
                }), latest.date >= conversations[index].lastMessageDate {
                    conversations[index].lastMessage = latest.body
                    conversations[index].lastMessageDate = latest.date
                }
            }
        }
    }

    func watermark(for threadId: Int64) -> Double? {
        readWatermarks[String(threadId)]
    }
}

struct SMSDataStore {
    private(set) var states: [String: SMSDeviceState] = [:]

    var deviceIds: [String] { states.keys.sorted() }

    func hasState(for deviceId: String) -> Bool {
        states[deviceId] != nil
    }

    func stateSnapshot(for deviceId: String) -> SMSDeviceState? {
        states[deviceId]
    }

    func conversations(for deviceId: String) -> [SMSConversation] {
        states[deviceId]?.conversations ?? []
    }

    func allMessages(for deviceId: String) -> [Int64: [SMSMessage]] {
        states[deviceId]?.messages ?? [:]
    }

    func messages(for deviceId: String, threadId: Int64) -> [SMSMessage] {
        states[deviceId]?.messages[threadId] ?? []
    }

    func attachment(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String
    ) -> SMSAttachment? {
        guard let messages = states[deviceId]?.messages[threadId],
              let message = messages.first(where: { $0.id == messageId }) else { return nil }
        return message.attachments.first(where: { $0.id == attachmentId })
    }

    mutating func replaceState(_ state: SMSDeviceState, for deviceId: String) {
        states[deviceId] = state
    }

    /// Replaces conversation display names with matching local contact names.
    /// Unknown numbers keep their existing display (normally the number), and
    /// a name previously applied from Contacts is reverted when the contact
    /// disappears or access is revoked.
    @discardableResult
    mutating func applyContactNames(
        deviceId: String? = nil,
        resolver: (String) -> String?
    ) -> Bool {
        let targetIds = deviceId.map { [$0] } ?? Array(states.keys)
        var anyChanged = false
        for id in targetIds {
            guard var state = states[id] else { continue }
            var changed = false
            for index in state.conversations.indices {
                var conversation = state.conversations[index]
                let lookupNumber = conversation.phoneNumber.isEmpty
                    ? conversation.name
                    : conversation.phoneNumber
                let resolved = resolver(lookupNumber)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let resolved, !resolved.isEmpty {
                    if conversation.name != resolved || conversation.contactMatchedName != resolved {
                        conversation.name = resolved
                        conversation.contactMatchedName = resolved
                        changed = true
                    }
                } else if conversation.contactMatchedName != nil {
                    if !conversation.phoneNumber.isEmpty {
                        conversation.name = conversation.phoneNumber
                    }
                    conversation.contactMatchedName = nil
                    changed = true
                }
                state.conversations[index] = conversation
            }
            if changed {
                states[id] = state
                anyChanged = true
            }
        }
        return anyChanged
    }

    mutating func setState(from cache: SMSCache, for deviceId: String) {
        states[deviceId] = SMSDeviceState(cache: cache)
    }

    mutating func processMessages(
        _ rawMessages: [Any],
        deviceId: String,
        now: Date = Date()
    ) -> SMSProcessResult {
        var state = states[deviceId] ?? SMSDeviceState()
        var parsedMessages: [SMSMessage] = []
        var metaByThread: [Int64: ThreadMeta] = [:]
        var parsed = 0
        var skipped = 0

        for raw in rawMessages {
            guard let msg = raw as? [String: Any] else {
                skipped += 1
                continue
            }
            let threadId = SMSParse.int64(msg, keys: ["threadId", "thread_id", "threadID"]) ?? addressBasedThreadId(msg)
            guard threadId > 0 else {
                skipped += 1
                continue
            }
            let msgId = SMSParse.int64(msg, keys: ["id", "_id", "messageId", "message_id"])
                ?? (Int64(now.timeIntervalSince1970 * 1000) + Int64(parsed))
            let address = (msg["address"] as? String) ?? (msg["phoneNumber"] as? String) ?? ""
            let body = (msg["body"] as? String) ?? ""
            let date = SMSParse.date(msg, keys: ["date"]) ?? Date(timeIntervalSince1970: 0)
            let type = Int(SMSParse.int64(msg, keys: ["type"]) ?? 1)
            let remoteRead = SMSParse.bool(msg, keys: ["read"]) ?? true
            let contactName = SMSParse.string(msg, keys: ["contactName", "contact_name", "name"])
            let rawName = (contactName?.isEmpty ?? true) ? address : contactName!
            let displayName = rawName.isEmpty ? extractSender(from: body) : rawName
            let rawAttachments = msg["attachments"] ?? msg["attachment"]
            let attachments = SMSAttachment.parseList(rawAttachments, messageId: msgId)
            var read = remoteRead
            if let watermark = state.watermark(for: threadId), date.timeIntervalSince1970 <= watermark {
                read = true
            }
            var message = SMSMessage(
                id: msgId,
                threadId: threadId,
                address: address,
                body: body,
                date: date,
                type: type,
                read: read,
                attachments: attachments
            )
            if message.isFromMe { message.deliveryState = .sent }
            parsedMessages.append(message)
            let meta = ThreadMeta(name: displayName, address: address, body: body, date: date)
            if let existing = metaByThread[threadId] {
                if date >= existing.date { metaByThread[threadId] = meta }
            } else {
                metaByThread[threadId] = meta
            }
            parsed += 1
        }

        let existingAllIDs = Set(state.messages.values.flatMap { $0.map { $0.id } })
        var confirmedLocalIDs: [String] = []
        var confirmedThreadIds = Set<Int64>()

        for index in parsedMessages.indices where parsedMessages[index].isFromMe {
            parsedMessages[index].deliveryState = .sent
            parsedMessages[index].deliveryError = nil
            guard !existingAllIDs.contains(parsedMessages[index].id) else { continue }
            if let match = findMatchingOptimistic(in: &state, incoming: parsedMessages[index]) {
                if let optimistic = state.messages[match.threadId]?[match.index], let localID = optimistic.localID {
                    confirmedLocalIDs.append(localID)
                }
                state.messages[match.threadId]?.remove(at: match.index)
                if state.messages[match.threadId]?.isEmpty == true {
                    state.messages.removeValue(forKey: match.threadId)
                    confirmedThreadIds.insert(match.threadId)
                }
            }
        }

        let grouped = Dictionary(grouping: parsedMessages, by: { $0.threadId })
        for (threadId, incomingList) in grouped {
            var threadMessages = state.messages[threadId] ?? []
            var indexById: [Int64: Int] = [:]
            for (index, item) in threadMessages.enumerated() { indexById[item.id] = index }
            for incoming in incomingList {
                if let index = indexById[incoming.id] {
                    var existing = threadMessages[index]
                    existing.read = existing.read || incoming.read
                    existing.attachments = SMSAttachment.merge(existing: existing.attachments, incoming: incoming.attachments)
                    if existing.isFromMe {
                        existing.deliveryState = .sent
                        existing.deliveryError = nil
                    }
                    threadMessages[index] = existing
                } else {
                    threadMessages.append(incoming)
                    indexById[incoming.id] = threadMessages.count - 1
                }
            }
            threadMessages.sort { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date < rhs.date }
                return lhs.id < rhs.id
            }
            state.messages[threadId] = threadMessages
        }

        var touchedThreads = Set(parsedMessages.map { $0.threadId })
        touchedThreads.formUnion(confirmedThreadIds)

        for threadId in touchedThreads {
            let threadMessages = state.messages[threadId] ?? []
            let latest = threadMessages.max { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date < rhs.date }
                return lhs.id < rhs.id
            }
            let meta = metaByThread[threadId]
            let unread = threadMessages.filter { !$0.isFromMe && !$0.read }.count
            let latestAddress = latest?.address ?? ""
            let address = latestAddress.isEmpty ? (meta?.address ?? "") : latestAddress
            var displayName = meta?.name ?? address
            if let index = state.conversations.firstIndex(where: { $0.id == threadId }) {
                var conversation = state.conversations[index]
                if displayName.isEmpty || displayName == address {
                    if !conversation.name.isEmpty && conversation.name != conversation.phoneNumber {
                        displayName = conversation.name
                    }
                }
                if !address.isEmpty { conversation.phoneNumber = address }
                if !displayName.isEmpty { conversation.name = displayName }
                if let latest, latest.date >= conversation.lastMessageDate {
                    conversation.lastMessage = latest.body
                    conversation.lastMessageDate = latest.date
                }
                conversation.unreadCount = unread
                state.conversations[index] = conversation
            } else if !threadMessages.isEmpty || meta != nil {
                state.conversations.append(SMSConversation(
                    id: threadId,
                    name: displayName.isEmpty ? address : displayName,
                    phoneNumber: address,
                    lastMessage: latest?.body ?? meta?.body ?? "",
                    lastMessageDate: latest?.date ?? meta?.date ?? now,
                    unreadCount: unread
                ))
            }
        }
        state.conversations.sort { $0.lastMessageDate > $1.lastMessageDate }
        states[deviceId] = state
        return SMSProcessResult(parsed: parsed, skipped: skipped, confirmedLocalIDs: confirmedLocalIDs)
    }

    mutating func addOutgoingMessage(
        deviceId: String,
        threadId: Int64,
        phoneNumber: String,
        body: String,
        now: Date = Date()
    ) -> SMSMessage {
        var state = states[deviceId] ?? SMSDeviceState()
        let resolvedThreadId = threadId > 0 ? threadId : addressBasedThreadId(["address": phoneNumber])
        var existingIds = Set(state.messages[resolvedThreadId]?.map { $0.id } ?? [])
        var localIdValue = -max(1, Int64(now.timeIntervalSince1970 * 1_000_000))
        while existingIds.contains(localIdValue) { localIdValue -= 1 }
        existingIds.insert(localIdValue)
        let localID = UUID().uuidString
        let message = SMSMessage(
            id: localIdValue,
            threadId: resolvedThreadId,
            address: phoneNumber,
            body: body,
            date: now,
            type: 2,
            read: true,
            attachments: [],
            deliveryState: .sending,
            deliveryError: nil,
            localID: localID
        )
        if state.messages[resolvedThreadId] != nil {
            state.messages[resolvedThreadId]?.append(message)
        } else {
            state.messages[resolvedThreadId] = [message]
        }
        state.messages[resolvedThreadId]?.sort { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            return lhs.id < rhs.id
        }
        if let index = state.conversations.firstIndex(where: { $0.id == resolvedThreadId }) {
            state.conversations[index].lastMessage = body
            state.conversations[index].lastMessageDate = now
            if state.conversations[index].phoneNumber.isEmpty {
                state.conversations[index].phoneNumber = phoneNumber
            }
        } else {
            state.conversations.append(SMSConversation(
                id: resolvedThreadId,
                name: phoneNumber.isEmpty ? "Unknown" : phoneNumber,
                phoneNumber: phoneNumber,
                lastMessage: body,
                lastMessageDate: now,
                unreadCount: 0
            ))
        }
        state.conversations.sort { $0.lastMessageDate > $1.lastMessageDate }
        states[deviceId] = state
        return message
    }

    func retryableMessage(deviceId: String, messageID: Int64) -> SMSMessage? {
        guard let state = states[deviceId], let located = locateMessage(in: state, messageID: messageID) else {
            return nil
        }
        let message = state.messages[located.threadId]![located.index]
        guard message.isFromMe, message.localID != nil, SMSDeliveryPolicy.canRetry(message.deliveryState) else {
            return nil
        }
        return message
    }

    @discardableResult
    mutating func markDeliverySending(deviceId: String, messageID: Int64) -> SMSMessage? {
        guard var state = states[deviceId], let located = locateMessage(in: state, messageID: messageID) else {
            return nil
        }
        var message = state.messages[located.threadId]![located.index]
        guard message.isFromMe, message.localID != nil, SMSDeliveryPolicy.canRetry(message.deliveryState) else {
            return nil
        }
        message.deliveryState = .sending
        message.deliveryError = nil
        state.messages[located.threadId]![located.index] = message
        states[deviceId] = state
        return message
    }

    @discardableResult
    mutating func markDeliveryUnconfirmed(
        deviceId: String,
        localID: String,
        reason: String = String(localized: "Phone did not confirm")
    ) -> Bool {
        guard var state = states[deviceId], let located = locateMessage(in: state, localID: localID) else {
            return false
        }
        var message = state.messages[located.threadId]![located.index]
        guard message.deliveryState == .sending else { return false }
        message.deliveryState = .unconfirmed
        message.deliveryError = reason.isEmpty ? String(localized: "Phone did not confirm") : reason
        state.messages[located.threadId]![located.index] = message
        states[deviceId] = state
        return true
    }

    @discardableResult
    mutating func markDeliveryFailed(
        deviceId: String,
        localID: String,
        reason: String
    ) -> Bool {
        guard var state = states[deviceId], let located = locateMessage(in: state, localID: localID) else {
            return false
        }
        var message = state.messages[located.threadId]![located.index]
        guard message.deliveryState == .sending else { return false }
        message.deliveryState = .failed
        message.deliveryError = reason.isEmpty ? String(localized: "Send failed") : reason
        state.messages[located.threadId]![located.index] = message
        states[deviceId] = state
        return true
    }

    @discardableResult
    mutating func discardMessage(deviceId: String, messageID: Int64) -> Bool {
        guard var state = states[deviceId], let located = locateMessage(in: state, messageID: messageID) else {
            return false
        }
        let message = state.messages[located.threadId]![located.index]
        guard message.isFromMe, message.localID != nil, SMSDeliveryPolicy.canRetry(message.deliveryState) else {
            return false
        }
        state.messages[located.threadId]?.remove(at: located.index)
        if let remaining = state.messages[located.threadId], !remaining.isEmpty {
            let latest = remaining.max { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date < rhs.date }
                return lhs.id < rhs.id
            }
            if let index = state.conversations.firstIndex(where: { $0.id == located.threadId }), let latest {
                state.conversations[index].lastMessage = latest.body
                state.conversations[index].lastMessageDate = latest.date
                state.conversations[index].unreadCount = remaining.filter { !$0.isFromMe && !$0.read }.count
            }
        } else {
            state.messages.removeValue(forKey: located.threadId)
            state.conversations.removeAll { $0.id == located.threadId }
        }
        states[deviceId] = state
        return true
    }

    @discardableResult
    mutating func markThreadRead(deviceId: String, threadId: Int64, now: Date = Date()) -> Bool {
        guard var state = states[deviceId] else { return false }
        let previous = state.readWatermarks[String(threadId)] ?? 0
        state.readWatermarks[String(threadId)] = max(previous, now.timeIntervalSince1970)
        if var threadMessages = state.messages[threadId] {
            for index in threadMessages.indices where !threadMessages[index].read {
                threadMessages[index].read = true
            }
            state.messages[threadId] = threadMessages
        }
        if let index = state.conversations.firstIndex(where: { $0.id == threadId }) {
            state.conversations[index].unreadCount = 0
        }
        states[deviceId] = state
        return true
    }

    @discardableResult
    mutating func handleDisconnect(
        deviceId: String,
        reason: String = String(localized: "Device disconnected before confirmation")
    ) -> [String] {
        guard var state = states[deviceId] else { return [] }
        var unconfirmedLocalIDs: [String] = []
        for threadId in Array(state.messages.keys) {
            guard var threadMessages = state.messages[threadId] else { continue }
            var changed = false
            for index in threadMessages.indices {
                if threadMessages[index].deliveryState == .sending,
                   let localID = threadMessages[index].localID {
                    threadMessages[index].deliveryState = .unconfirmed
                    threadMessages[index].deliveryError = reason
                    unconfirmedLocalIDs.append(localID)
                    changed = true
                }
                for attachmentIndex in threadMessages[index].attachments.indices
                    where threadMessages[index].attachments[attachmentIndex].state == .downloading {
                    threadMessages[index].attachments[attachmentIndex].state = .failed
                    threadMessages[index].attachments[attachmentIndex].errorMessage = String(localized: "Download interrupted")
                    threadMessages[index].attachments[attachmentIndex].transferId = nil
                    changed = true
                }
            }
            if changed { state.messages[threadId] = threadMessages }
        }
        states[deviceId] = state
        return unconfirmedLocalIDs
    }

    // MARK: Attachments

    @discardableResult
    mutating func setAttachmentDownloading(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String,
        transferId: String? = nil,
        resetProgress: Bool = true
    ) -> SMSAttachment? {
        guard var state = states[deviceId],
              let messageIndex = state.messages[threadId]?.firstIndex(where: { $0.id == messageId }),
              let attachmentIndex = state.messages[threadId]?[messageIndex].attachments.firstIndex(where: { $0.id == attachmentId }) else {
            return nil
        }
        var attachment = state.messages[threadId]![messageIndex].attachments[attachmentIndex]
        guard attachment.beginDownload(transferId: transferId, resetProgress: resetProgress) else { return nil }
        state.messages[threadId]![messageIndex].attachments[attachmentIndex] = attachment
        states[deviceId] = state
        return attachment
    }

    @discardableResult
    mutating func setAttachmentTransferId(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String,
        transferId: String
    ) -> SMSAttachment? {
        guard var state = states[deviceId],
              let messageIndex = state.messages[threadId]?.firstIndex(where: { $0.id == messageId }),
              let attachmentIndex = state.messages[threadId]?[messageIndex].attachments.firstIndex(where: { $0.id == attachmentId }) else {
            return nil
        }
        var attachment = state.messages[threadId]![messageIndex].attachments[attachmentIndex]
        guard attachment.state == .downloading else { return nil }
        attachment.transferId = transferId
        state.messages[threadId]![messageIndex].attachments[attachmentIndex] = attachment
        states[deviceId] = state
        return attachment
    }

    @discardableResult
    mutating func updateAttachmentProgress(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String,
        transferredBytes: Int64,
        expectedBytes: Int64
    ) -> SMSAttachment? {
        guard var state = states[deviceId],
              let messageIndex = state.messages[threadId]?.firstIndex(where: { $0.id == messageId }),
              let attachmentIndex = state.messages[threadId]?[messageIndex].attachments.firstIndex(where: { $0.id == attachmentId }) else {
            return nil
        }
        var attachment = state.messages[threadId]![messageIndex].attachments[attachmentIndex]
        guard attachment.updateProgress(downloadedBytes: transferredBytes, expectedBytes: expectedBytes) else { return nil }
        state.messages[threadId]![messageIndex].attachments[attachmentIndex] = attachment
        states[deviceId] = state
        return attachment
    }

    @discardableResult
    mutating func markAttachmentDownloaded(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String,
        localPath: String,
        name: String? = nil
    ) -> SMSAttachment? {
        guard var state = states[deviceId],
              let messageIndex = state.messages[threadId]?.firstIndex(where: { $0.id == messageId }),
              let attachmentIndex = state.messages[threadId]?[messageIndex].attachments.firstIndex(where: { $0.id == attachmentId }) else {
            return nil
        }
        var attachment = state.messages[threadId]![messageIndex].attachments[attachmentIndex]
        guard attachment.markDownloaded(localPath: localPath, name: name) else { return nil }
        state.messages[threadId]![messageIndex].attachments[attachmentIndex] = attachment
        states[deviceId] = state
        return attachment
    }

    @discardableResult
    mutating func markAttachmentFailed(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String,
        error: String
    ) -> SMSAttachment? {
        guard var state = states[deviceId],
              let messageIndex = state.messages[threadId]?.firstIndex(where: { $0.id == messageId }),
              let attachmentIndex = state.messages[threadId]?[messageIndex].attachments.firstIndex(where: { $0.id == attachmentId }) else {
            return nil
        }
        var attachment = state.messages[threadId]![messageIndex].attachments[attachmentIndex]
        guard attachment.markFailed(error) else { return nil }
        state.messages[threadId]![messageIndex].attachments[attachmentIndex] = attachment
        states[deviceId] = state
        return attachment
    }

    @discardableResult
    mutating func markAttachmentCancelled(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String
    ) -> SMSAttachment? {
        guard var state = states[deviceId],
              let messageIndex = state.messages[threadId]?.firstIndex(where: { $0.id == messageId }),
              let attachmentIndex = state.messages[threadId]?[messageIndex].attachments.firstIndex(where: { $0.id == attachmentId }) else {
            return nil
        }
        var attachment = state.messages[threadId]![messageIndex].attachments[attachmentIndex]
        guard attachment.markCancelled() else { return nil }
        state.messages[threadId]![messageIndex].attachments[attachmentIndex] = attachment
        states[deviceId] = state
        return attachment
    }

    // MARK: Cache

    func encodeCache(deviceId: String) -> Data? {
        guard let state = states[deviceId] else { return nil }
        let cache = SMSCache(
            conversations: state.conversations,
            messages: state.messages,
            readWatermarks: state.readWatermarks.isEmpty ? nil : state.readWatermarks
        )
        return try? JSONEncoder().encode(cache)
    }

    static func decodeCache(_ data: Data) -> SMSCache? {
        try? JSONDecoder().decode(SMSCache.self, from: data)
    }

    // MARK: Helpers

    private struct ThreadMeta {
        let name: String
        let address: String
        let body: String
        let date: Date
    }

    private func locateMessage(in state: SMSDeviceState, messageID: Int64) -> (threadId: Int64, index: Int)? {
        for (threadId, messages) in state.messages {
            if let index = messages.firstIndex(where: { $0.id == messageID }) {
                return (threadId, index)
            }
        }
        return nil
    }

    private func locateMessage(in state: SMSDeviceState, localID: String) -> (threadId: Int64, index: Int)? {
        for (threadId, messages) in state.messages {
            if let index = messages.firstIndex(where: { $0.localID == localID }) {
                return (threadId, index)
            }
        }
        return nil
    }

    private func findMatchingOptimistic(
        in state: inout SMSDeviceState,
        incoming: SMSMessage
    ) -> (threadId: Int64, index: Int)? {
        var best: (threadId: Int64, index: Int, date: Date)?
        for (threadId, messages) in state.messages {
            for (index, message) in messages.enumerated() {
                guard message.localID != nil, message.isFromMe else { continue }
                guard SMSDeliveryPolicy.matchesOutgoing(optimistic: message, incoming: incoming) else { continue }
                if let existing = best {
                    if message.date < existing.date { best = (threadId, index, message.date) }
                } else {
                    best = (threadId, index, message.date)
                }
            }
        }
        return best.map { ($0.threadId, $0.index) }
    }

    private func addressBasedThreadId(_ msg: [String: Any]) -> Int64 {
        let address = msg["address"] as? String ?? msg["phoneNumber"] as? String ?? ""
        var hasher = Hasher()
        hasher.combine(address)
        return Int64(hasher.finalize() & 0x7FFFFFFFFFFFFFFF)
    }

    private func extractSender(from body: String) -> String {
        let patterns: [(String, (String) -> String)] = [
            ("\\[([^\\]]+)\\]", { $0 }),
            ("^([A-Za-z0-9]+):\\s", { $0 }),
            ("^(\\S+?)\\s+(?:Product|Order|Recall|Tus|Tu código|codigo)", { $0 }),
        ]
        for (pattern, extract) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []),
               let match = regex.firstMatch(in: body, options: [], range: NSRange(body.startIndex..., in: body)),
               let range = Range(match.range(at: 1), in: body) {
                let sender = String(body[range])
                _ = extract
                if sender.count >= 2 && sender.count <= 30 { return sender }
            }
        }
        let words = body.prefix(30).components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        if let first = words.first, first.count >= 2 { return first }
        return String(localized: "Unknown")
    }
}

private enum SMSParse {
    static func string(_ dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    static func int64(_ dict: [String: Any], keys: [String]) -> Int64? {
        for key in keys {
            if let value = dict[key], let parsed = int64Value(value) {
                return parsed
            }
        }
        return nil
    }

    static func int64Value(_ value: Any) -> Int64? {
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
            return Int64(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    static func bool(_ dict: [String: Any], keys: [String]) -> Bool? {
        for key in keys {
            guard let value = dict[key] else { continue }
            if let boolValue = value as? Bool { return boolValue }
            if let number = value as? NSNumber {
                let type = String(cString: number.objCType)
                if type == "c" || type == "B" { return number.boolValue }
                if let intValue = int64Value(number) { return intValue != 0 }
            }
            if let intValue = int64Value(value) { return intValue != 0 }
            if let text = value as? String {
                switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "true", "1", "yes": return true
                case "false", "0", "no": return false
                default: continue
                }
            }
        }
        return nil
    }

    static func date(_ dict: [String: Any], keys: [String]) -> Date? {
        for key in keys {
            guard let value = dict[key] else { continue }
            if let number = value as? NSNumber {
                let milliseconds = number.doubleValue
                guard milliseconds.isFinite else { continue }
                return Date(timeIntervalSince1970: milliseconds / 1000)
            }
            if let number = value as? Double {
                guard number.isFinite else { continue }
                return Date(timeIntervalSince1970: number / 1000)
            }
            if let number = int64Value(value) {
                return Date(timeIntervalSince1970: Double(number) / 1000)
            }
        }
        return nil
    }
}

#if !APFELBINDUNG_LOGIC_TESTS

// MARK: - Observable per-device SMS store

@MainActor
class SMSStore: ObservableObject {
    static let shared = SMSStore()

    private var dataStore = SMSDataStore()
    private var legacyDeviceId: String?
    private var loadedDeviceIds = Set<String>()
    private var loadingConversationsByDevice: [String: Bool] = [:]
    private var loadingMessagesByDevice: [String: Int64] = [:]
    private var saveTasks: [String: Task<Void, Never>] = [:]
    private var contactsObserver: UUID?
    private let cacheDir: URL
    private static let legacyCacheClaimKey = "smsLegacyCacheClaimed"

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        cacheDir = appSupport.appendingPathComponent("Apfelbindung", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        contactsObserver = ContactsService.shared.addObserver { [weak self] in
            _ = self?.applyContactNamesFromContacts()
        }
    }

    @discardableResult
    private func applyContactNamesFromContacts(deviceId: String? = nil) -> Bool {
        let changed = dataStore.applyContactNames(deviceId: deviceId) { number in
            ContactsService.shared.displayName(forPhoneNumber: number)
        }
        if changed {
            objectWillChange.send()
            let ids = deviceId.map { [$0] } ?? dataStore.deviceIds
            for id in ids {
                scheduleSave(deviceId: id)
            }
        }
        return changed
    }

    // MARK: Legacy API (active/display device; S12 refactors views to device-scoped accessors)

    var activeDeviceId: String? {
        legacyDeviceId ?? dataStore.deviceIds.first
    }

    var conversations: [SMSConversation] {
        guard let id = activeDeviceId else { return [] }
        return dataStore.conversations(for: id)
    }

    var messages: [Int64: [SMSMessage]] {
        guard let id = activeDeviceId else { return [:] }
        return dataStore.allMessages(for: id)
    }

    var isLoadingConversations: Bool {
        get { loadingConversationsByDevice[activeDeviceId ?? "_legacy"] ?? false }
        set {
            let key = activeDeviceId ?? "_legacy"
            loadingConversationsByDevice[key] = newValue
            objectWillChange.send()
        }
    }

    var isLoadingMessages: Int64? {
        get { loadingMessagesByDevice[activeDeviceId ?? "_legacy"] }
        set {
            let key = activeDeviceId ?? "_legacy"
            loadingMessagesByDevice[key] = newValue
            objectWillChange.send()
        }
    }

    // MARK: Device-scoped accessors

    func conversations(for deviceId: String) -> [SMSConversation] {
        dataStore.conversations(for: deviceId)
    }

    func messages(for deviceId: String) -> [Int64: [SMSMessage]] {
        dataStore.allMessages(for: deviceId)
    }

    func messages(for deviceId: String, threadId: Int64) -> [SMSMessage] {
        dataStore.messages(for: deviceId, threadId: threadId)
    }

    func isLoadingConversations(for deviceId: String) -> Bool {
        loadingConversationsByDevice[deviceId] ?? false
    }

    func setLoadingConversations(_ loading: Bool, for deviceId: String) {
        loadingConversationsByDevice[deviceId] = loading
        objectWillChange.send()
    }

    func isLoadingMessages(for deviceId: String) -> Int64? {
        loadingMessagesByDevice[deviceId]
    }

    func setLoadingMessages(_ threadId: Int64?, for deviceId: String) {
        loadingMessagesByDevice[deviceId] = threadId
        objectWillChange.send()
    }

    func attachment(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String
    ) -> SMSAttachment? {
        dataStore.attachment(deviceId: deviceId, threadId: threadId, messageId: messageId, attachmentId: attachmentId)
    }

    // MARK: Process incoming messages

    @discardableResult
    func processMessages(_ rawMessages: [Any], deviceId: String) -> SMSProcessResult {
        legacyDeviceId = deviceId
        let result = dataStore.processMessages(rawMessages, deviceId: deviceId)
        _ = applyContactNamesFromContacts(deviceId: deviceId)
        objectWillChange.send()
        scheduleSave(deviceId: deviceId)
        KLog.log("[SMS] Processed \(result.parsed) msgs, skipped \(result.skipped)")
        return result
    }

    @discardableResult
    func processMessages(_ rawMessages: [Any]) -> SMSProcessResult {
        processMessages(rawMessages, deviceId: legacyDeviceId ?? "default")
    }

    func addOutgoingMessage(
        deviceId: String,
        threadId: Int64,
        phoneNumber: String,
        body: String
    ) -> SMSMessage {
        legacyDeviceId = deviceId
        let message = dataStore.addOutgoingMessage(
            deviceId: deviceId,
            threadId: threadId,
            phoneNumber: phoneNumber,
            body: body
        )
        _ = applyContactNamesFromContacts(deviceId: deviceId)
        objectWillChange.send()
        scheduleSave(deviceId: deviceId)
        return message
    }

    func addSentMessage(threadId: Int64, phoneNumber: String, body: String) {
        let deviceId = activeDeviceId ?? DeviceManager.shared.devices.keys.sorted().first ?? "default"
        _ = addOutgoingMessage(deviceId: deviceId, threadId: threadId, phoneNumber: phoneNumber, body: body)
    }

    func retryableMessage(deviceId: String, messageID: Int64) -> SMSMessage? {
        dataStore.retryableMessage(deviceId: deviceId, messageID: messageID)
    }

    @discardableResult
    func markDeliverySending(deviceId: String, messageID: Int64) -> SMSMessage? {
        let result = dataStore.markDeliverySending(deviceId: deviceId, messageID: messageID)
        if result != nil {
            objectWillChange.send()
            scheduleSave(deviceId: deviceId)
        }
        return result
    }

    @discardableResult
    func markDeliveryUnconfirmed(deviceId: String, localID: String, reason: String = String(localized: "Phone did not confirm")) -> Bool {
        let result = dataStore.markDeliveryUnconfirmed(deviceId: deviceId, localID: localID, reason: reason)
        if result {
            objectWillChange.send()
            scheduleSave(deviceId: deviceId)
        }
        return result
    }

    @discardableResult
    func markDeliveryFailed(deviceId: String, localID: String, reason: String) -> Bool {
        let result = dataStore.markDeliveryFailed(deviceId: deviceId, localID: localID, reason: reason)
        if result {
            objectWillChange.send()
            scheduleSave(deviceId: deviceId)
        }
        return result
    }

    @discardableResult
    func discardMessage(deviceId: String, messageID: Int64) -> Bool {
        let result = dataStore.discardMessage(deviceId: deviceId, messageID: messageID)
        if result {
            objectWillChange.send()
            scheduleSave(deviceId: deviceId)
        }
        return result
    }

    @discardableResult
    func markThreadRead(deviceId: String, threadId: Int64) -> Bool {
        legacyDeviceId = deviceId
        let result = dataStore.markThreadRead(deviceId: deviceId, threadId: threadId)
        if result {
            objectWillChange.send()
            scheduleSave(deviceId: deviceId)
        }
        return result
    }

    @discardableResult
    func markThreadRead(threadId: Int64) -> Bool {
        guard let deviceId = activeDeviceId else { return false }
        return markThreadRead(deviceId: deviceId, threadId: threadId)
    }

    func handleDeviceDisconnect(deviceId: String) {
        _ = dataStore.handleDisconnect(deviceId: deviceId)
        loadingConversationsByDevice[deviceId] = false
        loadingMessagesByDevice.removeValue(forKey: deviceId)
        objectWillChange.send()
        saveTask(deviceId: deviceId)?.cancel()
        saveTasks.removeValue(forKey: deviceId)
        saveCacheNow(deviceId: deviceId)
    }

    // MARK: Attachments

    @discardableResult
    func setAttachmentDownloading(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String,
        transferId: String? = nil,
        resetProgress: Bool = true
    ) -> SMSAttachment? {
        let result = dataStore.setAttachmentDownloading(
            deviceId: deviceId,
            threadId: threadId,
            messageId: messageId,
            attachmentId: attachmentId,
            transferId: transferId,
            resetProgress: resetProgress
        )
        if result != nil {
            objectWillChange.send()
            scheduleSave(deviceId: deviceId)
        }
        return result
    }

    @discardableResult
    func setAttachmentTransferId(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String,
        transferId: String
    ) -> SMSAttachment? {
        let result = dataStore.setAttachmentTransferId(
            deviceId: deviceId,
            threadId: threadId,
            messageId: messageId,
            attachmentId: attachmentId,
            transferId: transferId
        )
        if result != nil { objectWillChange.send() }
        return result
    }

    @discardableResult
    func updateAttachmentProgress(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String,
        transferredBytes: Int64,
        expectedBytes: Int64
    ) -> SMSAttachment? {
        let result = dataStore.updateAttachmentProgress(
            deviceId: deviceId,
            threadId: threadId,
            messageId: messageId,
            attachmentId: attachmentId,
            transferredBytes: transferredBytes,
            expectedBytes: expectedBytes
        )
        if result != nil { objectWillChange.send() }
        return result
    }

    @discardableResult
    func markAttachmentDownloaded(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String,
        localPath: String,
        name: String? = nil
    ) -> SMSAttachment? {
        let result = dataStore.markAttachmentDownloaded(
            deviceId: deviceId,
            threadId: threadId,
            messageId: messageId,
            attachmentId: attachmentId,
            localPath: localPath,
            name: name
        )
        if result != nil {
            objectWillChange.send()
            scheduleSave(deviceId: deviceId)
        }
        return result
    }

    @discardableResult
    func markAttachmentFailed(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String,
        error: String
    ) -> SMSAttachment? {
        let result = dataStore.markAttachmentFailed(
            deviceId: deviceId,
            threadId: threadId,
            messageId: messageId,
            attachmentId: attachmentId,
            error: error
        )
        if result != nil {
            objectWillChange.send()
            scheduleSave(deviceId: deviceId)
        }
        return result
    }

    @discardableResult
    func markAttachmentCancelled(
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String
    ) -> SMSAttachment? {
        let result = dataStore.markAttachmentCancelled(
            deviceId: deviceId,
            threadId: threadId,
            messageId: messageId,
            attachmentId: attachmentId
        )
        if result != nil {
            objectWillChange.send()
            scheduleSave(deviceId: deviceId)
        }
        return result
    }

    // MARK: Auto-load from device

    func requestConversationsIfNeeded() {
        guard let device = DeviceManager.shared.devices.values
            .filter({ $0.connectionState == .paired })
            .sorted(by: { $0.name < $1.name })
            .first,
              let plugin = device.plugins["sms"] as? SMSPlugin else { return }
        plugin.requestConversations()
    }

    func requestConversationsIfNeeded(deviceId: String) {
        legacyDeviceId = deviceId
        guard conversations(for: deviceId).isEmpty, !isLoadingConversations(for: deviceId) else { return }
        guard let device = DeviceManager.shared.devices[deviceId],
              device.connectionState == .paired,
              let plugin = device.plugins["sms"] as? SMSPlugin else { return }
        plugin.requestConversations()
    }

    // MARK: Cache

    func loadCache(deviceId: String) {
        legacyDeviceId = deviceId
        guard !loadedDeviceIds.contains(deviceId) else { return }
        loadedDeviceIds.insert(deviceId)

        let deviceURL = cacheURL(for: deviceId)
        if let data = try? Data(contentsOf: deviceURL),
           let cache = SMSDataStore.decodeCache(data) {
            dataStore.setState(from: cache, for: deviceId)
            _ = applyContactNamesFromContacts(deviceId: deviceId)
            objectWillChange.send()
            KLog.log("[SMS] Loaded \(conversations(for: deviceId).count) conversations from cache for device")
            return
        }

        let legacyURL = cacheDir.appendingPathComponent("sms_cache.json")
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.legacyCacheClaimKey),
           let data = try? Data(contentsOf: legacyURL),
           let cache = SMSDataStore.decodeCache(data) {
            defaults.set(true, forKey: Self.legacyCacheClaimKey)
            dataStore.setState(from: cache, for: deviceId)
            _ = applyContactNamesFromContacts(deviceId: deviceId)
            objectWillChange.send()
            KLog.log("[SMS] Migrated legacy cache (\(conversations(for: deviceId).count) conversations)")
            saveCacheNow(deviceId: deviceId)
        }
    }

    func loadCache() {
        let deviceId = activeDeviceId ?? DeviceManager.shared.devices.keys.sorted().first ?? "default"
        loadCache(deviceId: deviceId)
    }

    private func cacheURL(for deviceId: String) -> URL {
        let safe = PayloadTransferValidation.safePathComponent(deviceId, fallback: "device")
        return cacheDir.appendingPathComponent("sms_cache_\(safe).json")
    }

    private func scheduleSave(deviceId: String) {
        saveTasks[deviceId]?.cancel()
        saveTasks[deviceId] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.saveCacheNow(deviceId: deviceId)
        }
    }

    private func saveTask(deviceId: String) -> Task<Void, Never>? {
        saveTasks[deviceId]
    }

    private func saveCacheNow(deviceId: String) {
        guard let data = dataStore.encodeCache(deviceId: deviceId) else { return }
        let url = cacheURL(for: deviceId)
        do {
            try data.write(to: url, options: .atomic)
            KLog.log("[SMS] Saved \(conversations(for: deviceId).count) conversations to cache")
        } catch {
            KLog.log("[SMS] Failed to save cache: \(error.localizedDescription)", level: .error)
        }
    }

    func reset() {
        saveTasks.values.forEach { $0.cancel() }
        saveTasks.removeAll()
        dataStore = SMSDataStore()
        loadedDeviceIds.removeAll()
        loadingConversationsByDevice.removeAll()
        loadingMessagesByDevice.removeAll()
        legacyDeviceId = nil
        objectWillChange.send()
        let legacyURL = cacheDir.appendingPathComponent("sms_cache.json")
        try? FileManager.default.removeItem(at: legacyURL)
    }
}

#endif
