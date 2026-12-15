import CryptoKit
import Foundation
import Security
import XCTest

final class VerificationKeyTests: XCTestCase {
    private struct TestIdentity {
        let identity: SecIdentity
        let certificate: SecCertificate
        let certificateDER: Data
        let spki: Data
    }

    private struct Harness {
        let directory: URL
        let keychain: SecKeychain
        let identities: [TestIdentity]

        func cleanup() {
            SecKeychainDelete(keychain)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func runOpenSSL(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw NSError(
                domain: "VerificationKeyTests",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "openssl \(arguments.joined(separator: " ")) failed: \(output)"]
            )
        }
    }

    private func makeHarness(names: [String]) throws -> Harness {
        let directory = try makeTestTempDirectory("verification-key-tests")
        let passphrase = "test-verification-passphrase"

        var keychain: SecKeychain?
        let keychainURL = directory.appendingPathComponent("verification.keychain")
        let createStatus = SecKeychainCreate(keychainURL.path, 0, "", false, nil, &keychain)
        guard createStatus == errSecSuccess, let keychain else {
            try? FileManager.default.removeItem(at: directory)
            throw NSError(domain: "VerificationKeyTests", code: Int(createStatus))
        }

        var identities: [TestIdentity] = []
        for (index, name) in names.enumerated() {
            let keyURL = directory.appendingPathComponent("key-\(index).pem")
            let certURL = directory.appendingPathComponent("cert-\(index).pem")
            let p12URL = directory.appendingPathComponent("id-\(index).p12")
            try runOpenSSL([
                "req", "-x509", "-newkey", "rsa:2048",
                "-keyout", keyURL.path, "-out", certURL.path,
                "-days", "1", "-nodes",
                "-subj", "/CN=\(name)/O=Apfelbindung Tests"
            ])
            try runOpenSSL([
                "pkcs12", "-export", "-out", p12URL.path,
                "-inkey", keyURL.path, "-in", certURL.path,
                "-passout", "pass:\(passphrase)"
            ])

            let p12Data = try Data(contentsOf: p12URL)
            let options: [String: Any] = [
                kSecImportExportPassphrase as String: passphrase,
                kSecImportExportKeychain as String: keychain
            ]
            var items: CFArray?
            let importStatus = SecPKCS12Import(p12Data as CFData, options as CFDictionary, &items)
            XCTAssertEqual(importStatus, errSecSuccess, "SecPKCS12Import should succeed for \(name)")
            guard importStatus == errSecSuccess,
                  let array = items as? [[String: Any]],
                  let first = array.first,
                  let identityRef = first[kSecImportItemIdentity as String] else {
                throw NSError(domain: "VerificationKeyTests", code: 1)
            }
            let identity = identityRef as! SecIdentity
            var certificate: SecCertificate?
            XCTAssertEqual(SecIdentityCopyCertificate(identity, &certificate), errSecSuccess)
            guard let certificate else {
                throw NSError(domain: "VerificationKeyTests", code: 2)
            }
            let der = SecCertificateCopyData(certificate) as Data

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            process.arguments = ["x509", "-in", certURL.path, "-pubkey", "-noout"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            let pem = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let base64 = pem
                .split(whereSeparator: { $0.isNewline })
                .filter { !$0.hasPrefix("-----") }
                .joined()
            let spki = try XCTUnwrap(Data(base64Encoded: base64), "PEM public key should decode to SPKI DER")
            identities.append(TestIdentity(identity: identity, certificate: certificate, certificateDER: der, spki: spki))
        }
        return Harness(directory: directory, keychain: keychain, identities: identities)
    }

    private func compareUnsigned(_ a: Data, _ b: Data) -> Int {
        let lhs = [UInt8](a)
        let rhs = [UInt8](b)
        let count = max(lhs.count, rhs.count)
        for index in 0..<count {
            let lv = index < lhs.count ? lhs[index] : 0
            let rv = index < rhs.count ? rhs[index] : 0
            if lv != rv { return lv > rv ? 1 : -1 }
        }
        return 0
    }

    private func expectedKey(spkiA: Data, spkiB: Data, timestamp: Int?) -> String {
        let concatenated: Data
        if compareUnsigned(spkiA, spkiB) > 0 {
            concatenated = spkiA + spkiB
        } else {
            concatenated = spkiB + spkiA
        }
        var input = concatenated
        if let timestamp {
            input.append(Data(String(timestamp).utf8))
        }
        let digest = SHA256.hash(data: input)
        return digest.prefix(4).map { String(format: "%02X", $0) }.joined()
    }

    private func isVerificationKeyFormat(_ key: String) -> Bool {
        key.count == 8 && key.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 70)
        }
    }

    func testV8VerificationKeyMatchesFormulaAndIsOrderIndependent() throws {
        let harness = try makeHarness(names: ["Device A", "Device B"])
        defer { harness.cleanup() }
        let a = harness.identities[0]
        let b = harness.identities[1]
        XCTAssertNotEqual(a.spki, b.spki)
        XCTAssertFalse(a.spki.isEmpty)

        let timestamp = 1_700_000_000
        let forward = VerificationKeyHelper.computeVerificationKey(
            localIdentity: a.identity,
            peerCertificate: b.certificate,
            pairTimestamp: timestamp
        )
        let reverse = VerificationKeyHelper.computeVerificationKey(
            localIdentity: b.identity,
            peerCertificate: a.certificate,
            pairTimestamp: timestamp
        )
        let expected = expectedKey(spkiA: a.spki, spkiB: b.spki, timestamp: timestamp)

        XCTAssertTrue(isVerificationKeyFormat(forward))
        XCTAssertEqual(forward, expected)
        XCTAssertEqual(forward, reverse, "SPKI order must not change the verification key")
    }

    func testTimestampAndNoTimestampBehaviorAndDeterminism() throws {
        let harness = try makeHarness(names: ["Device A", "Device B"])
        defer { harness.cleanup() }
        let a = harness.identities[0]
        let b = harness.identities[1]

        let withoutTimestamp = VerificationKeyHelper.computeVerificationKey(
            localIdentity: a.identity,
            peerCertificate: b.certificate,
            pairTimestamp: nil
        )
        let expectedV7 = expectedKey(spkiA: a.spki, spkiB: b.spki, timestamp: nil)
        XCTAssertTrue(isVerificationKeyFormat(withoutTimestamp))
        XCTAssertEqual(withoutTimestamp, expectedV7)

        let repeated = VerificationKeyHelper.computeVerificationKey(
            localIdentity: a.identity,
            peerCertificate: b.certificate,
            pairTimestamp: nil
        )
        XCTAssertEqual(withoutTimestamp, repeated, "The key computation must be deterministic")

        let timestampA = 1_700_000_001
        let timestampB = 1_700_000_002
        let withA = VerificationKeyHelper.computeVerificationKey(
            localIdentity: a.identity,
            peerCertificate: b.certificate,
            pairTimestamp: timestampA
        )
        let withB = VerificationKeyHelper.computeVerificationKey(
            localIdentity: a.identity,
            peerCertificate: b.certificate,
            pairTimestamp: timestampB
        )
        XCTAssertEqual(withA, expectedKey(spkiA: a.spki, spkiB: b.spki, timestamp: timestampA))
        XCTAssertEqual(withB, expectedKey(spkiA: a.spki, spkiB: b.spki, timestamp: timestampB))
        XCTAssertNotEqual(withA, withB, "Different pair timestamps must derive different v8 keys")
        XCTAssertNotEqual(withA, withoutTimestamp, "v8 key with timestamp differs from v7 fallback")

        let zeroTimestamp = VerificationKeyHelper.computeVerificationKey(
            localIdentity: a.identity,
            peerCertificate: b.certificate,
            pairTimestamp: 0
        )
        XCTAssertEqual(zeroTimestamp, expectedKey(spkiA: a.spki, spkiB: b.spki, timestamp: 0))
        XCTAssertNotEqual(zeroTimestamp, withoutTimestamp)
    }

    func testPeerCertificateConstructedFromDERMatchesIdentityCertificate() throws {
        let harness = try makeHarness(names: ["Device A", "Device B"])
        defer { harness.cleanup() }
        let a = harness.identities[0]
        let b = harness.identities[1]

        let rebuilt = try XCTUnwrap(SecCertificateCreateWithData(nil, b.certificateDER as CFData))
        let fromIdentity = VerificationKeyHelper.computeVerificationKey(
            localIdentity: a.identity,
            peerCertificate: b.certificate,
            pairTimestamp: 1_700_000_003
        )
        let fromDER = VerificationKeyHelper.computeVerificationKey(
            localIdentity: a.identity,
            peerCertificate: rebuilt,
            pairTimestamp: 1_700_000_003
        )
        XCTAssertEqual(fromIdentity, fromDER)
        XCTAssertTrue(isVerificationKeyFormat(fromDER))
    }
}
