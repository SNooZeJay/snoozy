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

    private func makeTrack(title: String = "One More Time", artist: String = "Daft Punk", duration: Double = 320) -> Track {
        Track(
            id: "youTube:test1",
            title: title,
            artist: artist,
            album: "Discovery",
            duration: duration,
            relativePath: "Streams/youTube",
            artworkPath: nil,
            addedAt: 1,
            onlineProvider: .youTube,
            onlineID: "test1"
        )
    }

    func testBestMatchPrefersSyncedStudioVersion() {
        let live: [String: Any] = [
            "trackName": "One More Time (Live)",
            "artistName": "Daft Punk",
            "duration": NSNumber(value: 480),
            "syncedLyrics": "[00:01.00]Live line",
            "plainLyrics": ""
        ]
        let studioPlain: [String: Any] = [
            "trackName": "One More Time",
            "artistName": "Daft Punk",
            "duration": NSNumber(value: 320),
            "syncedLyrics": "",
            "plainLyrics": "Studio line"
        ]
        let studioSynced: [String: Any] = [
            "trackName": "One More Time",
            "artistName": "Daft Punk",
            "duration": NSNumber(value: 321),
            "syncedLyrics": "[00:05.00]Synced studio line",
            "plainLyrics": ""
        ]

        let best = LRCLibLyricsProvider.bestMatch(
            in: [live, studioPlain, studioSynced],
            for: makeTrack()
        )

        XCTAssertEqual(best?["syncedLyrics"] as? String, "[00:05.00]Synced studio line")
    }

    func testBestMatchRejectsWrongArtistAndWrongVersion() {
        let wrongArtist: [String: Any] = [
            "trackName": "One More Time",
            "artistName": "Someone Else",
            "duration": NSNumber(value: 320),
            "syncedLyrics": "[00:01.00]Wrong artist",
            "plainLyrics": ""
        ]
        let wrongVersion: [String: Any] = [
            "trackName": "One More Time",
            "artistName": "Daft Punk",
            "duration": NSNumber(value: 300),
            "syncedLyrics": "[00:01.00]Acoustic version",
            "plainLyrics": ""
        ]

        let best = LRCLibLyricsProvider.bestMatch(
            in: [wrongArtist, wrongVersion],
            for: makeTrack()
        )

        XCTAssertNil(best)
    }

    func testBestMatchNormalizesFeaturedArtistTitles() {
        let candidate: [String: Any] = [
            "trackName": "One More Time (feat. Romanthony)",
            "artistName": "Daft Punk",
            "duration": NSNumber(value: 320),
            "syncedLyrics": "[00:02.00]Line",
            "plainLyrics": ""
        ]

        let best = LRCLibLyricsProvider.bestMatch(in: [candidate], for: makeTrack())

        XCTAssertNotNil(best)
    }
}
