import XCTest
@testable import Snoozy

final class LyricsEngineTests: XCTestCase {
    func testParseSyncedLrcAndResolveActiveLine() {
        let lrc = """
        [ti:Nikes]
        [ar:Frank Ocean]
        [00:12.50]These bitches want Nikes
        [00:16.00]They looking for a check
        [00:20.25]Tell em it ain't likely
        """
        let parsed = LyricsEngine.parseLrc(lrc)
        XCTAssertTrue(parsed.isSynced)
        XCTAssertEqual(parsed.lines.count, 3)
        XCTAssertEqual(parsed.lines[0].timeSeconds, 12.50)
        XCTAssertEqual(LyricsEngine.activeLineIndex(lyrics: parsed, positionSeconds: 10.0), nil)
        XCTAssertEqual(LyricsEngine.activeLineIndex(lyrics: parsed, positionSeconds: 13.0), 0)
        XCTAssertEqual(LyricsEngine.activeLineIndex(lyrics: parsed, positionSeconds: 17.5), 1)
        XCTAssertEqual(LyricsEngine.activeLineIndex(lyrics: parsed, positionSeconds: 17.5, offsetSeconds: 2.0), 0)
    }

    func testOffsetHeaderShiftsAllTimestamps() {
        let lrc = """
        [offset:+500]
        [00:10.00]First
        [00:12.00]Second
        """
        let parsed = LyricsEngine.parseLrc(lrc)
        XCTAssertEqual(parsed.lines[0].timeSeconds ?? -1, 10.5, accuracy: 0.001)
        XCTAssertEqual(parsed.lines[1].timeSeconds ?? -1, 12.5, accuracy: 0.001)
        XCTAssertEqual(LyricsEngine.activeLineIndex(lyrics: parsed, positionSeconds: 10.4), nil)
        XCTAssertEqual(LyricsEngine.activeLineIndex(lyrics: parsed, positionSeconds: 11.0), 0)

        let negative = """
        [offset:-2000]
        [00:10.00]First
        """
        let shifted = LyricsEngine.parseLrc(negative)
        XCTAssertEqual(shifted.lines.first?.timeSeconds ?? -1, 8.0, accuracy: 0.001)
    }

    func testMultipleTimestampsOnOneLineRepeatTheLyric() {
        let lrc = """
        [00:05.00][00:30.00]Chorus line
        [00:10.00]Verse line
        """
        let parsed = LyricsEngine.parseLrc(lrc)
        XCTAssertEqual(parsed.lines.count, 3)
        XCTAssertEqual(parsed.lines.map(\.text), ["Chorus line", "Verse line", "Chorus line"])
        XCTAssertEqual(parsed.lines[0].timeSeconds ?? -1, 5.0, accuracy: 0.001)
        XCTAssertEqual(parsed.lines[1].timeSeconds ?? -1, 10.0, accuracy: 0.001)
        XCTAssertEqual(parsed.lines[2].timeSeconds ?? -1, 30.0, accuracy: 0.001)
    }

    func testEnhancedWordTagsParseWordTimings() {
        let lrc = """
        [00:10.00]<00:10.00>Hello <00:10.50>world <00:11.00>again
        [00:14.00]Next line
        """
        let parsed = LyricsEngine.parseLrc(lrc)
        let first = parsed.lines[0]
        XCTAssertEqual(first.text, "Hello world again")
        XCTAssertEqual(first.words.count, 3)
        XCTAssertEqual(first.words.map(\.text), ["Hello", "world", "again"])
        XCTAssertEqual(first.words[0].timeSeconds, 10.0, accuracy: 0.001)
        XCTAssertEqual(first.words[1].timeSeconds, 10.5, accuracy: 0.001)
        XCTAssertEqual(first.words[2].timeSeconds, 11.0, accuracy: 0.001)
        XCTAssertTrue(parsed.lines[1].words.isEmpty)

        XCTAssertNil(LyricsEngine.activeWordIndex(words: first.words, positionSeconds: 9.5))
        XCTAssertEqual(LyricsEngine.activeWordIndex(words: first.words, positionSeconds: 10.2), 0)
        XCTAssertEqual(LyricsEngine.activeWordIndex(words: first.words, positionSeconds: 10.7), 1)
        XCTAssertEqual(LyricsEngine.activeWordIndex(words: first.words, positionSeconds: 13.9), 2)
    }

    func testWordTagsShiftWithOffsetHeader() {
        let lrc = """
        [offset:+1000]
        [00:10.00]<00:10.00>Shifted <00:11.00>words
        """
        let parsed = LyricsEngine.parseLrc(lrc)
        XCTAssertEqual(parsed.lines.first?.timeSeconds ?? -1, 11.0, accuracy: 0.001)
        XCTAssertEqual(parsed.lines.first?.words.first?.timeSeconds ?? -1, 11.0, accuracy: 0.001)
        XCTAssertEqual(parsed.lines.first?.words.last?.timeSeconds ?? -1, 12.0, accuracy: 0.001)
    }

    func testActiveLineIndexBinarySearchBoundaries() {
        let lrc = """
        [00:01.00]One
        [00:02.00]Two
        [00:03.00]Three
        [00:04.00]Four
        [00:05.00]Five
        """
        let parsed = LyricsEngine.parseLrc(lrc)
        XCTAssertNil(LyricsEngine.activeLineIndex(lyrics: parsed, positionSeconds: 0.5))
        XCTAssertEqual(LyricsEngine.activeLineIndex(lyrics: parsed, positionSeconds: 1.0), 0)
        XCTAssertEqual(LyricsEngine.activeLineIndex(lyrics: parsed, positionSeconds: 2.5), 1)
        XCTAssertEqual(LyricsEngine.activeLineIndex(lyrics: parsed, positionSeconds: 100.0), 4)
        XCTAssertNil(LyricsEngine.activeWordIndex(words: [], positionSeconds: 3.0))
    }
}
