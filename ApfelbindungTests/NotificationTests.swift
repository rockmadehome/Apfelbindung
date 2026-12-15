import XCTest
import UserNotifications

@MainActor
final class NotificationTests: XCTestCase {
    private func makeContent(
        appName: String = "Chat",
        title: String = "Alice",
        text: String = "Hello",
        ticker: String = "ticker"
    ) -> NotificationItem.Content {
        NotificationItem.Content(
            appName: appName,
            title: title,
            text: text,
            ticker: ticker,
            packageName: "com.example.chat",
            replyId: "reply-1",
            actions: ["Reply"],
            isClearable: false,
            imageKey: nil
        )
    }

    func testNotificationPermissionClassification() {
        XCTAssertEqual(NotificationPermissionState(rawValue: UNAuthorizationStatus.notDetermined.rawValue), .notDetermined)
        XCTAssertEqual(NotificationPermissionState(rawValue: UNAuthorizationStatus.denied.rawValue), .denied)
        XCTAssertEqual(NotificationPermissionState(rawValue: UNAuthorizationStatus.authorized.rawValue), .granted)
        XCTAssertEqual(NotificationPermissionState(rawValue: UNAuthorizationStatus.provisional.rawValue), .granted)
        // UNAuthorizationStatus.ephemeral is iOS-only (raw value 4); classification still
        // treats that raw value as granted for cross-platform status values.
        XCTAssertEqual(NotificationPermissionState(rawValue: 4), .granted)
        XCTAssertEqual(NotificationPermissionState(rawValue: 99), .unknown)

        XCTAssertTrue(NotificationPermissionState(rawValue: UNAuthorizationStatus.authorized.rawValue).isGranted)
        XCTAssertTrue(NotificationPermissionState(rawValue: UNAuthorizationStatus.provisional.rawValue).isGranted)
        XCTAssertTrue(NotificationPermissionState(rawValue: 4).isGranted)
        XCTAssertFalse(NotificationPermissionState(rawValue: UNAuthorizationStatus.denied.rawValue).isGranted)
        XCTAssertFalse(NotificationPermissionState(rawValue: UNAuthorizationStatus.notDetermined.rawValue).isGranted)
        XCTAssertFalse(NotificationPermissionState(rawValue: 99).isGranted)
    }

    func testNotificationItemIDAndSystemIdentifier() {
        let id = NotificationItem.ID(deviceId: "device-alpha", remoteId: "0|com.example.chat|1")
        XCTAssertEqual(id.systemIdentifier, "notif-12:device-alpha0|com.example.chat|1")

        let multibyte = NotificationItem.ID(deviceId: "dévice", remoteId: "r1")
        XCTAssertEqual(multibyte.systemIdentifier, "notif-7:dévicer1")

        let same = NotificationItem.ID(deviceId: "device-alpha", remoteId: "0|com.example.chat|1")
        XCTAssertEqual(id, same)
        XCTAssertEqual(id.hashValue, same.hashValue)
        XCTAssertNotEqual(id, NotificationItem.ID(deviceId: "device-beta", remoteId: id.remoteId))
        XCTAssertNotEqual(id, NotificationItem.ID(deviceId: id.deviceId, remoteId: "0|com.example.chat|2"))
        XCTAssertNotEqual(id.systemIdentifier, NotificationItem.ID(
            deviceId: "device-alphabet", remoteId: "0|com.example.chat|1"
        ).systemIdentifier, "Length prefix avoids device/remote boundary collisions")
    }

    func testNotificationContentEqualityAndAccessors() {
        let content = makeContent()
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        let item = NotificationItem(
            id: NotificationItem.ID(deviceId: "device-alpha", remoteId: "1"),
            content: content,
            timestamp: timestamp,
            silent: true,
            imageData: Data([1, 2, 3])
        )
        XCTAssertEqual(item.appName, "Chat")
        XCTAssertEqual(item.title, "Alice")
        XCTAssertEqual(item.text, "Hello")
        XCTAssertEqual(item.ticker, "ticker")
        XCTAssertEqual(item.content, makeContent())
        XCTAssertNotEqual(item.content, makeContent(text: "Changed"))
        XCTAssertEqual(item.timestamp, timestamp)
        XCTAssertTrue(item.silent)
        XCTAssertEqual(item.imageData, Data([1, 2, 3]))
    }

    func testContactTitleEnrichmentAndFallback() {
        XCTAssertEqual(
            ContactTitleEnrichment.enrichedTitle("+34 612 345 678") { _ in "Alice" },
            "Alice"
        )
        XCTAssertEqual(
            ContactTitleEnrichment.enrichedTitle("612345678") { _ in "Bob" },
            "Bob"
        )
        XCTAssertEqual(
            ContactTitleEnrichment.enrichedTitle("+34 699 999 999") { _ in nil },
            "+34 699 999 999"
        )
        XCTAssertEqual(
            ContactTitleEnrichment.enrichedTitle("+34 699 999 999") { _ in "   " },
            "+34 699 999 999"
        )
        XCTAssertEqual(
            ContactTitleEnrichment.enrichedTitle("Order 1234567") { _ in "Should not be used" },
            "Order 1234567"
        )
        XCTAssertEqual(
            ContactTitleEnrichment.enrichedTitle("Alice") { _ in "Wrong" },
            "Alice"
        )
        XCTAssertEqual(ContactTitleEnrichment.enrichedTitle("") { _ in "Wrong" }, "")

        let index = ContactsPhoneIndex(contacts: [
            (name: "Alice", phoneNumbers: ["+34 612 345 678"])
        ])
        XCTAssertEqual(
            ContactTitleEnrichment.enrichedTitle("612 345 678") { index.displayName(for: $0) },
            "Alice"
        )
    }

    func testNotificationPluginParsesContentAndFallbackPackageName() async throws {
        let deviceId = "notify-test-\(UUID().uuidString)"
        defer { Config.shared.removePairedDevice(id: deviceId) }

        let device = Device(id: deviceId, name: "Test Phone")
        device.connectionState = .paired
        let plugin = NotificationPlugin(device: device)
        XCTAssertTrue(plugin.canHandle(type: "kdeconnect.notification"))
        XCTAssertFalse(plugin.canHandle(type: "kdeconnect.notification.request"))

        let packet = NetworkPacket(type: "kdeconnect.notification", body: [
            "id": AnyCodable("0|com.example.chat|1"),
            "appName": AnyCodable("Chat"),
            "title": AnyCodable("+34 612 345 678"),
            "text": AnyCodable("Hello from phone"),
            "ticker": AnyCodable("Ticker text"),
            "requestReplyId": AnyCodable("reply-9"),
            "actions": AnyCodable(["Reply", "", "Mark read"]),
            "isClearable": AnyCodable(false),
            "silent": AnyCodable(true)
        ])
        plugin.handle(packet: packet)

        let remoteId = "0|com.example.chat|1"
        let id = NotificationItem.ID(deviceId: deviceId, remoteId: remoteId)
        let item = try XCTUnwrap(NotificationStore.shared.item(id: id))
        XCTAssertEqual(item.id, id)
        XCTAssertEqual(item.appName, "Chat")
        XCTAssertEqual(item.title, "+34 612 345 678", "Unknown number title stays visible without contacts permission")
        XCTAssertEqual(item.text, "Hello from phone")
        XCTAssertEqual(item.ticker, "Ticker text")
        XCTAssertEqual(item.content.packageName, "com.example.chat")
        XCTAssertEqual(item.content.replyId, "reply-9")
        XCTAssertEqual(item.content.actions, ["Reply", "Mark read"])
        XCTAssertFalse(item.content.isClearable)
        XCTAssertNil(item.content.imageKey)
        XCTAssertNil(item.imageData)
        XCTAssertTrue(item.silent)
        XCTAssertEqual(item.id.systemIdentifier, id.systemIdentifier)

        let fallbackPacket = NetworkPacket(type: "kdeconnect.notification", body: [
            "id": AnyCodable("plain-id"),
            "appName": AnyCodable("MailApp"),
            "text": AnyCodable("Body"),
            "packageName": AnyCodable("com.example.mail"),
            "silent": AnyCodable(true)
        ])
        plugin.handle(packet: fallbackPacket)
        let explicit = try XCTUnwrap(NotificationStore.shared.item(id: NotificationItem.ID(deviceId: deviceId, remoteId: "plain-id")))
        XCTAssertEqual(explicit.content.packageName, "com.example.mail")
        XCTAssertTrue(explicit.content.isClearable)
        XCTAssertEqual(explicit.content.actions, [])
        XCTAssertNil(explicit.content.replyId)

        let noPackagePacket = NetworkPacket(type: "kdeconnect.notification", body: [
            "id": AnyCodable("another-id"),
            "appName": AnyCodable("UnknownApp"),
            "text": AnyCodable("Body 2"),
            "silent": AnyCodable(true)
        ])
        plugin.handle(packet: noPackagePacket)
        let noPackage = try XCTUnwrap(NotificationStore.shared.item(id: NotificationItem.ID(deviceId: deviceId, remoteId: "another-id")))
        XCTAssertEqual(noPackage.content.packageName, "app:UnknownApp")

        let missingAppNamePacket = NetworkPacket(type: "kdeconnect.notification", body: [
            "id": AnyCodable("missing-app"),
            "text": AnyCodable("Body 3"),
            "silent": AnyCodable(true)
        ])
        plugin.handle(packet: missingAppNamePacket)
        let missingApp = try XCTUnwrap(NotificationStore.shared.item(id: NotificationItem.ID(deviceId: deviceId, remoteId: "missing-app")))
        XCTAssertEqual(missingApp.appName, "Unknown")
        XCTAssertEqual(missingApp.content.packageName, "app:Unknown")
    }
}
