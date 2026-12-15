import XCTest

final class ContactsTests: XCTestCase {
    func testPhoneNumberNormalizationParsingAndMatchingKeys() {
        XCTAssertEqual(ContactsPhoneNumber.normalize("+34 612-345.678"), "34612345678")
        XCTAssertEqual(ContactsPhoneNumber.normalize("(555) 010/1234"), "5550101234")
        XCTAssertEqual(ContactsPhoneNumber.normalize(" 00 34 612 345 678 "), "34612345678")
        XCTAssertEqual(ContactsPhoneNumber.normalize("0044 20 7946 0958"), "442079460958")
        XCTAssertEqual(ContactsPhoneNumber.normalize("000"), "0")
        XCTAssertNil(ContactsPhoneNumber.normalize(""))
        XCTAssertNil(ContactsPhoneNumber.normalize("   "))
        XCTAssertNil(ContactsPhoneNumber.normalize("abc123"))
        XCTAssertNil(ContactsPhoneNumber.normalize("+"))
        XCTAssertNil(ContactsPhoneNumber.normalize("+34+612"))
        XCTAssertNil(ContactsPhoneNumber.normalize("--"))

        XCTAssertTrue(ContactsPhoneNumber.isPhoneNumberLike("612345678"))
        XCTAssertTrue(ContactsPhoneNumber.isPhoneNumberLike("+34 612 345 678"))
        XCTAssertFalse(ContactsPhoneNumber.isPhoneNumberLike("123456"))
        XCTAssertFalse(ContactsPhoneNumber.isPhoneNumberLike(String(repeating: "1", count: 19)))
        XCTAssertFalse(ContactsPhoneNumber.isPhoneNumberLike("Order 1234567"))

        XCTAssertEqual(ContactsPhoneNumber.matchKeys("+34 612 345 678"), ["34612345678"])
        XCTAssertEqual(ContactsPhoneNumber.matchKeys("0612345678"), ["0612345678", "612345678"])
        XCTAssertEqual(ContactsPhoneNumber.matchKeys("00042"), ["042", "42"])
        XCTAssertEqual(ContactsPhoneNumber.matchKeys("abc"), [])

        XCTAssertTrue(ContactsPhoneNumber.safeSuffixMatch("34612345678", "612345678"))
        XCTAssertTrue(ContactsPhoneNumber.safeSuffixMatch("612345678", "34612345678"))
        XCTAssertFalse(ContactsPhoneNumber.safeSuffixMatch("34612345678", "34612345678"), "Identical values are not suffix matches")
        XCTAssertFalse(ContactsPhoneNumber.safeSuffixMatch("123456", "23456"), "Short values are rejected")
        XCTAssertFalse(ContactsPhoneNumber.safeSuffixMatch("1234612345678", "612345678"), "Only up to 3 country-code digits")
        XCTAssertFalse(ContactsPhoneNumber.safeSuffixMatch("1234567890", "612345678"), "Suffix must match")
        XCTAssertFalse(ContactsPhoneNumber.safeSuffixMatch("34612345678", "0612345678"), "Leading zero shorter value is rejected")
    }

    func testPhoneIndexExactSuffixAmbiguityAndUnknownFallback() {
        let index = ContactsPhoneIndex(contacts: [
            (name: " Alice ", phoneNumbers: ["+34 612 345 678", "+1 555 010 1234"]),
            (name: "Bob", phoneNumbers: ["555-019-0000"]),
            (name: "Duplicate A", phoneNumbers: ["+44 20 7946 0000"]),
            (name: "Duplicate B", phoneNumbers: ["+44 20 7946 0000"]),
            (name: "   ", phoneNumbers: ["+34 600 000 000"]),
            (name: "NoPhone", phoneNumbers: [])
        ])
        XCTAssertEqual(index.displayName(for: "+34 612 345 678"), "Alice")
        XCTAssertEqual(index.displayName(for: "612 345 678"), "Alice")
        XCTAssertEqual(index.displayName(for: "+1 (555) 010-1234"), "Alice")
        XCTAssertEqual(index.displayName(for: "5550190000"), "Bob")
        XCTAssertEqual(index.displayName(for: "555-019-0000"), "Bob")
        XCTAssertNil(index.displayName(for: "+44 20 7946 0000"), "Ambiguous contacts never guess a name")
        XCTAssertNil(index.displayName(for: "+34 699 999 999"))
        XCTAssertNil(index.displayName(for: "Order 1234567"))
        XCTAssertNil(index.displayName(for: ""))
        XCTAssertNil(index.displayName(for: "1234"), "Too short for matching")
        XCTAssertNil(index.displayName(for: "+34 600 000 000"), "Empty display names are ignored")

        let suffixIndex = ContactsPhoneIndex(contacts: [
            (name: "Suffix Match", phoneNumbers: ["+34612345678"])
        ])
        XCTAssertEqual(suffixIndex.displayName(for: "612345678"), "Suffix Match")
        XCTAssertNil(suffixIndex.displayName(for: "712345678"))

        let ambiguousSuffix = ContactsPhoneIndex(contacts: [
            (name: "One", phoneNumbers: ["+34612345678"]),
            (name: "Two", phoneNumbers: ["+52612345678"])
        ])
        XCTAssertNil(ambiguousSuffix.displayName(for: "612345678"))
    }

    func testSnapshotBuilderTimestampsHashesAndLookups() {
        let snapshotA = ContactsSnapshotBuilder.build(contacts: [
            ContactsRawContact(uid: " uid-2 ", vcard: "BEGIN:VCARD\nFN:Alice\nEND:VCARD", displayName: " Alice ", phoneNumbers: ["+34 612 345 678"]),
            ContactsRawContact(uid: "uid-1", vcard: "BEGIN:VCARD\nFN:Bob\nEND:VCARD", displayName: "Bob", phoneNumbers: ["555-010-1234"]),
            ContactsRawContact(uid: "uid-1", vcard: "duplicate ignored", displayName: "Dup", phoneNumbers: []),
            ContactsRawContact(uid: "  ", vcard: "ignored", displayName: "NoUID", phoneNumbers: []),
            ContactsRawContact(uid: "uid-empty", vcard: "", displayName: "NoVCard", phoneNumbers: [])
        ], nowMillis: 1000)
        XCTAssertEqual(snapshotA.entries.map(\.uid), ["uid-1", "uid-2"])
        XCTAssertEqual(snapshotA.timestampsByUID, ["uid-1": 1000, "uid-2": 1000])
        XCTAssertEqual(snapshotA.entries[1].displayName, "Alice")
        XCTAssertEqual(snapshotA.timestampsByUID.count, 2)
        XCTAssertEqual(snapshotA.vcardsByUID["uid-1"], "BEGIN:VCARD\nFN:Bob\nEND:VCARD")
        XCTAssertEqual(snapshotA.displayName(forPhoneNumber: "612 345 678"), "Alice")
        XCTAssertEqual(snapshotA.uidTimestamps(), [
            ContactsUIDTimestamp(uid: "uid-1", timestamp: 1000),
            ContactsUIDTimestamp(uid: "uid-2", timestamp: 1000)
        ])
        XCTAssertEqual(snapshotA.vCardEntries(forUIDs: ["uid-2", "missing"]), [
            ContactsVCardEntry(uid: "uid-2", vcard: "BEGIN:VCARD\nFN:Alice\nEND:VCARD")
        ])
        let hash = ContactsSnapshotBuilder.contentHash(for: "BEGIN:VCARD\nFN:Bob\nEND:VCARD")
        XCTAssertEqual(hash.count, 64)
        XCTAssertEqual(snapshotA.entries[0].contentHash, hash)
        XCTAssertEqual(snapshotA.entries[0].contentHash, ContactsSnapshotBuilder.contentHash(for: "BEGIN:VCARD\nFN:Bob\nEND:VCARD"))

        let previous = ContactsSnapshotBuilder.previousRecords(from: snapshotA)
        XCTAssertEqual(previous["uid-1"]?.timestamp, 1000)
        let snapshotB = ContactsSnapshotBuilder.build(contacts: [
            ContactsRawContact(uid: "uid-1", vcard: "BEGIN:VCARD\nFN:Bob\nEND:VCARD", displayName: "Bob", phoneNumbers: ["555-010-1234"]),
            ContactsRawContact(uid: "uid-2", vcard: "BEGIN:VCARD\nFN:Alice Updated\nEND:VCARD", displayName: "Alice Updated", phoneNumbers: ["+34 612 345 678"])
        ], previous: previous, nowMillis: 500)
        XCTAssertEqual(snapshotB.timestampsByUID["uid-1"], 1000, "Unchanged content keeps its timestamp even with an older clock")
        XCTAssertEqual(snapshotB.timestampsByUID["uid-2"], 1001, "Changed content advances beyond previous timestamp")

        let snapshotC = ContactsSnapshotBuilder.build(contacts: [
            ContactsRawContact(uid: "uid-1", vcard: "BEGIN:VCARD\nFN:Bob\nEND:VCARD", displayName: "Bob", phoneNumbers: [])
        ], previous: previous, nowMillis: 5000)
        XCTAssertEqual(snapshotC.timestampsByUID["uid-1"], 1000)
        XCTAssertTrue(ContactsSnapshot.empty.entries.isEmpty)
        XCTAssertNil(ContactsSnapshot.empty.displayName(forPhoneNumber: "612345678"))
    }

    func testContactsPacketCodecShapesAndResponses() {
        XCTAssertEqual(ContactsPacketCodec.parseRequestedUIDs(body: ["uids": [" uid-1 ", "uid-1", "", 42, "uid-2"]]), ["uid-1", "42", "uid-2"])
        XCTAssertEqual(ContactsPacketCodec.parseRequestedUIDs(body: ["uids": ["uid-1"], "other": "value"]), ["uid-1"])
        XCTAssertEqual(ContactsPacketCodec.parseRequestedUIDs(body: ["first": 1, "second": "ignored"]), ["first", "second"])
        XCTAssertEqual(ContactsPacketCodec.parseRequestedUIDs(body: ["uids": ["a": "x", "b": "y"]]), ["a", "b"])
        XCTAssertEqual(ContactsPacketCodec.parseRequestedUIDs(body: ["uids": 7]), ["7"])

        let flatTimestamps = ContactsPacketCodec.parseUIDTimestamps(body: [
            "uids": ["uid-1", "uid-2", "uid-missing"],
            "uid-1": 100,
            "uid-2": "200",
            "dt": 300
        ])
        XCTAssertEqual(flatTimestamps, [
            ContactsUIDTimestamp(uid: "uid-1", timestamp: 100),
            ContactsUIDTimestamp(uid: "uid-2", timestamp: 200)
        ])
        let nestedTimestamps = ContactsPacketCodec.parseUIDTimestamps(body: [
            "uids": ["uid-1", "uid-2"],
            "timestamps": ["uid-1": 100, "uid-2": 200]
        ])
        XCTAssertEqual(nestedTimestamps, flatTimestamps)
        let alignedTimestamps = ContactsPacketCodec.parseUIDTimestamps(body: [
            "uids": ["uid-1", "uid-2"],
            "timestamps": [100, "200", "bad"]
        ])
        XCTAssertEqual(alignedTimestamps, flatTimestamps)
        let dictEntries = ContactsPacketCodec.parseUIDTimestamps(body: [
            "timestamps": [
                ["uid": "uid-1", "timestamp": 100],
                ["id": "uid-2", "value": "200"]
            ]
        ])
        XCTAssertEqual(dictEntries, flatTimestamps)
        let flatWithoutUIDs = ContactsPacketCodec.parseUIDTimestamps(body: [
            "uid-2": 20,
            "uid-1": 10,
            "bad": true
        ])
        XCTAssertEqual(flatWithoutUIDs, [
            ContactsUIDTimestamp(uid: "uid-1", timestamp: 10),
            ContactsUIDTimestamp(uid: "uid-2", timestamp: 20)
        ])
        XCTAssertTrue(ContactsPacketCodec.parseUIDTimestamps(body: [:]).isEmpty)

        let vcardA = "BEGIN:VCARD\nFN:Alice\nEND:VCARD"
        let vcardB = "BEGIN:VCARD\nFN:Bob\nEND:VCARD"
        XCTAssertEqual(ContactsPacketCodec.parseVCards(body: [
            "uids": ["uid-1", "uid-2"],
            "uid-1": vcardA,
            "uid-2": ["vcard": vcardB]
        ]), [
            ContactsVCardEntry(uid: "uid-1", vcard: vcardA),
            ContactsVCardEntry(uid: "uid-2", vcard: vcardB)
        ])
        XCTAssertEqual(ContactsPacketCodec.parseVCards(body: [
            "vcards": ["uid-1": vcardA, "uid-2": ["data": vcardB]]
        ]), [
            ContactsVCardEntry(uid: "uid-1", vcard: vcardA),
            ContactsVCardEntry(uid: "uid-2", vcard: vcardB)
        ])
        XCTAssertEqual(ContactsPacketCodec.parseVCards(body: [
            "uids": ["uid-1", "uid-2"],
            "vcards": [vcardA, ["uid": "uid-2", "value": vcardB]]
        ]), [
            ContactsVCardEntry(uid: "uid-1", vcard: vcardA),
            ContactsVCardEntry(uid: "uid-2", vcard: vcardB)
        ])
        XCTAssertEqual(ContactsPacketCodec.parseVCards(body: [
            "flat-1": vcardA,
            "flat-2": ["vcard": "   "]
        ]), [ContactsVCardEntry(uid: "flat-1", vcard: vcardA)])

        let timestampEntries = [
            ContactsUIDTimestamp(uid: "uid-2", timestamp: 200),
            ContactsUIDTimestamp(uid: "uid-1", timestamp: 100),
            ContactsUIDTimestamp(uid: "uid-1", timestamp: 999),
            ContactsUIDTimestamp(uid: "", timestamp: 1)
        ]
        let flatResponse = ContactsPacketCodec.responseUIDsTimestampsBody(entries: timestampEntries)
        XCTAssertEqual(flatResponse["uids"] as? [String], ["uid-1", "uid-2"])
        XCTAssertEqual(flatResponse["uid-1"] as? Int64, 999)
        XCTAssertEqual(flatResponse["uid-2"] as? Int64, 200)
        let nestedResponse = ContactsPacketCodec.responseUIDsTimestampsBody(entries: timestampEntries, nested: true)
        XCTAssertEqual(nestedResponse["uids"] as? [String], ["uid-1", "uid-2"])
        XCTAssertEqual((nestedResponse["timestamps"] as? [String: Int64])?["uid-1"], 999)

        let vcardEntries = [
            ContactsVCardEntry(uid: "uid-2", vcard: vcardB),
            ContactsVCardEntry(uid: "uid-1", vcard: vcardA),
            ContactsVCardEntry(uid: "uid-1", vcard: "ignored duplicate"),
            ContactsVCardEntry(uid: "", vcard: vcardA),
            ContactsVCardEntry(uid: "empty", vcard: "   ")
        ]
        let flatVCards = ContactsPacketCodec.responseVCardsBody(entries: vcardEntries)
        XCTAssertEqual(flatVCards["uids"] as? [String], ["uid-1", "uid-2"])
        XCTAssertEqual(flatVCards["uid-1"] as? String, "ignored duplicate")
        let nestedVCards = ContactsPacketCodec.responseVCardsBody(entries: vcardEntries, nested: true)
        XCTAssertEqual((nestedVCards["vcards"] as? [String: Any])?["uid-2"] as? String, vcardB)
        XCTAssertNil((nestedVCards["vcards"] as? [String: Any])?["empty"])
    }

    func testContactsPolicyAndEnrichment() {
        for kind in [ContactsRequestKind.allUIDTimestamps, .vCards] {
            XCTAssertEqual(
                ContactsRequestPolicy.decision(isPaired: false, authorization: .authorized, request: kind),
                .ignoreUnpaired
            )
            XCTAssertEqual(
                ContactsRequestPolicy.decision(isPaired: true, authorization: .authorized, request: kind),
                .serveData
            )
            XCTAssertEqual(
                ContactsRequestPolicy.decision(isPaired: true, authorization: .notDetermined, request: kind),
                .respondEmpty,
                "Remote requests must never trigger a Contacts permission prompt"
            )
            XCTAssertEqual(
                ContactsRequestPolicy.decision(isPaired: true, authorization: .denied, request: kind),
                .respondEmpty
            )
            XCTAssertEqual(
                ContactsRequestPolicy.decision(isPaired: true, authorization: .restricted, request: kind),
                .respondEmpty
            )
        }

        let snapshot = ContactsSnapshotBuilder.build(contacts: [
            ContactsRawContact(uid: "uid-1", vcard: "BEGIN:VCARD\nFN:Alice\nEND:VCARD", displayName: "Alice", phoneNumbers: ["+34 612 345 678"])
        ], nowMillis: 1000)
        XCTAssertNil(ContactsResponsePolicy.uidTimestamps(isPaired: false, authorization: .authorized, snapshot: snapshot))
        XCTAssertEqual(ContactsResponsePolicy.uidTimestamps(isPaired: true, authorization: .denied, snapshot: snapshot), [])
        XCTAssertEqual(
            ContactsResponsePolicy.uidTimestamps(isPaired: true, authorization: .authorized, snapshot: snapshot),
            [ContactsUIDTimestamp(uid: "uid-1", timestamp: 1000)]
        )
        XCTAssertNil(ContactsResponsePolicy.vCards(requestedUIDs: ["uid-1"], isPaired: false, authorization: .authorized, snapshot: snapshot))
        XCTAssertEqual(ContactsResponsePolicy.vCards(requestedUIDs: ["uid-1"], isPaired: true, authorization: .restricted, snapshot: snapshot), [])
        XCTAssertEqual(
            ContactsResponsePolicy.vCards(requestedUIDs: ["uid-1", "missing"], isPaired: true, authorization: .authorized, snapshot: snapshot),
            [ContactsVCardEntry(uid: "uid-1", vcard: "BEGIN:VCARD\nFN:Alice\nEND:VCARD")]
        )
        XCTAssertEqual(ContactsResponsePolicy.vCards(requestedUIDs: [], isPaired: true, authorization: .authorized, snapshot: snapshot), [])
    }
}
