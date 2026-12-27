import XCTest
@testable import Snoozy

final class StreamCachePruneTests: XCTestCase {
    private func entry(_ key: String, megabytes: Int64, ageSeconds: TimeInterval) -> StreamCachePrune.Entry {
        StreamCachePrune.Entry(
            key: key,
            size: megabytes * 1024 * 1024,
            modified: Date(timeIntervalSince1970: 1000 + ageSeconds)
        )
    }

    func testUnderLimitDeletesNothing() {
        let doomed = StreamCachePrune.keysToDelete(
            entries: [entry("a", megabytes: 10, ageSeconds: 0)],
            limit: 100 * 1024 * 1024,
            keeping: nil,
            pinned: []
        )
        XCTAssertEqual(doomed, [])
    }

    func testDeletesOldestFirstUntilUnderTheLimit() {
        let doomed = StreamCachePrune.keysToDelete(
            entries: [
                entry("new", megabytes: 60, ageSeconds: 30),
                entry("old", megabytes: 60, ageSeconds: 1),
                entry("middle", megabytes: 60, ageSeconds: 10)
            ],
            limit: 100 * 1024 * 1024,
            keeping: nil,
            pinned: []
        )
        XCTAssertEqual(doomed, ["old", "middle"])
    }

    func testStopsAsSoonAsTheCacheFits() {
        let doomed = StreamCachePrune.keysToDelete(
            entries: [
                entry("old", megabytes: 40, ageSeconds: 1),
                entry("recent", megabytes: 40, ageSeconds: 10),
                entry("newest", megabytes: 40, ageSeconds: 20)
            ],
            limit: 100 * 1024 * 1024,
            keeping: nil,
            pinned: []
        )
        XCTAssertEqual(doomed, ["old"])
    }

    func testPinnedDownloadSurvivesEvenWhenItIsTheOldest() {
        let doomed = StreamCachePrune.keysToDelete(
            entries: [
                entry("pinned", megabytes: 80, ageSeconds: 0),
                entry("loose", megabytes: 80, ageSeconds: 50)
            ],
            limit: 100 * 1024 * 1024,
            keeping: nil,
            pinned: ["pinned"]
        )
        XCTAssertEqual(doomed, ["loose"])
    }

    func testPinnedOnlyCacheIsAllowedToExceedTheLimit() {
        let doomed = StreamCachePrune.keysToDelete(
            entries: [
                entry("one", megabytes: 80, ageSeconds: 0),
                entry("two", megabytes: 80, ageSeconds: 10)
            ],
            limit: 100 * 1024 * 1024,
            keeping: nil,
            pinned: ["one", "two"]
        )
        XCTAssertEqual(doomed, [])
    }

    func testFreshDownloadIsNeverDeletedToMakeRoomForItself() {
        let doomed = StreamCachePrune.keysToDelete(
            entries: [
                entry("fresh", megabytes: 90, ageSeconds: 0),
                entry("stale", megabytes: 90, ageSeconds: 20)
            ],
            limit: 100 * 1024 * 1024,
            keeping: "fresh",
            pinned: []
        )
        XCTAssertEqual(doomed, ["stale"])
    }
}
