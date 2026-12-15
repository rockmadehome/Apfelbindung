import XCTest

@MainActor
final class OutgoingNotificationTests: XCTestCase {
    func testSendNotificationsPolicyMatrix() {
        XCTAssertEqual(SendNotificationsDefaults.defaultEnabled, false)
        XCTAssertEqual(SendNotificationsDefaults.experimental, true)
        XCTAssertEqual(SendNotificationsProtocol.notificationType, "kdeconnect.notification")
        XCTAssertEqual(SendNotificationsProtocol.outgoingTypes, ["kdeconnect.notification"])

        XCTAssertEqual(
            SendNotificationsPolicy.decision(isPaired: true, isPluginEnabled: true, isExperimentalEnabled: true, source: .incomingRemoteEcho),
            .rejectIncomingEcho
        )
        XCTAssertEqual(
            SendNotificationsPolicy.decision(isPaired: false, isPluginEnabled: true, isExperimentalEnabled: true, source: .testNotification),
            .rejectUnpaired
        )
        XCTAssertEqual(
            SendNotificationsPolicy.decision(isPaired: true, isPluginEnabled: false, isExperimentalEnabled: true, source: .testNotification),
            .rejectDisabled
        )
        XCTAssertEqual(
            SendNotificationsPolicy.decision(isPaired: true, isPluginEnabled: true, isExperimentalEnabled: false, source: .localAPI),
            .rejectDisabled
        )
        XCTAssertEqual(
            SendNotificationsPolicy.decision(isPaired: true, isPluginEnabled: true, isExperimentalEnabled: true, source: .testNotification),
            .allow
        )
        XCTAssertEqual(
            SendNotificationsPolicy.decision(isPaired: true, isPluginEnabled: true, isExperimentalEnabled: true, source: .localAPI),
            .allow
        )
        XCTAssertFalse(SendNotificationsPolicy.shouldSend(
            isPaired: true, isPluginEnabled: true, isExperimentalEnabled: true, source: .incomingRemoteEcho
        ))
        XCTAssertTrue(SendNotificationsPolicy.shouldSend(
            isPaired: true, isPluginEnabled: true, isExperimentalEnabled: true, source: .localAPI
        ))
    }

    func testOutgoingNotificationCodecValidationAndBodies() throws {
        XCTAssertEqual(OutgoingNotificationCodec.outgoingID(forRawID: "abc"), "apfelbindung:abc")
        XCTAssertEqual(OutgoingNotificationCodec.outgoingID(forRawID: "apfelbindung:abc"), "apfelbindung:abc")
        XCTAssertEqual(OutgoingNotificationCodec.outgoingID(forRawID: "  x  "), "apfelbindung:x")

        let success = OutgoingNotificationCodec.make(
            id: "  event-1  ",
            appName: "  Apfelbindung  ",
            title: "  Title  ",
            text: "  Body  ",
            ticker: "  Tick  ",
            isClearable: false,
            silent: true
        )
        let packet: OutgoingNotificationPacket
        switch success {
        case .success(let value):
            packet = value
        case .failure(let reason):
            XCTFail("Expected success, got \(reason)")
            return
        }
        XCTAssertEqual(packet.id, "apfelbindung:event-1")
        XCTAssertEqual(packet.appName, "Apfelbindung")
        XCTAssertEqual(packet.title, "Title")
        XCTAssertEqual(packet.text, "Body")
        XCTAssertEqual(packet.ticker, "Tick")
        XCTAssertFalse(packet.isClearable)
        XCTAssertTrue(packet.silent)
        let body = packet.body()
        XCTAssertEqual(body["id"] as? String, "apfelbindung:event-1")
        XCTAssertEqual(body["appName"] as? String, "Apfelbindung")
        XCTAssertEqual(body["title"] as? String, "Title")
        XCTAssertEqual(body["text"] as? String, "Body")
        XCTAssertEqual(body["ticker"] as? String, "Tick")
        XCTAssertEqual(body["isClearable"] as? Bool, false)
        XCTAssertEqual(body["silent"] as? Bool, true)
        XCTAssertFalse(packet.description.contains("Title"))
        XCTAssertFalse(packet.description.contains("Body"))
        XCTAssertTrue(packet.description.contains("contentBytes"))
        XCTAssertEqual(packet.debugDescription, packet.description)

        let defaultTicker = try XCTUnwrap(OutgoingNotificationCodec.make(id: "a", appName: "App", title: "Title", text: "Body").getOrNull())
        XCTAssertEqual(defaultTicker.ticker, "Body")
        let titleTicker = try XCTUnwrap(OutgoingNotificationCodec.make(id: "a", appName: "App", title: "Title", text: "").getOrNull())
        XCTAssertEqual(titleTicker.ticker, "Title")

        XCTAssertEqual(
            OutgoingNotificationCodec.make(id: "", appName: "App", title: "T", text: "B").failureValue,
            .emptyID
        )
        XCTAssertEqual(
            OutgoingNotificationCodec.make(id: "   ", appName: "App", title: "T", text: "B").failureValue,
            .emptyID
        )
        XCTAssertEqual(
            OutgoingNotificationCodec.make(id: "bad\nid", appName: "App", title: "T", text: "B").failureValue,
            .invalidID
        )
        XCTAssertEqual(
            OutgoingNotificationCodec.make(id: String(repeating: "a", count: 201), appName: "App", title: "T", text: "B").failureValue,
            .tooLong(field: "id")
        )
        XCTAssertEqual(
            OutgoingNotificationCodec.make(id: "a", appName: "  ", title: "T", text: "B").failureValue,
            .emptyAppName
        )
        XCTAssertEqual(
            OutgoingNotificationCodec.make(id: "a", appName: "App", title: "  ", text: "  ").failureValue,
            .emptyContent
        )
        XCTAssertEqual(
            OutgoingNotificationCodec.make(id: "a", appName: "App", title: String(repeating: "t", count: 600), text: "B").getOrNull()?.title.utf8.count,
            512
        )
        let bounded = try XCTUnwrap(OutgoingNotificationCodec.make(
            id: "a", appName: String(repeating: "n", count: 200), title: "T", text: String(repeating: "x", count: 5000)
        ).getOrNull())
        XCTAssertEqual(bounded.appName.utf8.count, 128)
        XCTAssertEqual(bounded.text.utf8.count, 4096)
        XCTAssertEqual(bounded.ticker.utf8.count, 1024)

        let testNotification = try XCTUnwrap(OutgoingNotificationCodec.makeTestNotification(uniqueID: "test id!! 42"))
        XCTAssertEqual(testNotification.id, "apfelbindung:test-testid42")
        XCTAssertEqual(testNotification.appName, "Apfelbindung")
        XCTAssertEqual(testNotification.title, OutgoingNotificationCodec.testTitle)
        XCTAssertEqual(testNotification.text, OutgoingNotificationCodec.testText)
        XCTAssertEqual(testNotification.ticker, OutgoingNotificationCodec.testTicker)
        let fallbackTest = try XCTUnwrap(OutgoingNotificationCodec.makeTestNotification(uniqueID: "!!!"))
        XCTAssertTrue(fallbackTest.id.hasPrefix("apfelbindung:test-"))
        XCTAssertGreaterThan(fallbackTest.id.utf8.count, "apfelbindung:test-".utf8.count)

        for reason: OutgoingNotificationRejectReason in [
            .emptyID, .invalidID, .emptyAppName, .emptyContent, .tooLong(field: "title")
        ] {
            XCTAssertFalse(OutgoingNotificationCodec.outcomeMessage(for: reason).isEmpty)
        }
    }

    func testNotificationLoopGuardPreventsEchoAndDuplicates() {
        var guardState = NotificationLoopGuard()
        XCTAssertTrue(guardState.allowsOutgoingNotification(id: "fresh"))
        XCTAssertFalse(guardState.allowsOutgoingNotification(id: ""))
        XCTAssertFalse(guardState.allowsOutgoingNotification(id: "   "))

        guardState.recordIncomingRemoteNotification(id: "remote-1")
        XCTAssertFalse(guardState.allowsOutgoingNotification(id: "remote-1"))
        XCTAssertFalse(guardState.allowsOutgoingNotification(id: "apfelbindung:remote-1"))
        XCTAssertTrue(guardState.allowsOutgoingNotification(id: "apfelbindung:local-1"))

        guardState.recordDeliveredNotification(id: "apfelbindung:local-1")
        XCTAssertFalse(guardState.allowsOutgoingNotification(id: "apfelbindung:local-1"))
        guardState.recordDeliveredNotification(id: "   ")
        guardState.recordIncomingRemoteNotification(id: "   ")
        XCTAssertEqual(guardState.seenIDs, ["remote-1", "apfelbindung:remote-1", "apfelbindung:local-1"])

        guardState.reset()
        XCTAssertTrue(guardState.allowsOutgoingNotification(id: "remote-1"))
        XCTAssertTrue(guardState.seenIDs.isEmpty)

        // Capacity evicts the oldest entries; re-recording refreshes recency.
        var bounded = NotificationLoopGuard(capacity: 2)
        bounded.recordDeliveredNotification(id: "a")
        bounded.recordDeliveredNotification(id: "b")
        XCTAssertEqual(bounded.seenIDs, ["a", "b"])
        bounded.recordDeliveredNotification(id: "c")
        XCTAssertEqual(bounded.seenIDs, ["b", "c"])
        XCTAssertTrue(bounded.allowsOutgoingNotification(id: "a"))
        XCTAssertFalse(bounded.allowsOutgoingNotification(id: "b"))
        XCTAssertFalse(bounded.allowsOutgoingNotification(id: "c"))
        bounded.recordDeliveredNotification(id: "b")
        XCTAssertEqual(bounded.seenIDs, ["c", "b"])
        bounded.recordDeliveredNotification(id: "d")
        XCTAssertEqual(bounded.seenIDs, ["b", "d"])
        XCTAssertTrue(bounded.allowsOutgoingNotification(id: "c"))
        XCTAssertTrue(NotificationLoopGuard(capacity: 0).seenIDs.isEmpty)
    }

    func testFileReceivedLocalSourceContentLoopGuardHookAndWiring() throws {
        let content = try XCTUnwrap(
            OutgoingNotificationCodec.fileReceivedContent(uniqueID: "transfer-1", filename: "folder/photo.jpg")
        )
        XCTAssertEqual(content.id, "file-received-transfer-1")
        XCTAssertEqual(content.appName, "Apfelbindung")
        XCTAssertEqual(content.title, String(localized: "File Received"))
        XCTAssertEqual(content.text, "photo.jpg", "Only the sanitized filename is forwarded")
        XCTAssertNil(OutgoingNotificationCodec.fileReceivedContent(uniqueID: "transfer-2", filename: ""))
        let longName = OutgoingNotificationCodec.fileReceivedContent(
            uniqueID: "transfer-3",
            filename: String(repeating: "a", count: 600) + ".jpg"
        )
        XCTAssertLessThanOrEqual(longName?.text.utf8.count ?? 999, 256)

        let device = Device(id: "test-device", name: "Test", type: "phone")
        let plugin = SendNotificationsPlugin(device: device)
        XCTAssertFalse(plugin.isOutgoingNotificationBlocked(id: "remote-42"))
        plugin.noteIncomingRemoteNotification(id: "remote-42")
        XCTAssertTrue(plugin.isOutgoingNotificationBlocked(id: "remote-42"))
        XCTAssertTrue(plugin.isOutgoingNotificationBlocked(id: "apfelbindung:remote-42"))
        XCTAssertFalse(plugin.isOutgoingNotificationBlocked(id: "file-received-transfer-1"))

        let service = OutgoingNotificationService()
        var sent: [NetworkPacket] = []
        let fileOutcome = service.sendLocalNotification(
            id: content.id,
            appName: content.appName,
            title: content.title,
            text: content.text,
            isPaired: true,
            isPluginEnabled: true,
            isExperimentalEnabled: true,
            transport: { sent.append($0) }
        )
        XCTAssertEqual(fileOutcome, .sent(id: "apfelbindung:file-received-transfer-1"))
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.body["title"]?.value as? String, String(localized: "File Received"))
        service.noteIncomingRemoteNotification(id: "remote-42")
        let echo = service.sendLocalNotification(
            id: "remote-42",
            appName: "Apfelbindung",
            title: "Echo",
            text: "Should not send",
            isPaired: true,
            isPluginEnabled: true,
            isExperimentalEnabled: true,
            transport: { sent.append($0) }
        )
        XCTAssertEqual(echo, .suppressed(.duplicate))
        XCTAssertEqual(sent.count, 1)

        let root = testRepoRoot(filePath: #filePath)
        let shareSource = try String(
            contentsOf: root.appendingPathComponent("Apfelbindung/Plugins/SharePlugin.swift"),
            encoding: .utf8
        )
        let notificationSource = try String(
            contentsOf: root.appendingPathComponent("Apfelbindung/Plugins/NotificationPlugin.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(shareSource.contains("sendFileReceivedNotification"), "File-received source must be wired")
        XCTAssertTrue(notificationSource.contains("noteIncomingRemoteNotification"), "Incoming loop hook must be wired")
    }

    func testOutgoingNotificationServiceTransportSuppressionAndReset() {
        let service = OutgoingNotificationService()
        var sentPackets: [NetworkPacket] = []
        let transport: (NetworkPacket) -> Void = { sentPackets.append($0) }

        XCTAssertEqual(
            service.postTestNotification(isPaired: false, isPluginEnabled: true, isExperimentalEnabled: true, uniqueID: "x", transport: transport),
            .suppressed(.unpaired)
        )
        XCTAssertEqual(
            service.postTestNotification(isPaired: true, isPluginEnabled: false, isExperimentalEnabled: true, uniqueID: "x", transport: transport),
            .suppressed(.disabled)
        )
        XCTAssertEqual(
            service.postTestNotification(isPaired: true, isPluginEnabled: true, isExperimentalEnabled: false, uniqueID: "x", transport: transport),
            .suppressed(.disabled)
        )
        XCTAssertTrue(sentPackets.isEmpty)
        XCTAssertNotNil(service.lastError)

        let sent = service.postTestNotification(
            isPaired: true, isPluginEnabled: true, isExperimentalEnabled: true, uniqueID: "deterministic", transport: transport
        )
        XCTAssertEqual(sent, .sent(id: "apfelbindung:test-deterministic"))
        XCTAssertEqual(sentPackets.count, 1)
        XCTAssertEqual(sentPackets[0].type, "kdeconnect.notification")
        XCTAssertEqual(sentPackets[0].body["id"]?.value as? String, "apfelbindung:test-deterministic")
        XCTAssertEqual(sentPackets[0].body["appName"]?.value as? String, "Apfelbindung")
        XCTAssertEqual(sentPackets[0].body["title"]?.value as? String, OutgoingNotificationCodec.testTitle)
        XCTAssertEqual(sentPackets[0].body["silent"]?.value as? Bool, false)
        XCTAssertEqual(sentPackets[0].body["isClearable"]?.value as? Bool, true)
        XCTAssertEqual(service.lastSentID, "apfelbindung:test-deterministic")
        XCTAssertNil(service.lastError)

        let duplicate = service.postTestNotification(
            isPaired: true, isPluginEnabled: true, isExperimentalEnabled: true, uniqueID: "deterministic", transport: transport
        )
        XCTAssertEqual(duplicate, .suppressed(.duplicate))
        XCTAssertEqual(sentPackets.count, 1)

        let local = service.sendLocalNotification(
            id: "local-1", appName: "Apfelbindung", title: "Alert", text: "Details",
            isPaired: true, isPluginEnabled: true, isExperimentalEnabled: true, transport: transport
        )
        XCTAssertEqual(local, .sent(id: "apfelbindung:local-1"))
        XCTAssertEqual(sentPackets.count, 2)
        XCTAssertEqual(sentPackets[1].body["title"]?.value as? String, "Alert")
        XCTAssertEqual(sentPackets[1].body["text"]?.value as? String, "Details")
        XCTAssertEqual(sentPackets[1].body["ticker"]?.value as? String, "Details")

        let invalid = service.sendLocalNotification(
            id: "", appName: "Apfelbindung", title: "Alert", text: "Details",
            isPaired: true, isPluginEnabled: true, isExperimentalEnabled: true, transport: transport
        )
        XCTAssertEqual(invalid, .suppressed(.invalid(.emptyID)))
        XCTAssertEqual(sentPackets.count, 2)
        XCTAssertNotNil(service.lastError)

        // Incoming remote notification must never be echoed back.
        service.noteIncomingRemoteNotification(id: "remote-42")
        let echoRaw = service.sendLocalNotification(
            id: "remote-42", appName: "Apfelbindung", title: "Echo?", text: "No",
            isPaired: true, isPluginEnabled: true, isExperimentalEnabled: true, transport: transport
        )
        XCTAssertEqual(echoRaw, .suppressed(.duplicate))
        XCTAssertEqual(sentPackets.count, 2)

        service.reset()
        XCTAssertNil(service.lastError)
        XCTAssertNil(service.lastSentID)
        let afterReset = service.sendLocalNotification(
            id: "local-1", appName: "Apfelbindung", title: "Alert", text: "Details",
            isPaired: true, isPluginEnabled: true, isExperimentalEnabled: true, transport: transport
        )
        XCTAssertEqual(afterReset, .sent(id: "apfelbindung:local-1"))
        XCTAssertEqual(sentPackets.count, 3)
    }
}

private extension Result where Failure == OutgoingNotificationRejectReason {
    var failureValue: OutgoingNotificationRejectReason? {
        if case .failure(let reason) = self { return reason }
        return nil
    }

    func getOrNull() -> Success? {
        if case .success(let value) = self { return value }
        return nil
    }
}
