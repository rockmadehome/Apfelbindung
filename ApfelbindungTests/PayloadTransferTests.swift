import XCTest

final class PayloadTransferTests: XCTestCase {
    // MARK: - Validation

    func testTransferSizeValidation() {
        XCTAssertEqual(PayloadTransferValidation.validateSize(nil), .missing)
        XCTAssertEqual(PayloadTransferValidation.validateSize(0), .nonPositive)
        XCTAssertEqual(PayloadTransferValidation.validateSize(-1), .nonPositive)
        XCTAssertEqual(PayloadTransferValidation.validateSize(1), .valid)
        XCTAssertEqual(PayloadTransferLimits.maxFileSizeBytes, 2_147_483_648)
        XCTAssertEqual(PayloadTransferValidation.validateSize(PayloadTransferLimits.maxFileSizeBytes), .valid)
        XCTAssertEqual(
            PayloadTransferValidation.validateSize(PayloadTransferLimits.maxFileSizeBytes + 1),
            .tooLarge(limit: PayloadTransferLimits.maxFileSizeBytes)
        )
        XCTAssertNil(PayloadSizeValidation.valid.errorMessage)
        XCTAssertNotNil(PayloadSizeValidation.missing.errorMessage)
        XCTAssertNotNil(PayloadSizeValidation.nonPositive.errorMessage)
        XCTAssertNotNil(PayloadSizeValidation.tooLarge(limit: PayloadTransferLimits.maxFileSizeBytes).errorMessage)
        XCTAssertEqual(PayloadSizeValidation.tooLarge(limit: 10 * 1024 * 1024).errorMessage?.isEmpty, false)
    }

    func testTransferPortParsingAndValidation() {
        XCTAssertFalse(PayloadTransferValidation.validatePort(nil))
        XCTAssertFalse(PayloadTransferValidation.validatePort(0))
        XCTAssertTrue(PayloadTransferValidation.validatePort(1))
        XCTAssertTrue(PayloadTransferValidation.validatePort(65_535))

        XCTAssertEqual(PayloadTransferValidation.parsePort(1716), 1716)
        XCTAssertEqual(PayloadTransferValidation.parsePort(Int64(1716)), 1716)
        XCTAssertEqual(PayloadTransferValidation.parsePort(Double(1716.0)), 1716)
        XCTAssertEqual(PayloadTransferValidation.parsePort(NSNumber(value: 1716)), 1716)
        XCTAssertEqual(PayloadTransferValidation.parsePort(" 1716 "), 1716)

        XCTAssertNil(PayloadTransferValidation.parsePort(nil))
        XCTAssertNil(PayloadTransferValidation.parsePort(true))
        XCTAssertNil(PayloadTransferValidation.parsePort(NSNumber(value: true)))
        XCTAssertNil(PayloadTransferValidation.parsePort(NSNumber(value: false)))
        XCTAssertNil(PayloadTransferValidation.parsePort(0))
        XCTAssertNil(PayloadTransferValidation.parsePort(-1))
        XCTAssertNil(PayloadTransferValidation.parsePort(65_536))
        XCTAssertNil(PayloadTransferValidation.parsePort("0"))
        XCTAssertNil(PayloadTransferValidation.parsePort("abc"))
        XCTAssertNil(PayloadTransferValidation.parsePort(1.5))
        XCTAssertNil(PayloadTransferValidation.parsePort(Double.nan))
        XCTAssertNil(PayloadTransferValidation.parsePort(Double.infinity))
    }

    // MARK: - Paths and filenames

    func testFilenameAndPathSanitization() {
        let traversal = PayloadTransferValidation.sanitizeFilename("../../evil.txt")
        XCTAssertFalse(traversal.contains("/"))
        XCTAssertFalse(traversal.contains("\\"))
        XCTAssertFalse(traversal.contains(".."))
        XCTAssertFalse(traversal.hasPrefix("."))
        XCTAssertTrue(traversal.hasSuffix("evil.txt"))

        XCTAssertEqual(PayloadTransferValidation.sanitizeFilename(".hidden"), "hidden")
        XCTAssertEqual(PayloadTransferValidation.sanitizeFilename("a/b\\c:d"), "a_b_c_d")
        XCTAssertEqual(PayloadTransferValidation.sanitizeFilename("\0null\u{01}name"), "null_name")
        XCTAssertEqual(PayloadTransferValidation.sanitizeFilename("   "), "download")
        XCTAssertEqual(PayloadTransferValidation.sanitizeFilename(""), "download")
        XCTAssertEqual(PayloadTransferValidation.sanitizeFilename(".."), "_")

        let precomposed = "cafe\u{0301}.txt"
        XCTAssertEqual(PayloadTransferValidation.sanitizeFilename(precomposed), "caf\u{00E9}.txt")

        let longName = String(repeating: "a", count: 400) + ".png"
        let sanitizedLong = PayloadTransferValidation.sanitizeFilename(longName)
        XCTAssertLessThanOrEqual(sanitizedLong.utf8.count, PayloadTransferLimits.maxFilenameBytes)
        XCTAssertTrue(sanitizedLong.hasSuffix(".png"))

        let longNoExt = String(repeating: "b", count: 400)
        XCTAssertLessThanOrEqual(PayloadTransferValidation.sanitizeFilename(longNoExt).utf8.count, PayloadTransferLimits.maxFilenameBytes)

        XCTAssertEqual(PayloadTransferValidation.safePathComponent("", fallback: "device"), "device")
        XCTAssertEqual(PayloadTransferValidation.safePathComponent("../a:b"), "__a_b")
        XCTAssertFalse(PayloadTransferValidation.safePathComponent("x/y\\z").contains("/"))
        let longComponent = String(repeating: "z", count: 300)
        XCTAssertLessThanOrEqual(PayloadTransferValidation.safePathComponent(longComponent).utf8.count, PayloadTransferLimits.maxPathComponentBytes)
    }

    func testUniqueFilenameAvoidsCollisions() {
        XCTAssertEqual(PayloadTransferValidation.uniqueFilename("file.txt") { _ in false }, "file.txt")
        XCTAssertEqual(
            PayloadTransferValidation.uniqueFilename("file.txt") { $0 == "file.txt" },
            "file (1).txt"
        )
        let existing: Set<String> = ["file.txt", "file (1).txt", "file (2).txt"]
        XCTAssertEqual(PayloadTransferValidation.uniqueFilename("file.txt") { existing.contains($0) }, "file (3).txt")
        XCTAssertEqual(
            PayloadTransferValidation.uniqueFilename("notes") { $0 == "notes" },
            "notes (1)"
        )
        let exhausted = PayloadTransferValidation.uniqueFilename("file.txt", exists: { _ in true }, maxAttempts: 2)
        XCTAssertTrue(exhausted.hasSuffix("-file.txt"))
        XCTAssertNotEqual(exhausted, "file.txt")
        XCTAssertEqual(PayloadTransferValidation.uniqueFilename("../x") { _ in false }, "__x")
    }

    func testPathContainmentAndPartialURLs() throws {
        XCTAssertTrue(PayloadTransferValidation.isPath("/tmp/dir/file.txt", containedIn: "/tmp/dir"))
        XCTAssertTrue(PayloadTransferValidation.isPath("/tmp/dir/sub/file.txt", containedIn: "/tmp/dir/"))
        XCTAssertFalse(PayloadTransferValidation.isPath("/tmp/dir", containedIn: "/tmp/dir"))
        XCTAssertFalse(PayloadTransferValidation.isPath("/tmp/dir2/file.txt", containedIn: "/tmp/dir"))
        XCTAssertFalse(PayloadTransferValidation.isPath("/tmp/dir/../other.txt", containedIn: "/tmp/dir"))
        XCTAssertFalse(PayloadTransferValidation.isPath("/other/file.txt", containedIn: "/tmp/dir"))

        let directory = URL(fileURLWithPath: "/tmp/payload-tests", isDirectory: true)
        let resolved = try XCTUnwrap(PayloadTransferValidation.resolveDestination(directory: directory, filename: "../../escape.txt"))
        XCTAssertEqual(resolved.deletingLastPathComponent().standardizedFileURL, directory.standardizedFileURL)
        XCTAssertFalse(resolved.lastPathComponent.contains(".."))

        let destination = directory.appendingPathComponent("file.bin")
        let token = UUID()
        let partial = PayloadTransferValidation.partialURL(for: destination, token: token)
        XCTAssertEqual(partial.deletingLastPathComponent(), directory)
        XCTAssertTrue(partial.lastPathComponent.hasPrefix(".file.bin."))
        XCTAssertTrue(partial.lastPathComponent.hasSuffix(".partial"))
        XCTAssertTrue(partial.lastPathComponent.contains(token.uuidString))

        XCTAssertTrue(PayloadTransferValidation.isValidIPv4("192.168.1.10"))
        XCTAssertTrue(PayloadTransferValidation.isValidIPv4("127.0.0.1"))
        XCTAssertFalse(PayloadTransferValidation.isValidIPv4("999.1.1.1"))
        XCTAssertFalse(PayloadTransferValidation.isValidIPv4("example.com"))
        XCTAssertFalse(PayloadTransferValidation.isValidIPv4(""))
        XCTAssertFalse(PayloadTransferValidation.isValidIPv4("192.168.1"))
    }

    // MARK: - Checksum and integrity

    func testChecksumFileIntegrityAndPartialCleanup() throws {
        let knownABC = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let abc = Data("abc".utf8)
        XCTAssertEqual(PayloadChecksum.sha256Hex(abc), knownABC)
        XCTAssertTrue(PayloadIntegrity.isValidSHA256(knownABC))
        XCTAssertTrue(PayloadIntegrity.isValidSHA256(knownABC.uppercased()))
        XCTAssertFalse(PayloadIntegrity.isValidSHA256(String(knownABC.dropLast())))
        XCTAssertFalse(PayloadIntegrity.isValidSHA256(knownABC + "0"))
        XCTAssertFalse(PayloadIntegrity.isValidSHA256(String(repeating: "g", count: 64)))

        let directory = try makeTestTempDirectory("payload-checksum-tests")
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("payload.bin")
        try Data(repeating: 0x41, count: 200_000).write(to: fileURL)
        XCTAssertEqual(
            PayloadChecksum.sha256Hex(fileURL: fileURL),
            PayloadChecksum.sha256Hex(Data(repeating: 0x41, count: 200_000))
        )
        XCTAssertNil(PayloadChecksum.sha256Hex(fileURL: directory.appendingPathComponent("missing.bin")))

        XCTAssertEqual(PayloadIntegrity.evaluate(expectedBytes: 10, receivedBytes: 10, computedSHA256: knownABC), .complete(sha256: knownABC))
        XCTAssertTrue(PayloadIntegrityResult.complete(sha256: knownABC).isComplete)
        XCTAssertEqual(PayloadIntegrity.evaluate(expectedBytes: 10, receivedBytes: 9, computedSHA256: knownABC), .sizeMismatch(expected: 10, received: 9))
        XCTAssertEqual(PayloadIntegrity.evaluate(expectedBytes: 0, receivedBytes: 0, computedSHA256: knownABC), .sizeMismatch(expected: 0, received: 0))
        XCTAssertEqual(PayloadIntegrity.evaluate(expectedBytes: 10, receivedBytes: 10, computedSHA256: nil), .invalidChecksum)
        XCTAssertEqual(PayloadIntegrity.evaluate(expectedBytes: 10, receivedBytes: 10, computedSHA256: "short"), .invalidChecksum)
        XCTAssertFalse(PayloadIntegrityResult.invalidChecksum.isComplete)

        let partialURL = directory.appendingPathComponent(".partial-test.partial")
        try Data([1, 2, 3]).write(to: partialURL)
        XCTAssertTrue(PayloadTransferCleanup.removePartial(at: partialURL))
        XCTAssertFalse(FileManager.default.fileExists(atPath: partialURL.path))
        XCTAssertTrue(PayloadTransferCleanup.removePartial(at: partialURL), "Cleanup is idempotent")
    }

    // MARK: - Transfer record state machine

    func testTransferRecordProgressCancellationRetryAndCompletion() {
        let validHash = String(repeating: "a", count: 64)
        let created = Date(timeIntervalSince1970: 1000)
        var record = PayloadTransferRecord(
            id: "transfer-1",
            deviceId: "device-a",
            direction: .send,
            purpose: .share,
            filename: "file.bin",
            expectedBytes: 200,
            createdAt: created
        )
        XCTAssertEqual(record.state, .queued)
        XCTAssertEqual(record.progressFraction, 0)
        XCTAssertEqual(record.progressPercent, 0)
        XCTAssertTrue(record.canCancel)
        XCTAssertFalse(record.canRetry)
        XCTAssertFalse(record.updateProgress(10))
        XCTAssertFalse(record.markCompleted(sha256: validHash))

        XCTAssertTrue(record.markActive(at: created.addingTimeInterval(1)))
        XCTAssertEqual(record.state, .active)
        XCTAssertFalse(record.markActive())
        XCTAssertTrue(record.updateProgress(50, at: created.addingTimeInterval(2)))
        XCTAssertEqual(record.progressFraction, 0.25, accuracy: 0.0001)
        XCTAssertEqual(record.progressPercent, 25)
        XCTAssertTrue(record.updateProgress(500, at: created.addingTimeInterval(3)))
        XCTAssertEqual(record.transferredBytes, 200, "Progress clamps to expected bytes")
        XCTAssertTrue(record.updateProgress(-5, at: created.addingTimeInterval(4)))
        XCTAssertEqual(record.transferredBytes, 0)
        XCTAssertFalse(record.markCompleted(sha256: "invalid", at: created.addingTimeInterval(5)))
        XCTAssertFalse(record.markCompleted(sha256: validHash, at: created.addingTimeInterval(5)))
        XCTAssertTrue(record.updateProgress(200, at: created.addingTimeInterval(6)))
        XCTAssertTrue(record.markCompleted(sha256: validHash, at: created.addingTimeInterval(7)))
        XCTAssertEqual(record.state, .completed)
        XCTAssertEqual(record.sha256, validHash)
        XCTAssertEqual(record.progressPercent, 100)
        XCTAssertEqual(record.progressFraction, 1)
        XCTAssertFalse(record.canCancel)
        XCTAssertFalse(record.canRetry)
        XCTAssertFalse(record.markCancelled())
        XCTAssertFalse(record.markFailed("late"))
        XCTAssertFalse(record.markQueuedForRetry())

        var failed = PayloadTransferRecord(deviceId: "device-a", direction: .receive, purpose: .smsAttachment, filename: "a.jpg", expectedBytes: 33)
        XCTAssertTrue(failed.markActive())
        XCTAssertTrue(failed.updateProgress(1))
        XCTAssertEqual(failed.progressPercent, 3, "Percent rounds down")
        XCTAssertTrue(failed.markFailed(""))
        XCTAssertEqual(failed.state, .failed)
        XCTAssertEqual(failed.errorMessage, "Transfer failed")
        XCTAssertTrue(failed.canRetry)
        XCTAssertFalse(failed.canCancel)
        XCTAssertTrue(failed.markQueuedForRetry())
        XCTAssertEqual(failed.state, .queued)
        XCTAssertEqual(failed.retryCount, 1)
        XCTAssertEqual(failed.transferredBytes, 0)
        XCTAssertNil(failed.errorMessage)
        XCTAssertNil(failed.sha256)

        var cancelled = PayloadTransferRecord(deviceId: "device-a", direction: .send, purpose: .clipboardFile, filename: "x", expectedBytes: 0)
        XCTAssertEqual(cancelled.progressPercent, 0)
        XCTAssertTrue(cancelled.markCancelled())
        XCTAssertEqual(cancelled.state, .cancelled)
        XCTAssertTrue(cancelled.canRetry)
        XCTAssertTrue(cancelled.markQueuedForRetry())
        XCTAssertEqual(cancelled.retryCount, 1)

        let zeroExpected = PayloadTransferRecord(deviceId: "device-a", direction: .send, purpose: .share, filename: "z", expectedBytes: -10)
        XCTAssertEqual(zeroExpected.expectedBytes, 0)
        XCTAssertEqual(zeroExpected.progressFraction, 0)
    }
}
