import XCTest

final class SMSTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    private func millis(_ date: Date) -> Double {
        date.timeIntervalSince1970 * 1000
    }

    private func makeMessage(
        id: Int64,
        threadId: Int64,
        address: String,
        body: String,
        date: Date,
        type: Int = 1,
        read: Bool = true,
        attachments: [SMSAttachment] = []
    ) -> SMSMessage {
        SMSMessage(
            id: id,
            threadId: threadId,
            address: address,
            body: body,
            date: date,
            type: type,
            read: read,
            attachments: attachments
        )
    }

    // MARK: - Attachments

    func testAttachmentParsingKeyAliasesShapesAndFallbacks() {
        let snake = SMSAttachment.parseList([
            [
                "part_id": 12,
                "unique_identifier": "uniq-A",
                "mime_type": "image/jpeg",
                "name": "photo.jpg",
                "size": 2048
            ],
            [
                "partId": 13,
                "uniqueIdentifier": "uniq-B",
                "mimeType": "audio/ogg",
                "filename": "voice.ogg",
                "sizeBytes": 4096
            ],
            [
                "partid": 14,
                "unique_id": "uniq-C",
                "mime": "application/pdf",
                "file_name": "doc.pdf",
                "length": 99
            ]
        ], messageId: 42)
        XCTAssertEqual(snake.count, 3)
        XCTAssertEqual(snake[0].id, "uniq-A")
        XCTAssertEqual(snake[0].partId, 12)
        XCTAssertEqual(snake[0].mimeType, "image/jpeg")
        XCTAssertEqual(snake[0].name, "photo.jpg")
        XCTAssertEqual(snake[0].sizeBytes, 2048)
        XCTAssertEqual(snake[0].state, .remote)
        XCTAssertEqual(snake[1].id, "uniq-B")
        XCTAssertEqual(snake[1].name, "voice.ogg")
        XCTAssertEqual(snake[2].partId, 14)
        XCTAssertEqual(snake[2].uniqueIdentifier, "uniq-C")
        XCTAssertEqual(snake[2].name, "doc.pdf")

        let single = SMSAttachment.parseList([
            "part_id": 7,
            "mime_type": "image/png",
            "displayName": "screen.png"
        ], messageId: 9)
        XCTAssertEqual(single.count, 1)
        XCTAssertEqual(single[0].id, "7", "partId becomes the id when unique identifier is missing")
        XCTAssertEqual(single[0].displayName, "screen.png")
        XCTAssertEqual(single[0].state, .remote)

        let fallback = SMSAttachment.parseList([
            ["mime_type": "text/plain", "name": "note.txt"]
        ], messageId: 55)
        XCTAssertEqual(fallback.first?.id, "55-attachment-0")

        let invalid = SMSAttachment.parseList([
            [:],
            ["unknown": "value"],
            "not a dictionary",
            123,
            NSNull()
        ], messageId: 1)
        XCTAssertTrue(invalid.isEmpty)
        XCTAssertTrue(SMSAttachment.parseList(nil, messageId: 1).isEmpty)
        XCTAssertTrue(SMSAttachment.parseList("string", messageId: 1).isEmpty)
    }

    func testAttachmentStateTransitionsAndMerge() {
        var attachment = SMSAttachment(id: "att-1", name: "photo.jpg", sizeBytes: 1000)
        XCTAssertEqual(attachment.state, .remote)
        XCTAssertTrue(attachment.canRetry)
        XCTAssertFalse(attachment.updateProgress(downloadedBytes: 10, expectedBytes: 100))
        XCTAssertFalse(attachment.markDownloaded(localPath: "/tmp/a"))
        XCTAssertFalse(attachment.markFailed("nope"))
        XCTAssertFalse(attachment.markCancelled())

        XCTAssertTrue(attachment.beginDownload(transferId: "t1"))
        XCTAssertEqual(attachment.state, .downloading)
        XCTAssertEqual(attachment.transferId, "t1")
        XCTAssertEqual(attachment.progress, 0)
        XCTAssertEqual(attachment.downloadedBytes, 0)
        XCTAssertFalse(attachment.canRetry)

        XCTAssertTrue(attachment.updateProgress(downloadedBytes: 400, expectedBytes: 1000))
        XCTAssertEqual(attachment.downloadedBytes, 400)
        XCTAssertEqual(attachment.progress, 0.4, accuracy: 0.0001)
        XCTAssertTrue(attachment.updateProgress(downloadedBytes: 5000, expectedBytes: 1000))
        XCTAssertEqual(attachment.downloadedBytes, 1000)
        XCTAssertEqual(attachment.progress, 1, accuracy: 0.0001)
        XCTAssertTrue(attachment.updateProgress(downloadedBytes: -10, expectedBytes: 1000))
        XCTAssertEqual(attachment.downloadedBytes, 0)
        XCTAssertEqual(attachment.progress, 0, accuracy: 0.0001)

        XCTAssertTrue(attachment.markDownloaded(localPath: "/tmp/photo.jpg", name: "renamed.jpg"))
        XCTAssertEqual(attachment.state, .downloaded)
        XCTAssertEqual(attachment.localPath, "/tmp/photo.jpg")
        XCTAssertEqual(attachment.name, "renamed.jpg")
        XCTAssertEqual(attachment.progress, 1)
        XCTAssertNil(attachment.errorMessage)
        XCTAssertFalse(attachment.canRetry)
        XCTAssertFalse(attachment.beginDownload())

        var failed = SMSAttachment(id: "att-2", sizeBytes: 10)
        XCTAssertTrue(failed.beginDownload())
        XCTAssertTrue(failed.markFailed("network"))
        XCTAssertEqual(failed.state, .failed)
        XCTAssertEqual(failed.errorMessage, "network")
        XCTAssertTrue(failed.canRetry)
        XCTAssertTrue(failed.beginDownload())
        XCTAssertNil(failed.errorMessage)
        XCTAssertTrue(failed.markCancelled())
        XCTAssertEqual(failed.state, .cancelled)
        XCTAssertNil(failed.errorMessage)
        XCTAssertTrue(failed.canRetry)
        XCTAssertTrue(failed.beginDownload())
        XCTAssertFalse(failed.markCancelled() && failed.markDownloaded(localPath: "/tmp/x"))

        let existing = [
            SMSAttachment(id: "a", mimeType: "image/jpeg", name: nil, sizeBytes: 10, state: .downloaded, localPath: "/tmp/a", progress: 1)
        ]
        let incoming = [
            SMSAttachment(id: "a", partId: 4, mimeType: "image/jpeg", name: "filled.jpg", sizeBytes: 20),
            SMSAttachment(id: "b", mimeType: "image/png", name: "new.png", sizeBytes: 30)
        ]
        let merged = SMSAttachment.merge(existing: existing, incoming: incoming)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].state, .downloaded)
        XCTAssertEqual(merged[0].localPath, "/tmp/a")
        XCTAssertEqual(merged[0].progress, 1)
        XCTAssertEqual(merged[0].partId, 4)
        XCTAssertEqual(merged[0].name, "filled.jpg")
        XCTAssertEqual(merged[0].sizeBytes, 20)
        XCTAssertEqual(merged[1].id, "b")
        XCTAssertEqual(merged[1].state, .remote)
    }

    // MARK: - Messages and conversations

    func testMessageConversationAndAttachmentParsingAliases() {
        var store = SMSDataStore()
        let raw: [Any] = [
            [
                "thread_id": 7,
                "messageId": 100,
                "phoneNumber": "+34 600 000 001",
                "body": "First",
                "date": millis(baseDate),
                "type": 1,
                "read": "false",
                "contact_name": "Alice",
                "attachments": [
                    ["partId": 1, "uniqueIdentifier": "u1", "mimeType": "image/jpeg", "filename": "p.jpg", "sizeBytes": 500]
                ]
            ],
            [
                "threadId": 7,
                "_id": 101,
                "address": "+34 600 000 001",
                "body": "Second",
                "date": millis(baseDate.addingTimeInterval(60)),
                "type": 2,
                "read": true,
                "contact_name": "Alice"
            ],
            "not a dictionary",
            ["threadId": 0, "id": 5, "body": "skipped"]
        ]

        let result = store.processMessages(raw, deviceId: "device-a", now: baseDate)
        XCTAssertEqual(result.parsed, 2)
        XCTAssertEqual(result.skipped, 2)

        let messages = store.messages(for: "device-a", threadId: 7)
        XCTAssertEqual(messages.map(\.id), [100, 101])
        XCTAssertEqual(messages[0].address, "+34 600 000 001")
        XCTAssertEqual(messages[0].body, "First")
        XCTAssertFalse(messages[0].read)
        XCTAssertEqual(messages[0].attachments.count, 1)
        XCTAssertEqual(messages[0].attachments[0].id, "u1")
        XCTAssertEqual(messages[1].deliveryState, .sent)
        XCTAssertTrue(messages[1].isFromMe)

        let conversations = store.conversations(for: "device-a")
        XCTAssertEqual(conversations.count, 1)
        XCTAssertEqual(conversations[0].id, 7)
        XCTAssertEqual(conversations[0].name, "Alice")
        XCTAssertEqual(conversations[0].phoneNumber, "+34 600 000 001")
        XCTAssertEqual(conversations[0].lastMessage, "Second")
        XCTAssertEqual(conversations[0].unreadCount, 1)
        XCTAssertEqual(store.conversations(for: "device-a")[0].lastMessageDate, baseDate.addingTimeInterval(60))
        XCTAssertEqual(messages[0].date, baseDate)
    }

    func testConversationSenderFallbackFromBodyWhenAddressMissing() {
        var store = SMSDataStore()
        let _ = store.processMessages([
            [
                "threadId": 11,
                "id": 1,
                "address": "",
                "body": "[Bank] Your code is ready",
                "date": millis(baseDate),
                "type": 1,
                "read": false
            ]
        ], deviceId: "device-fallback", now: baseDate)
        let conversation = store.conversations(for: "device-fallback").first
        XCTAssertEqual(conversation?.name, "Bank")
    }

    // MARK: - Delivery state

    func testDeliveryStateTransitionsConfirmationAndDisconnect() {
        var store = SMSDataStore()
        let outgoingDate = baseDate
        let outgoing = store.addOutgoingMessage(
            deviceId: "device-a",
            threadId: 3,
            phoneNumber: "+34 600 000 002",
            body: "Hello",
            now: outgoingDate
        )
        XCTAssertEqual(outgoing.deliveryState, .sending)
        XCTAssertTrue(outgoing.isFromMe)
        XCTAssertNotNil(outgoing.localID)
        XCTAssertNil(store.retryableMessage(deviceId: "device-a", messageID: outgoing.id))
        XCTAssertFalse(SMSDeliveryPolicy.canRetry(.sending))

        XCTAssertTrue(store.markDeliveryUnconfirmed(deviceId: "device-a", localID: outgoing.localID ?? "", reason: "Phone did not confirm"))
        var message = store.retryableMessage(deviceId: "device-a", messageID: outgoing.id)
        XCTAssertEqual(message?.deliveryState, .unconfirmed)
        XCTAssertEqual(message?.deliveryError, "Phone did not confirm")
        XCTAssertEqual(SMSDeliveryPolicy.normalizeOnLoad(.sending), .unconfirmed)
        XCTAssertEqual(SMSDeliveryPolicy.normalizeOnLoad(.sent), .sent)

        message = store.markDeliverySending(deviceId: "device-a", messageID: outgoing.id)
        XCTAssertEqual(message?.deliveryState, .sending)
        XCTAssertNil(message?.deliveryError)
        XCTAssertTrue(store.markDeliveryFailed(deviceId: "device-a", localID: outgoing.localID ?? "", reason: "No service"))
        message = store.retryableMessage(deviceId: "device-a", messageID: outgoing.id)
        XCTAssertEqual(message?.deliveryState, .failed)
        XCTAssertEqual(message?.deliveryError, "No service")
        XCTAssertFalse(store.markDeliveryFailed(deviceId: "device-a", localID: outgoing.localID ?? "", reason: "again"))
        XCTAssertTrue(store.markDeliverySending(deviceId: "device-a", messageID: outgoing.id)?.deliveryState == .sending)
        XCTAssertTrue(store.markDeliveryFailed(deviceId: "device-a", localID: outgoing.localID ?? "", reason: ""))
        message = store.retryableMessage(deviceId: "device-a", messageID: outgoing.id)
        XCTAssertEqual(message?.deliveryState, .failed)
        XCTAssertEqual(message?.deliveryError, "Send failed")
        XCTAssertTrue(store.retryableMessage(deviceId: "device-a", messageID: outgoing.id)?.deliveryState == .failed)
        XCTAssertFalse(store.markDeliveryUnconfirmed(deviceId: "device-a", localID: "missing"))
        XCTAssertTrue(store.discardMessage(deviceId: "device-a", messageID: outgoing.id))
        XCTAssertFalse(store.discardMessage(deviceId: "device-a", messageID: outgoing.id))
        XCTAssertTrue(store.messages(for: "device-a", threadId: 3).isEmpty)
        XCTAssertTrue(store.conversations(for: "device-a").isEmpty)

        let optimistic = store.addOutgoingMessage(
            deviceId: "device-a",
            threadId: 4,
            phoneNumber: "+34 600 000 003",
            body: "Ping",
            now: baseDate
        )
        let confirmationDate = baseDate.addingTimeInterval(90)
        let result = store.processMessages([
            [
                "threadId": 4,
                "id": 500,
                "address": "34600000003",
                "body": "Ping",
                "date": millis(confirmationDate),
                "type": 2,
                "read": true
            ]
        ], deviceId: "device-a", now: confirmationDate)
        XCTAssertEqual(result.confirmedLocalIDs, [optimistic.localID ?? ""])
        let confirmed = store.messages(for: "device-a", threadId: 4)
        XCTAssertEqual(confirmed.count, 1)
        XCTAssertEqual(confirmed.first?.id, 500)
        XCTAssertEqual(confirmed.first?.deliveryState, .sent)
        XCTAssertNil(confirmed.first?.localID)

        let pending = store.addOutgoingMessage(
            deviceId: "device-a",
            threadId: 5,
            phoneNumber: "+34 600 000 004",
            body: "Will not match",
            now: baseDate
        )
        let mismatch = store.processMessages([
            [
                "threadId": 5,
                "id": 501,
                "address": "34600000004",
                "body": "Different body",
                "date": millis(baseDate.addingTimeInterval(10)),
                "type": 2
            ],
            [
                "threadId": 5,
                "id": 502,
                "address": "34600000004",
                "body": "Will not match",
                "date": millis(baseDate.addingTimeInterval(-301)),
                "type": 2
            ]
        ], deviceId: "device-a", now: baseDate)
        XCTAssertTrue(mismatch.confirmedLocalIDs.isEmpty)
        XCTAssertTrue(store.messages(for: "device-a", threadId: 5).contains { $0.id == pending.id })

        let unconfirmed = store.handleDisconnect(deviceId: "device-a")
        XCTAssertEqual(unconfirmed, [pending.localID ?? ""])
        XCTAssertEqual(store.messages(for: "device-a", threadId: 5).first { $0.id == pending.id }?.deliveryState, .unconfirmed)
        XCTAssertTrue(store.handleDisconnect(deviceId: "device-a").isEmpty)
    }

    func testLegacyCacheDecodeNormalizesInFlightWork() throws {
        let legacyJSON = """
        {
          "conversations": [
            {
              "id": 1,
              "name": "Legacy",
              "phoneNumber": "+34 600 000 010",
              "lastMessage": "old",
              "lastMessageDate": 700000000,
              "unreadCount": 99
            }
          ],
          "messages": [
            1,
            [
              {
                "id": 10,
                "threadId": 1,
                "address": "+34 600 000 010",
                "body": "old",
                "date": 700000000,
                "type": 1,
                "read": false,
                "deliveryState": "sending",
                "attachments": [
                  {"id": "a1", "state": "downloading", "progress": 0.3, "transferId": "t-stale"}
                ]
              }
            ]
          ]
        }
        """
        let cache = try XCTUnwrap(SMSDataStore.decodeCache(Data(legacyJSON.utf8)))
        XCTAssertNil(cache.readWatermarks)
        let state = SMSDeviceState(cache: cache)
        let message = try XCTUnwrap(state.messages[1]?.first)
        XCTAssertEqual(message.deliveryState, .unconfirmed)
        XCTAssertNotNil(message.deliveryError)
        let attachment = try XCTUnwrap(message.attachments.first)
        XCTAssertEqual(attachment.state, .failed)
        XCTAssertNotNil(attachment.errorMessage)
        XCTAssertNil(attachment.transferId)
        XCTAssertEqual(state.conversations.first?.unreadCount, 1)

        let bare = try XCTUnwrap(SMSDataStore.decodeCache(Data("{}".utf8)))
        XCTAssertTrue(bare.conversations.isEmpty)
        XCTAssertTrue(bare.messages.isEmpty)
        XCTAssertNil(bare.readWatermarks)
        XCTAssertNil(SMSDataStore.decodeCache(Data("not json".utf8)))
    }

    func testPerDeviceIsolationReadWatermarksAndCacheRoundTrip() throws {
        var store = SMSDataStore()
        let _ = store.processMessages([
            [
                "threadId": 1,
                "id": 100,
                "address": "+34 600 000 020",
                "body": "From A",
                "date": millis(baseDate),
                "type": 1,
                "read": false
            ]
        ], deviceId: "device-a", now: baseDate)
        let _ = store.processMessages([
            [
                "threadId": 1,
                "id": 200,
                "address": "+34 600 000 020",
                "body": "From B",
                "date": millis(baseDate),
                "type": 1,
                "read": false
            ]
        ], deviceId: "device-b", now: baseDate)

        XCTAssertEqual(store.messages(for: "device-a", threadId: 1).first?.body, "From A")
        XCTAssertEqual(store.messages(for: "device-b", threadId: 1).first?.body, "From B")

        let readAt = baseDate.addingTimeInterval(120)
        XCTAssertTrue(store.markThreadRead(deviceId: "device-a", threadId: 1, now: readAt))
        XCTAssertTrue(store.messages(for: "device-a", threadId: 1).allSatisfy(\.read))
        XCTAssertEqual(store.conversations(for: "device-a").first?.unreadCount, 0)
        XCTAssertEqual(store.conversations(for: "device-b").first?.unreadCount, 1)
        XCTAssertEqual(store.stateSnapshot(for: "device-a")?.watermark(for: 1), readAt.timeIntervalSince1970)

        // Older incoming message is read because it falls under the persisted watermark.
        let _ = store.processMessages([
            [
                "threadId": 1,
                "id": 101,
                "address": "+34 600 000 020",
                "body": "Old unread",
                "date": millis(baseDate.addingTimeInterval(30)),
                "type": 1,
                "read": false
            ]
        ], deviceId: "device-a", now: baseDate)
        XCTAssertEqual(store.messages(for: "device-a", threadId: 1).first { $0.id == 101 }?.read, true)
        XCTAssertEqual(store.conversations(for: "device-a").first?.unreadCount, 0)

        // Newer incoming message stays unread.
        let _ = store.processMessages([
            [
                "threadId": 1,
                "id": 102,
                "address": "+34 600 000 020",
                "body": "New unread",
                "date": millis(readAt.addingTimeInterval(10)),
                "type": 1,
                "read": false
            ]
        ], deviceId: "device-a", now: readAt)
        XCTAssertEqual(store.messages(for: "device-a", threadId: 1).first { $0.id == 102 }?.read, false)
        XCTAssertEqual(store.conversations(for: "device-a").first?.unreadCount, 1)
        XCTAssertEqual(store.conversations(for: "device-b").first?.unreadCount, 1)

        let dataA = try XCTUnwrap(store.encodeCache(deviceId: "device-a"))
        let dataB = try XCTUnwrap(store.encodeCache(deviceId: "device-b"))
        let decodedA = try XCTUnwrap(SMSDataStore.decodeCache(dataA))
        let decodedB = try XCTUnwrap(SMSDataStore.decodeCache(dataB))
        XCTAssertEqual(decodedA.readWatermarks?["1"], readAt.timeIntervalSince1970)
        XCTAssertEqual(decodedA.messages[1]?.map(\.id), [100, 101, 102])
        XCTAssertEqual(decodedB.messages[1]?.map(\.id), [200])
        XCTAssertNil(store.encodeCache(deviceId: "unknown"))

        // Contact-name application and disconnect stay scoped to one device.
        var namesStore = store
        let changed = namesStore.applyContactNames(deviceId: "device-a") { number in
            number.contains("000 020") ? "Alice" : nil
        }
        XCTAssertTrue(changed)
        XCTAssertEqual(namesStore.conversations(for: "device-a").first?.name, "Alice")
        XCTAssertNotEqual(namesStore.conversations(for: "device-b").first?.name, "Alice")
        let reverted = namesStore.applyContactNames(deviceId: "device-a") { _ in nil }
        XCTAssertTrue(reverted)
        XCTAssertEqual(namesStore.conversations(for: "device-a").first?.name, "+34 600 000 020")
        XCTAssertNil(namesStore.conversations(for: "device-a").first?.contactMatchedName)
    }

    func testAttachmentStoreDownloadLifecycleAndPersistentCache() throws {
        var store = SMSDataStore()
        let _ = store.processMessages([
            [
                "threadId": 8,
                "id": 800,
                "address": "+34 600 000 030",
                "body": "MMS",
                "date": millis(baseDate),
                "type": 1,
                "read": false,
                "attachments": [
                    ["part_id": 5, "unique_identifier": "att-5", "mime_type": "image/jpeg", "name": "image.jpg", "size": 1000]
                ]
            ]
        ], deviceId: "device-a", now: baseDate)

        XCTAssertEqual(store.attachment(deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "att-5")?.state, .remote)
        let downloading = store.setAttachmentDownloading(
            deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "att-5", transferId: "t-1"
        )
        XCTAssertEqual(downloading?.state, .downloading)
        XCTAssertEqual(downloading?.transferId, "t-1")

        let progress = store.updateAttachmentProgress(
            deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "att-5",
            transferredBytes: 500, expectedBytes: 1000
        )
        XCTAssertEqual(progress?.progress ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(progress?.downloadedBytes, 500)

        let interrupted = store.handleDisconnect(deviceId: "device-a")
        XCTAssertTrue(interrupted.isEmpty)
        let failed = store.attachment(deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "att-5")
        XCTAssertEqual(failed?.state, .failed)
        XCTAssertNil(failed?.transferId)
        XCTAssertNotNil(failed?.errorMessage)

        XCTAssertEqual(
            store.setAttachmentDownloading(deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "att-5", resetProgress: true)?.state,
            .downloading
        )
        XCTAssertEqual(
            store.markAttachmentFailed(deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "att-5", error: "expired")?.state,
            .failed
        )
        XCTAssertEqual(
            store.setAttachmentDownloading(deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "att-5")?.state,
            .downloading
        )
        XCTAssertEqual(
            store.markAttachmentCancelled(deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "att-5")?.state,
            .cancelled
        )
        XCTAssertEqual(
            store.setAttachmentDownloading(deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "att-5", transferId: "t-2")?.state,
            .downloading
        )
        let downloaded = store.markAttachmentDownloaded(
            deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "att-5",
            localPath: "/tmp/image.jpg", name: "saved.jpg"
        )
        XCTAssertEqual(downloaded?.state, .downloaded)
        XCTAssertEqual(downloaded?.progress, 1)
        XCTAssertEqual(downloaded?.localPath, "/tmp/image.jpg")
        XCTAssertEqual(downloaded?.name, "saved.jpg")
        XCTAssertNil(store.setAttachmentDownloading(deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "att-5"))
        XCTAssertNil(store.markAttachmentFailed(deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "missing", error: "x"))
        XCTAssertNil(store.updateAttachmentProgress(deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "missing", transferredBytes: 1, expectedBytes: 2))
        XCTAssertNil(store.setAttachmentTransferId(deviceId: "device-a", threadId: 8, messageId: 800, attachmentId: "att-5", transferId: "late"))

        let cacheData = try XCTUnwrap(store.encodeCache(deviceId: "device-a"))
        let cache = try XCTUnwrap(SMSDataStore.decodeCache(cacheData))
        let restored = SMSDeviceState(cache: cache)
        let restoredAttachment = restored.messages[8]?.first { $0.id == 800 }?.attachments.first
        XCTAssertEqual(restoredAttachment?.state, .downloaded)
        XCTAssertEqual(restoredAttachment?.localPath, "/tmp/image.jpg")
        XCTAssertEqual(restoredAttachment?.name, "saved.jpg")
        XCTAssertEqual(restoredAttachment?.progress, 1)
    }

    func testAttachmentRequestMatcherRejectsAmbiguousAndMismatchedMetadata() {
        let pending = [
            SMSPendingAttachmentMatch(index: 0, threadId: 1, messageId: 10, attachmentId: "a", partId: 100, uniqueIdentifier: "a.jpg", createdAt: baseDate, attachmentNames: ["a.jpg", "a"]),
            SMSPendingAttachmentMatch(index: 1, threadId: 1, messageId: 11, attachmentId: "b", partId: 101, uniqueIdentifier: "b.jpg", createdAt: baseDate.addingTimeInterval(1), attachmentNames: ["b.jpg", "b"]),
            SMSPendingAttachmentMatch(index: 2, threadId: 2, messageId: 12, attachmentId: "c", partId: 102, uniqueIdentifier: "c.jpg", createdAt: baseDate.addingTimeInterval(2), attachmentNames: ["c.jpg", "c"])
        ]
        XCTAssertEqual(
            SMSAttachmentRequestMatcher.match(pending: pending, partId: 100, uniqueIdentifier: "a.jpg", threadId: 1, filename: "a.jpg"),
            0
        )
        XCTAssertEqual(
            SMSAttachmentRequestMatcher.match(pending: pending, partId: 101, uniqueIdentifier: nil, threadId: nil, filename: nil),
            1
        )
        XCTAssertEqual(
            SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: "c.jpg", threadId: nil, filename: nil),
            2
        )
        XCTAssertEqual(
            SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: nil, threadId: 2, filename: nil),
            2
        )
        XCTAssertEqual(
            SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: nil, threadId: 1, filename: "b.jpg"),
            1
        )
        XCTAssertNil(
            SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: nil, threadId: 1, filename: nil),
            "Ambiguous thread match must not pick the oldest request"
        )
        XCTAssertNil(
            SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: nil, threadId: nil, filename: nil),
            "Missing metadata with multiple pending requests is ambiguous"
        )
        XCTAssertNil(
            SMSAttachmentRequestMatcher.match(pending: pending, partId: 999, uniqueIdentifier: nil, threadId: nil, filename: nil),
            "Mismatched part id must not fall back"
        )
        XCTAssertNil(
            SMSAttachmentRequestMatcher.match(pending: pending, partId: 100, uniqueIdentifier: "b.jpg", threadId: nil, filename: "a.jpg"),
            "Conflicting identifiers must be rejected"
        )
        XCTAssertNil(
            SMSAttachmentRequestMatcher.match(pending: pending, partId: 100, uniqueIdentifier: nil, threadId: 2, filename: nil),
            "Conflicting thread id must be rejected"
        )
        XCTAssertNil(
            SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: nil, threadId: 1, filename: "unknown.jpg")
        )
        XCTAssertEqual(
            SMSAttachmentRequestMatcher.match(pending: pending, partId: nil, uniqueIdentifier: nil, threadId: nil, filename: "a.jpg"),
            0
        )
        XCTAssertEqual(
            SMSAttachmentRequestMatcher.match(pending: [pending[0]], partId: nil, uniqueIdentifier: nil, threadId: nil, filename: nil),
            0,
            "Legacy packet without metadata may match only a single pending request"
        )
        XCTAssertNil(
            SMSAttachmentRequestMatcher.match(pending: [], partId: 1, uniqueIdentifier: nil, threadId: nil, filename: "a.jpg")
        )
    }
}
