import XCTest

final class NetworkPacketTests: XCTestCase {
    private func intValue(_ value: Any?) -> Int64? {
        if let value = value as? Int64 { return value }
        if let value = value as? Int { return Int64(value) }
        return nil
    }

    func testRoundTripPreservesAllFieldsAndNestedBody() throws {
        var packet = NetworkPacket(type: "kdeconnect.share.request", body: [
            "filename": AnyCodable("report.pdf"),
            "size": AnyCodable(Int64(4096)),
            "progress": AnyCodable(1.5),
            "flag": AnyCodable(true),
            "items": AnyCodable(["a", "b"]),
            "nested": AnyCodable(["key": Int64(7)])
        ])
        packet.id = 987_654_321
        packet.payloadSize = 4096
        packet.payloadTransferInfo = [
            "port": AnyCodable(1717),
            "host": AnyCodable("192.168.1.10")
        ]

        let data = try XCTUnwrap(packet.serialize())
        XCTAssertEqual(data.last, 0x0A)
        let decoded = try XCTUnwrap(NetworkPacket.deserialize(from: data))

        XCTAssertEqual(decoded.id, packet.id)
        XCTAssertEqual(decoded.type, packet.type)
        XCTAssertEqual(decoded.payloadSize, 4096)
        XCTAssertEqual(intValue(decoded.payloadTransferInfo?["port"]?.value), 1717)
        XCTAssertEqual(decoded.payloadTransferInfo?["host"]?.value as? String, "192.168.1.10")
        XCTAssertEqual(decoded.body["filename"]?.value as? String, "report.pdf")
        XCTAssertEqual(intValue(decoded.body["size"]?.value), 4096)
        XCTAssertEqual(decoded.body["progress"]?.value as? Double, 1.5)
        XCTAssertEqual(decoded.body["flag"]?.value as? Bool, true)
        XCTAssertEqual(decoded.body["items"]?.value as? [String], ["a", "b"])
        let nested = try XCTUnwrap(decoded.body["nested"]?.value as? [String: Any])
        XCTAssertEqual(intValue(nested["key"]), 7)
    }

    func testDecodeToleratesNumericAndStringIdentifiers() throws {
        let numeric = try XCTUnwrap(NetworkPacket.deserialize(from: Data(#"{"id":12345,"type":"kdeconnect.ping"}"#.utf8)))
        XCTAssertEqual(numeric.id, 12_345)
        XCTAssertEqual(numeric.type, "kdeconnect.ping")
        XCTAssertTrue(numeric.body.isEmpty)

        let stringNumeric = try XCTUnwrap(NetworkPacket.deserialize(from: Data(#"{"id":"4567890123","type":"kdeconnect.ping"}"#.utf8)))
        XCTAssertEqual(stringNumeric.id, 4_567_890_123)

        let lowerBound = Date().timeIntervalSince1970 * 1000
        let invalidString = try XCTUnwrap(NetworkPacket.deserialize(from: Data(#"{"id":"not-a-number","type":"kdeconnect.ping"}"#.utf8)))
        XCTAssertGreaterThanOrEqual(invalidString.id, Int64(lowerBound))

        let missing = try XCTUnwrap(NetworkPacket.deserialize(from: Data(#"{"type":"kdeconnect.ping"}"#.utf8)))
        XCTAssertGreaterThanOrEqual(missing.id, Int64(lowerBound))
    }

    func testDecodeKeepsBooleanAndIntegerTypesDistinct() throws {
        let json = #"{"id":1,"type":"x","body":{"zero":0,"one":1,"true":true,"false":false,"text":"1"}}"#
        let packet = try XCTUnwrap(NetworkPacket.deserialize(from: Data(json.utf8)))
        XCTAssertEqual(intValue(packet.body["zero"]?.value), 0)
        XCTAssertEqual(intValue(packet.body["one"]?.value), 1)
        XCTAssertEqual(packet.body["true"]?.value as? Bool, true)
        XCTAssertEqual(packet.body["false"]?.value as? Bool, false)
        XCTAssertEqual(packet.body["text"]?.value as? String, "1")
        XCTAssertNil(packet.body["zero"]?.value as? Bool)
    }

    func testAppendsNewlineAndAcceptsTrailingWhitespace() throws {
        let packet = NetworkPacket(type: "kdeconnect.ping")
        let data = try XCTUnwrap(packet.serialize())
        XCTAssertEqual(data.last, 0x0A)
        XCTAssertNotNil(NetworkPacket.deserialize(from: data))
        XCTAssertNotNil(NetworkPacket.deserialize(from: data.dropLast()))
    }

    func testRejectsMalformedPackets() {
        XCTAssertNil(NetworkPacket.deserialize(from: Data()))
        XCTAssertNil(NetworkPacket.deserialize(from: Data("not json".utf8)))
        XCTAssertNil(NetworkPacket.deserialize(from: Data("[]".utf8)))
        XCTAssertNil(NetworkPacket.deserialize(from: Data(#"{"id":1}"#.utf8)))
        XCTAssertNil(NetworkPacket.deserialize(from: Data(#"{"id":1,"type":42}"#.utf8)))
        XCTAssertNil(NetworkPacket.deserialize(from: Data(#"{"id":1,"type":"x","body":["a"]}"#.utf8)))
        XCTAssertNil(NetworkPacket.deserialize(from: Data(#"{"id":1,"type":"x","payloadSize":"big"}"#.utf8)))
    }

    func testRejectsOversizedPacketsAndAcceptsBoundarySize() throws {
        let oversized = Data(repeating: 0x20, count: 131_073)
        XCTAssertNil(NetworkPacket.deserialize(from: oversized))

        let packet = NetworkPacket(type: "kdeconnect.ping")
        let serialized = try XCTUnwrap(packet.serialize())
        let padded = serialized + Data(repeating: 0x20, count: 131_072 - serialized.count)
        XCTAssertEqual(padded.count, 131_072)
        XCTAssertNotNil(NetworkPacket.deserialize(from: padded))
    }

    func testDecodedIdentityTcpPortParsesFromInt64AnyCodable() throws {
        let json = #"{"id":7,"type":"kdeconnect.identity","body":{"deviceId":"phone","deviceName":"Pixel","deviceType":"phone","tcpPort":1717}}"#
        let packet = try XCTUnwrap(NetworkPacket.deserialize(from: Data(json.utf8)))
        // JSONDecoder produces Int64 for AnyCodable integers.
        XCTAssertTrue(packet.body["tcpPort"]?.value is Int64)
        XCTAssertEqual(IdentityFieldParser.parsePort(packet.body["tcpPort"]?.value), 1717)
        let stringJSON = #"{"id":7,"type":"kdeconnect.identity","body":{"tcpPort":"1718"}}"#
        let stringPacket = try XCTUnwrap(NetworkPacket.deserialize(from: Data(stringJSON.utf8)))
        XCTAssertEqual(IdentityFieldParser.parsePort(stringPacket.body["tcpPort"]?.value), 1718)
        let doubleJSON = #"{"id":7,"type":"kdeconnect.identity","body":{"tcpPort":1719.0}}"#
        let doublePacket = try XCTUnwrap(NetworkPacket.deserialize(from: Data(doubleJSON.utf8)))
        XCTAssertEqual(IdentityFieldParser.parsePort(doublePacket.body["tcpPort"]?.value), 1719)
    }

    func testPairPacketCarriesTimestampRoundTrip() throws {
        let packet = NetworkPacket.pairPacket(pair: true, timestamp: 1_700_000_000)
        XCTAssertEqual(packet.type, "kdeconnect.pair")
        let data = try XCTUnwrap(packet.serialize())
        let decoded = try XCTUnwrap(NetworkPacket.deserialize(from: data))
        XCTAssertEqual(decoded.body["pair"]?.value as? Bool, true)
        XCTAssertEqual(intValue(decoded.body["timestamp"]?.value), 1_700_000_000)
    }

    func testAnyCodableHandlesAllSupportedTypes() {
        let values: [AnyCodable] = [
            AnyCodable(true),
            AnyCodable(Int8(1)),
            AnyCodable(Int16(2)),
            AnyCodable(Int32(3)),
            AnyCodable(Int64(4)),
            AnyCodable(UInt(5)),
            AnyCodable(UInt8(6)),
            AnyCodable(UInt16(7)),
            AnyCodable(UInt32(8)),
            AnyCodable(UInt64(9)),
            AnyCodable(Float(1.25)),
            AnyCodable(Double(2.5)),
            AnyCodable("text"),
            AnyCodable([1, "two"]),
            AnyCodable(["k": 3])
        ]
        let data = try? JSONEncoder().encode(values.map { AnyCodable($0.value) })
        XCTAssertNotNil(data)
        let decoded = try? JSONDecoder().decode([AnyCodable].self, from: XCTUnwrap(data))
        XCTAssertEqual(decoded?.count, values.count)
        XCTAssertEqual(decoded?.first?.value as? Bool, true)
        XCTAssertEqual(decoded?[1].value as? Int64, 1)
        XCTAssertEqual(decoded?[5].value as? Int64, 5)
        XCTAssertEqual(decoded?[10].value as? Double, 1.25)
        XCTAssertEqual(decoded?[12].value as? String, "text")
    }
}
