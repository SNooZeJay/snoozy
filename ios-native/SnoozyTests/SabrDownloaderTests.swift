import XCTest
@testable import Snoozy

final class SabrDownloaderTests: XCTestCase {
    func testProtoVarintAndLengthDelimitedRoundTrip() {
        let body = SabrProto.varintField(1, 300) + SabrProto.bytesField(2, Data([1, 2, 3]))
        let fields = SabrProtoReader.parse(body)
        XCTAssertEqual(SabrProtoReader.firstVarint(fields, 1), 300)
        XCTAssertEqual(SabrProtoReader.firstBytes(fields, 2), Data([1, 2, 3]))
    }

    func testUMPParserUsedAcrossChunkBoundaries() {
        var parser = UMPParser()
        // Part 21 (MEDIA), payload "ABC", split inside the payload.
        XCTAssertTrue(parser.feed(Data([21, 3, 65])).isEmpty)
        let parts = parser.feed(Data([66, 67]))
        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(parts.first?.id, 21)
        XCTAssertEqual(parts.first?.data, Data([65, 66, 67]))
    }

    func testUMPParserTwoByteVarintLengths() {
        // Type 128 encodes as [0x80, 0x02]: (0 & 0x3F) | (2 << 6) = 128.
        // Size 200 is in the 3-byte range (< 224): [0xC8, 0x06, 0x00] gives
        // (0xC8 & 0x1F) | (6 << 5) | (0 << 13) = 8 + 192 = 200.
        var parser = UMPParser()
        let payload = Data(repeating: 7, count: 200)
        let parts = parser.feed(Data([0x80, 0x02, 0xC8, 0x06, 0x00]) + payload)
        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(parts.first?.id, 128)
        XCTAssertEqual(parts.first?.data.count, 200)
    }
}
