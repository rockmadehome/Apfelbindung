import XCTest

final class LogRedactorTests: XCTestCase {
    private func assertRedacted(
        _ input: String,
        forbidden: [String],
        required: [String] = ["<redacted>"],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let output = LogRedactor.redact(input)
        for value in forbidden {
            XCTAssertFalse(output.contains(value), "Leaked \(value) in: \(output)", file: file, line: line)
        }
        for value in required {
            XCTAssertTrue(output.contains(value), "Missing \(value) in: \(output)", file: file, line: line)
        }
    }

    func testSensitiveKeyMatcher() {
        let sensitive = [
            "body", "text", "title", "content", "password", "token", "code", "otp",
            "phone", "address", "vcard", "notificationTitle", "smsBody",
            "clipboardText", "contactName", "phoneNumber", "privateKey",
            "certificateData", "accessToken", "Bearer Token", "\"title\""
        ]
        for key in sensitive {
            XCTAssertTrue(LogRedactor.isSensitiveKey(key), "\(key) should be sensitive")
        }
        let benign = [
            "contentBytes", "bodyBytes", "payloadSize", "deviceId", "packetType",
            "bytes", "count", "appName", "fileName", "packageName", "deviceName", "id", ""
        ]
        for key in benign {
            XCTAssertFalse(LogRedactor.isSensitiveKey(key), "\(key) should be benign")
        }
    }

    func testOTPAndVerificationCodeRedaction() {
        assertRedacted("otp=123456", forbidden: ["123456"])
        assertRedacted("verification_code: 654321", forbidden: ["654321"])
        assertRedacted("Your verification code is 482913", forbidden: ["482913"])
        assertRedacted("[OTP] 771234", forbidden: ["771234"])
        assertRedacted("code=908172", forbidden: ["908172"])
        assertRedacted("OTP: 559901", forbidden: ["559901"])
    }

    func testNotificationSMSClipboardAndContactRedaction() {
        assertRedacted(
            "title=\"Synthetic title\" text=\"Synthetic body\" id=42",
            forbidden: ["Synthetic title", "Synthetic body"],
            required: ["<redacted>", "id=42"]
        )
        assertRedacted("notification title: Synthetic title", forbidden: ["Synthetic title"])
        assertRedacted("body=Synthetic message; id=42", forbidden: ["Synthetic message"], required: ["<redacted>", "id=42"])
        assertRedacted(
            "{\"id\":\"safe-1\",\"title\":\"Synthetic title\",\"text\":\"Synthetic body\"}",
            forbidden: ["Synthetic title", "Synthetic body"],
            required: ["<redacted>", "safe-1"]
        )
        assertRedacted("[Telephony] Posting notification: Synthetic caller title — id-42", forbidden: ["Synthetic caller title"])
        assertRedacted("smsBody=Synthetic sms content", forbidden: ["Synthetic sms content"])
        assertRedacted("SMS body: Synthetic sms content", forbidden: ["Synthetic sms content"])
        assertRedacted("sms_body=\"Synthetic sms content\"", forbidden: ["Synthetic sms content"])
        assertRedacted("clipboard=Synthetic clipboard secret", forbidden: ["Synthetic clipboard secret"])
        assertRedacted("clipboardText=\"Synthetic clipboard secret\"", forbidden: ["Synthetic clipboard secret"])
        assertRedacted("clipboard_content: Synthetic clipboard secret", forbidden: ["Synthetic clipboard secret"])
        assertRedacted("contactName=Synthetic Person", forbidden: ["Synthetic Person"])
        assertRedacted("name=Synthetic Person", forbidden: ["Synthetic Person"])
        assertRedacted("phone=+15550101234", forbidden: ["15550101234"])
        assertRedacted("phoneNumber=555-010-1234", forbidden: ["555-010-1234"])
        assertRedacted("address=123 Synthetic Street", forbidden: ["Synthetic Street"])
        assertRedacted(
            "Reach synthetic.person@example.test for details",
            forbidden: ["synthetic.person@example.test"],
            required: ["<redacted-email>"]
        )
        assertRedacted(
            "Call +34 600 123 456 now",
            forbidden: ["600 123 456"],
            required: ["<redacted-phone>"]
        )
        assertRedacted(
            "Call 555-010-1234 now",
            forbidden: ["555-010-1234"],
            required: ["<redacted-phone>"]
        )
    }

    func testSecretTokenAndBlockRedaction() {
        assertRedacted("password=SyntheticPass123", forbidden: ["SyntheticPass123"])
        assertRedacted("token=abc123synthetic", forbidden: ["abc123synthetic"])
        assertRedacted("secret: SyntheticSecret", forbidden: ["SyntheticSecret"])
        assertRedacted(
            "Authorization: Bearer SyntheticBearerToken123456",
            forbidden: ["SyntheticBearerToken123456"]
        )
        assertRedacted(
            "leaked ghp_SyntheticToken0123456789abcdef",
            forbidden: ["ghp_SyntheticToken0123456789abcdef"]
        )
        assertRedacted(
            "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SyntheticSignature123456",
            forbidden: ["SyntheticSignature123456", "eyJhbGciOiJIUzI1NiJ9"]
        )
        assertRedacted(
            "unexpected A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6 value",
            forbidden: ["A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6"]
        )
        assertRedacted(
            "-----BEGIN PRIVATE KEY-----\nSyntheticPrivateKeyMaterial\n-----END PRIVATE KEY-----",
            forbidden: ["SyntheticPrivateKeyMaterial", "BEGIN PRIVATE KEY"],
            required: ["<redacted-private-key>"]
        )
        assertRedacted(
            "-----BEGIN CERTIFICATE-----\nSyntheticCertificateMaterial\n-----END CERTIFICATE-----",
            forbidden: ["SyntheticCertificateMaterial", "BEGIN CERTIFICATE"],
            required: ["<redacted-certificate>"]
        )
        assertRedacted("payload=Synthetic raw payload", forbidden: ["Synthetic raw payload"])
        assertRedacted(
            "BEGIN:VCARD\nVERSION:3.0\nFN:Synthetic Person\nTEL:+15550101234\nEMAIL:synthetic.person@example.test\nEND:VCARD",
            forbidden: ["Synthetic Person", "15550101234", "synthetic.person@example.test"],
            required: ["<redacted-vcard>"]
        )
    }

    func testBenignLogLinesPreservedAndRedactionIsIdempotentBoundedAndEscaped() {
        let benignLines = [
            "[Packet] kdeconnect.notification from com.example.app id=abc123 isCancel=false",
            "[Packet] Rejected oversized packet: 131073 bytes",
            "[Link] Finalized connection to Pixel 8 (01234567-89ab-cdef-0123-456789abcdef)",
            "[Transfer] Sent file report.pdf (2048 bytes) progress=100%",
            "[Update] Update available: 4.0.0",
            "HTTP status=500 server error",
            "[Pairing] Received pair=true from Pixel 8 (isPaired=false, pending=true)",
            "[Notification] contentBytes=512 payloadSize=128 packetType=kdeconnect.notification deviceId=abc123"
        ]
        for line in benignLines {
            XCTAssertEqual(LogRedactor.redact(line), line)
        }
        XCTAssertEqual(LogRedactor.redact(""), "")

        let once = LogRedactor.redact("otp=123456 password=SyntheticPass123 body=Synthetic body; id=42")
        XCTAssertEqual(LogRedactor.redact(once), once, "Redaction should be idempotent")

        let longLine = String(repeating: "a", count: LogRedactor.maxMessageBytes + 256)
        let bounded = LogRedactor.redact(longLine)
        XCTAssertLessThanOrEqual(bounded.utf8.count, LogRedactor.maxMessageBytes)
        XCTAssertTrue(bounded.contains("<truncated>"))

        let multiline = LogRedactor.redact("first line\nsecond line")
        XCTAssertFalse(multiline.contains("\n"))
        XCTAssertTrue(multiline.contains("\\n"))
    }

    func testSensitiveCallSitesDoNotLogRawValuesAndLogPermissionsAreRestrictive() throws {
        let root = testRepoRoot(filePath: #filePath)
        let verKey = try String(
            contentsOf: root.appendingPathComponent("Apfelbindung/Network/VerificationKeyHelper.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(verKey.contains("[VerKey] Computed:"), "Verification key value must not be logged")
        XCTAssertFalse(verKey.contains("v8 key with timestamp \\("), "Pairing timestamp must not be logged")
        XCTAssertTrue(verKey.contains("Verification key computed"))

        let share = try String(
            contentsOf: root.appendingPathComponent("Apfelbindung/Plugins/SharePlugin.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(share.contains("Received URL: \\("), "Raw shared URL must not be logged")
        XCTAssertFalse(share.contains("Rejected non-HTTP URL scheme: \\("), "Rejected URL value must not be logged")
        XCTAssertTrue(share.contains("scheme=\\(scheme), host="))

        let connection = try String(
            contentsOf: root.appendingPathComponent("Apfelbindung/Network/KDEConnection.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(connection.contains("let preview ="), "Invalid packets must not log a raw preview")
        XCTAssertFalse(connection.contains("bytes): \\(preview)"))
        XCTAssertTrue(connection.contains("Skipped invalid packet (\\(line.count) bytes)"))

        XCTAssertEqual(KLog.directoryPermissions, 0o700)
        XCTAssertEqual(KLog.filePermissions, 0o600)
        let logger = try String(
            contentsOf: root.appendingPathComponent("Apfelbindung/Core/Logger.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(logger.contains("directoryPermissions"))
        XCTAssertTrue(logger.contains("filePermissions"))
    }
}
