import XCTest
@testable import Snoozy

final class LRCLibLyricsProviderTests: XCTestCase {
    func testSyncedLyricsParse() throws {
        let lyrics = try XCTUnwrap(
            LRCLibLyricsProvider.parse([
                "syncedLyrics": "[00:12.34]First line\n[00:16.00]Second line"
            ])
        )

        XCTAssertTrue(lyrics.isSynced)
        XCTAssertEqual(lyrics.sourceLabel, "LRCLIB")
        XCTAssertEqual(lyrics.lines.map(\.text), ["First line", "Second line"])
        XCTAssertEqual(lyrics.lines.first?.timeSeconds ?? -1, 12.34, accuracy: 0.001)
    }

    func testPlainLyricsParse() throws {
        let lyrics = try XCTUnwrap(
            LRCLibLyricsProvider.parse([
                "syncedLyrics": "",
                "plainLyrics": "First line\n\nSecond line"
            ])
        )

        XCTAssertFalse(lyrics.isSynced)
        XCTAssertEqual(lyrics.lines.map(\.text), ["First line", "Second line"])
    }

    func testEmptyRecordReturnsNil() {
        XCTAssertNil(LRCLibLyricsProvider.parse([:]))
        XCTAssertNil(LRCLibLyricsProvider.parse(["syncedLyrics": "", "plainLyrics": ""]))
    }
}
