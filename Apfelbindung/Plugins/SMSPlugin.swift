import Foundation

@MainActor
class SMSPlugin: PluginProtocol {
    let device: Device

    private struct PendingAttachmentRequest {
        let token: UUID
        let threadId: Int64
        let messageId: Int64
        let attachmentId: String
        let partId: Int64
        let uniqueIdentifier: String
        let createdAt: Date
    }

    private var pendingAttachmentRequests: [PendingAttachmentRequest] = []
    private var conversationRequestToken: UUID?
    private var conversationTimeoutTask: Task<Void, Never>?
    private var messagesRequestToken: UUID?
    private var messagesTimeoutTask: Task<Void, Never>?
    private var confirmationTimeoutTasks: [String: Task<Void, Never>] = [:]
    private var attachmentTimeoutTasks: [UUID: Task<Void, Never>] = [:]

    private let confirmationTimeoutSeconds: TimeInterval = 30
    private let attachmentRequestTimeoutSeconds: TimeInterval = 20

    init(device: Device) {
        self.device = device
    }

    func canHandle(type: String) -> Bool {
        type == "kdeconnect.sms.messages" || type == "kdeconnect.sms.attachment_file"
    }

    func handle(packet: NetworkPacket) {
        switch packet.type {
        case "kdeconnect.sms.messages":
            handleMessages(packet)
        case "kdeconnect.sms.attachment_file":
            handleAttachmentFile(packet)
        default:
            break
        }
    }

    // MARK: - Messages

    private func handleMessages(_ packet: NetworkPacket) {
        guard let rawMessages = packet.body["messages"]?.value as? [Any] else {
            KLog.log("[SMS] No messages array in packet")
            return
        }
        let result = SMSStore.shared.processMessages(rawMessages, deviceId: device.id)
        for localID in result.confirmedLocalIDs {
            confirmationTimeoutTasks.removeValue(forKey: localID)?.cancel()
        }
        if SMSStore.shared.isLoadingConversations(for: device.id) {
            conversationRequestToken = nil
            conversationTimeoutTask?.cancel()
            conversationTimeoutTask = nil
            SMSStore.shared.setLoadingConversations(false, for: device.id)
        }
        if SMSStore.shared.isLoadingMessages(for: device.id) != nil {
            messagesRequestToken = nil
            messagesTimeoutTask?.cancel()
            messagesTimeoutTask = nil
            SMSStore.shared.setLoadingMessages(nil, for: device.id)
        }
    }

    func requestConversations() {
        SMSStore.shared.setLoadingConversations(true, for: device.id)
        let token = UUID()
        conversationRequestToken = token
        conversationTimeoutTask?.cancel()
        let packet = NetworkPacket(type: "kdeconnect.sms.request_conversations", body: [:])
        device.send(packet)
        KLog.log("[SMS] Requested conversations")
        conversationTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled, let self, self.conversationRequestToken == token else { return }
            self.conversationRequestToken = nil
            SMSStore.shared.setLoadingConversations(false, for: self.device.id)
            KLog.log("[SMS] Conversations request timed out")
        }
    }

    func requestConversation(threadId: Int64) {
        SMSStore.shared.setLoadingMessages(threadId, for: device.id)
        let token = UUID()
        messagesRequestToken = token
        messagesTimeoutTask?.cancel()
        let packet = NetworkPacket(type: "kdeconnect.sms.request_conversation", body: [
            "threadID": AnyCodable(threadId),
            "rangeStartTimestamp": AnyCodable(Int64(0)),
            "numberToRequest": AnyCodable(Int64(50))
        ])
        device.send(packet)
        KLog.log("[SMS] Requested conversation \(threadId)")
        messagesTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled, let self, self.messagesRequestToken == token else { return }
            self.messagesRequestToken = nil
            if SMSStore.shared.isLoadingMessages(for: self.device.id) == threadId {
                SMSStore.shared.setLoadingMessages(nil, for: self.device.id)
                KLog.log("[SMS] Conversation request timed out")
            }
        }
    }

    func sendSMS(threadId: Int64, phoneNumber: String, body: String) {
        let message = SMSStore.shared.addOutgoingMessage(
            deviceId: device.id,
            threadId: threadId,
            phoneNumber: phoneNumber,
            body: body
        )
        guard let localID = message.localID else { return }
        guard device.connectionState == .paired, device.kdeConn != nil else {
            SMSStore.shared.markDeliveryFailed(deviceId: device.id, localID: localID, reason: String(localized: "Not connected"))
            return
        }
        sendSMSRequest(threadId: threadId, phoneNumber: phoneNumber, body: body)
        scheduleConfirmationTimeout(localID: localID)
        KLog.log("[SMS] Sent SMS request (thread \(threadId), \(body.utf8.count) bytes)")
    }

    func retrySMS(messageID: Int64) {
        guard let updated = SMSStore.shared.markDeliverySending(deviceId: device.id, messageID: messageID),
              let localID = updated.localID else { return }
        guard device.connectionState == .paired, device.kdeConn != nil else {
            SMSStore.shared.markDeliveryFailed(deviceId: device.id, localID: localID, reason: String(localized: "Not connected"))
            return
        }
        sendSMSRequest(threadId: updated.threadId, phoneNumber: updated.address, body: updated.body)
        scheduleConfirmationTimeout(localID: localID)
        KLog.log("[SMS] Retried SMS request (thread \(updated.threadId), \(updated.body.utf8.count) bytes)")
    }

    func discardSMS(messageID: Int64) {
        if let message = SMSStore.shared.retryableMessage(deviceId: device.id, messageID: messageID),
           let localID = message.localID {
            confirmationTimeoutTasks.removeValue(forKey: localID)?.cancel()
        }
        _ = SMSStore.shared.discardMessage(deviceId: device.id, messageID: messageID)
    }

    func markThreadRead(threadId: Int64) {
        _ = SMSStore.shared.markThreadRead(deviceId: device.id, threadId: threadId)
    }

    private func sendSMSRequest(threadId: Int64, phoneNumber: String, body: String) {
        let packet = NetworkPacket(type: "kdeconnect.sms.request", body: [
            "version": AnyCodable(2),
            "addresses": AnyCodable([["address": phoneNumber]]),
            "messageBody": AnyCodable(body)
        ])
        device.send(packet)
    }

    private func scheduleConfirmationTimeout(localID: String) {
        confirmationTimeoutTasks[localID]?.cancel()
        let timeoutNanoseconds = UInt64(confirmationTimeoutSeconds * 1_000_000_000)
        confirmationTimeoutTasks[localID] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNanoseconds)
            guard !Task.isCancelled, let self else { return }
            let changed = SMSStore.shared.markDeliveryUnconfirmed(
                deviceId: self.device.id,
                localID: localID,
                reason: String(localized: "Phone did not confirm")
            )
            self.confirmationTimeoutTasks.removeValue(forKey: localID)
            if changed { KLog.log("[SMS] SMS delivery unconfirmed after timeout") }
        }
    }

    // MARK: - Attachments

    func requestAttachment(threadId: Int64, messageId: Int64, attachmentId: String) {
        guard let existing = SMSStore.shared.attachment(
            deviceId: device.id,
            threadId: threadId,
            messageId: messageId,
            attachmentId: attachmentId
        ) else { return }
        if existing.state == .downloading || existing.state == .downloaded { return }

        guard let partId = existing.partId,
              let uniqueIdentifier = existing.uniqueIdentifier,
              !uniqueIdentifier.isEmpty else {
            if SMSStore.shared.setAttachmentDownloading(
                deviceId: device.id,
                threadId: threadId,
                messageId: messageId,
                attachmentId: attachmentId
            ) != nil {
                _ = SMSStore.shared.markAttachmentFailed(
                    deviceId: device.id,
                    threadId: threadId,
                    messageId: messageId,
                    attachmentId: attachmentId,
                    error: String(localized: "Attachment cannot be requested")
                )
            }
            return
        }

        guard SMSStore.shared.setAttachmentDownloading(
            deviceId: device.id,
            threadId: threadId,
            messageId: messageId,
            attachmentId: attachmentId
        ) != nil else { return }

        guard device.connectionState == .paired, device.kdeConn != nil else {
            _ = SMSStore.shared.markAttachmentFailed(
                deviceId: device.id,
                threadId: threadId,
                messageId: messageId,
                attachmentId: attachmentId,
                error: String(localized: "Not connected")
            )
            return
        }

        cancelPendingAttachmentRequests(messageId: messageId, attachmentId: attachmentId)
        let token = UUID()
        let pending = PendingAttachmentRequest(
            token: token,
            threadId: threadId,
            messageId: messageId,
            attachmentId: attachmentId,
            partId: partId,
            uniqueIdentifier: uniqueIdentifier,
            createdAt: Date()
        )
        pendingAttachmentRequests.append(pending)
        let packet = NetworkPacket(type: "kdeconnect.sms.request_attachment", body: [
            "part_id": AnyCodable(partId),
            "unique_identifier": AnyCodable(uniqueIdentifier)
        ])
        device.send(packet)
        KLog.log("[SMS] Requested attachment part \(partId)")

        let timeoutNanoseconds = UInt64(attachmentRequestTimeoutSeconds * 1_000_000_000)
        attachmentTimeoutTasks[token] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNanoseconds)
            guard !Task.isCancelled, let self else { return }
            guard let index = self.pendingAttachmentRequests.firstIndex(where: { $0.token == token }) else { return }
            let pending = self.pendingAttachmentRequests.remove(at: index)
            self.attachmentTimeoutTasks.removeValue(forKey: token)
            if SMSStore.shared.markAttachmentFailed(
                deviceId: self.device.id,
                threadId: pending.threadId,
                messageId: pending.messageId,
                attachmentId: pending.attachmentId,
                error: String(localized: "Phone did not respond")
            ) != nil {
                KLog.log("[SMS] Attachment request timed out")
            }
        }
    }

    func retryAttachment(threadId: Int64, messageId: Int64, attachmentId: String) {
        requestAttachment(threadId: threadId, messageId: messageId, attachmentId: attachmentId)
    }

    func cancelAttachmentDownload(threadId: Int64, messageId: Int64, attachmentId: String) {
        guard let attachment = SMSStore.shared.attachment(
            deviceId: device.id,
            threadId: threadId,
            messageId: messageId,
            attachmentId: attachmentId
        ) else { return }
        if let transferId = attachment.transferId {
            TransferManager.shared.cancelTransfer(id: transferId)
        }
        cancelPendingAttachmentRequests(messageId: messageId, attachmentId: attachmentId)
        _ = SMSStore.shared.markAttachmentCancelled(
            deviceId: device.id,
            threadId: threadId,
            messageId: messageId,
            attachmentId: attachmentId
        )
    }

    private func cancelPendingAttachmentRequests(messageId: Int64, attachmentId: String) {
        let matching = pendingAttachmentRequests.filter { $0.messageId == messageId && $0.attachmentId == attachmentId }
        for pending in matching {
            attachmentTimeoutTasks.removeValue(forKey: pending.token)?.cancel()
        }
        pendingAttachmentRequests.removeAll { $0.messageId == messageId && $0.attachmentId == attachmentId }
    }

    private func handleAttachmentFile(_ packet: NetworkPacket) {
        guard let filename = (packet.body["filename"]?.value as? String)
                ?? (packet.body["name"]?.value as? String),
              !filename.isEmpty else {
            KLog.log("[SMS] attachment_file without filename")
            return
        }
        guard let pendingIndex = matchPendingAttachmentRequest(packet: packet, filename: filename) else {
            KLog.log("[SMS] attachment_file with no pending request")
            return
        }
        let pending = pendingAttachmentRequests.remove(at: pendingIndex)
        attachmentTimeoutTasks.removeValue(forKey: pending.token)?.cancel()

        guard let attachment = SMSStore.shared.attachment(
            deviceId: device.id,
            threadId: pending.threadId,
            messageId: pending.messageId,
            attachmentId: pending.attachmentId
        ) else { return }
        if attachment.state == .downloaded { return }
        _ = SMSStore.shared.setAttachmentDownloading(
            deviceId: device.id,
            threadId: pending.threadId,
            messageId: pending.messageId,
            attachmentId: pending.attachmentId,
            resetProgress: true
        )

        let deviceId = device.id
        let threadId = pending.threadId
        let messageId = pending.messageId
        let attachmentId = pending.attachmentId
        let port = PayloadTransferValidation.parsePort(packet.payloadTransferInfo?["port"]?.value)
        let host = device.kdeConn?.host
        let destinationDirectory = attachmentsDirectory()
        let transferId = TransferManager.shared.receiveFile(
            device: device,
            peerHost: host,
            port: port,
            filename: filename,
            expectedSize: packet.payloadSize,
            destinationDirectory: destinationDirectory,
            purpose: .smsAttachment,
            completion: { record in
                SMSPlugin.applyAttachmentTransferResult(
                    record,
                    deviceId: deviceId,
                    threadId: threadId,
                    messageId: messageId,
                    attachmentId: attachmentId
                )
            },
            progress: { record in
                _ = SMSStore.shared.updateAttachmentProgress(
                    deviceId: deviceId,
                    threadId: threadId,
                    messageId: messageId,
                    attachmentId: attachmentId,
                    transferredBytes: record.transferredBytes,
                    expectedBytes: record.expectedBytes
                )
            }
        )
        if let current = TransferManager.shared.record(id: transferId),
           current.state == .queued || current.state == .active {
            _ = SMSStore.shared.setAttachmentTransferId(
                deviceId: deviceId,
                threadId: threadId,
                messageId: messageId,
                attachmentId: attachmentId,
                transferId: transferId
            )
        }
        KLog.log("[SMS] Attachment transfer started (message \(messageId), part \(pending.partId))")
    }

    private static func applyAttachmentTransferResult(
        _ record: PayloadTransferRecord,
        deviceId: String,
        threadId: Int64,
        messageId: Int64,
        attachmentId: String
    ) {
        switch record.state {
        case .completed:
            guard let path = record.localURL?.path, !path.isEmpty else {
                _ = SMSStore.shared.markAttachmentFailed(
                    deviceId: deviceId,
                    threadId: threadId,
                    messageId: messageId,
                    attachmentId: attachmentId,
                    error: String(localized: "Download failed")
                )
                return
            }
            _ = SMSStore.shared.markAttachmentDownloaded(
                deviceId: deviceId,
                threadId: threadId,
                messageId: messageId,
                attachmentId: attachmentId,
                localPath: path,
                name: record.filename
            )
        case .failed:
            _ = SMSStore.shared.markAttachmentFailed(
                deviceId: deviceId,
                threadId: threadId,
                messageId: messageId,
                attachmentId: attachmentId,
                error: record.errorMessage ?? String(localized: "Download failed")
            )
        case .cancelled:
            _ = SMSStore.shared.markAttachmentCancelled(
                deviceId: deviceId,
                threadId: threadId,
                messageId: messageId,
                attachmentId: attachmentId
            )
        default:
            break
        }
    }

    private func matchPendingAttachmentRequest(packet: NetworkPacket, filename: String) -> Int? {
        let body = packet.body
        let partId = int64Value(body["part_id"]?.value)
            ?? int64Value(body["partId"]?.value)
            ?? int64Value(body["partID"]?.value)
        let uniqueIdentifier = stringValue(body["unique_identifier"]?.value)
            ?? stringValue(body["uniqueIdentifier"]?.value)
        let threadId = int64Value(body["thread_id"]?.value)
            ?? int64Value(body["threadId"]?.value)
            ?? int64Value(body["threadID"]?.value)

        if let partId, let uniqueIdentifier,
           let index = pendingAttachmentRequests.firstIndex(where: {
               $0.partId == partId && $0.uniqueIdentifier == uniqueIdentifier
           }) {
            return index
        }
        if let partId, let index = pendingAttachmentRequests.firstIndex(where: { $0.partId == partId }) {
            return index
        }
        if let uniqueIdentifier, let index = pendingAttachmentRequests.firstIndex(where: { $0.uniqueIdentifier == uniqueIdentifier }) {
            return index
        }
        if let threadId {
            let candidates = pendingAttachmentRequests.enumerated()
                .filter { $0.element.threadId == threadId }
                .sorted { $0.element.createdAt < $1.element.createdAt }
            if let first = candidates.first { return first.offset }
        }
        if let index = pendingAttachmentRequests.firstIndex(where: { pending in
            guard let attachment = SMSStore.shared.attachment(
                deviceId: device.id,
                threadId: pending.threadId,
                messageId: pending.messageId,
                attachmentId: pending.attachmentId
            ) else { return false }
            return filename == attachment.name || filename == attachment.uniqueIdentifier || filename == attachment.displayName
        }) {
            return index
        }
        return pendingAttachmentRequests.enumerated()
            .sorted { $0.element.createdAt < $1.element.createdAt }
            .first?.offset
    }

    private func int64Value(_ value: Any?) -> Int64? {
        guard let value else { return nil }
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
        if let number = value as? Double, number.isFinite, number == number.rounded() { return Int64(exactly: number) }
        if let text = value as? String { return Int64(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private func stringValue(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func attachmentsDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let safeDevice = PayloadTransferValidation.safePathComponent(device.id, fallback: "device")
        let directory = appSupport
            .appendingPathComponent("Apfelbindung", isDirectory: true)
            .appendingPathComponent("Attachments", isDirectory: true)
            .appendingPathComponent(safeDevice, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    // MARK: - Lifecycle

    private func teardown() {
        conversationRequestToken = nil
        conversationTimeoutTask?.cancel()
        conversationTimeoutTask = nil
        messagesRequestToken = nil
        messagesTimeoutTask?.cancel()
        messagesTimeoutTask = nil
        for task in confirmationTimeoutTasks.values { task.cancel() }
        confirmationTimeoutTasks.removeAll()
        for (_, task) in attachmentTimeoutTasks { task.cancel() }
        attachmentTimeoutTasks.removeAll()
        pendingAttachmentRequests.removeAll()
        TransferManager.shared.cancelTransfers(forDevice: device.id, purpose: .smsAttachment)
        SMSStore.shared.handleDeviceDisconnect(deviceId: device.id)
    }

    func stop() {
        teardown()
    }

    func onDisconnect() {
        teardown()
    }

    func resetOnDisconnect() {
        teardown()
    }

    func onDeviceReady() {
        SMSStore.shared.loadCache(deviceId: device.id)
        SMSStore.shared.requestConversationsIfNeeded(deviceId: device.id)
    }
}
