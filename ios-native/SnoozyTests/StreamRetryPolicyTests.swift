import XCTest
@testable import Snoozy

final class StreamRetryPolicyTests: XCTestCase {
    func testTimeoutIsRetryable() {
        XCTAssertTrue(StreamRetryPolicy.isRetryable(StreamingError.streamResolutionTimedOut))
    }

    func testExpiredTokenStatusIsRetryable() {
        XCTAssertTrue(StreamRetryPolicy.isRetryable(StreamingError.httpStatus(403)))
        XCTAssertTrue(StreamRetryPolicy.isRetryable(StreamingError.httpStatus(429)))
        XCTAssertTrue(StreamRetryPolicy.isRetryable(StreamingError.httpStatus(503)))
    }

    func testClientErrorStatusIsNotRetryable() {
        XCTAssertFalse(StreamRetryPolicy.isRetryable(StreamingError.httpStatus(404)))
    }

    func testDeterministicErrorsAreNotRetried() {
        XCTAssertFalse(StreamRetryPolicy.isRetryable(StreamingError.decodingFailed))
        XCTAssertFalse(StreamRetryPolicy.isRetryable(StreamingError.invalidURL))
        XCTAssertFalse(StreamRetryPolicy.isRetryable(StreamingError.notConfigured("No resolver")))
        XCTAssertFalse(StreamRetryPolicy.isRetryable(CancellationError()))
    }

    func testNetworkLossIsRetryable() {
        XCTAssertTrue(StreamRetryPolicy.isRetryable(URLError(.networkConnectionLost)))
        XCTAssertTrue(StreamRetryPolicy.isRetryable(URLError(.timedOut)))
        XCTAssertFalse(StreamRetryPolicy.isRetryable(URLError(.badURL)))
    }

    func testBackoffGrowsWithAttempts() {
        let first = StreamRetryPolicy.delayBeforeRetry(attempt: 1)
        let second = StreamRetryPolicy.delayBeforeRetry(attempt: 2)
        XCTAssertLessThan(first, second)
    }

    func testOfflineCopyWinsOverTheError() {
        let message = StreamRetryPolicy.userMessage(
            for: StreamingError.httpStatus(500),
            isOffline: true
        )
        XCTAssertEqual(message, "You're offline. Downloaded songs still play.")
    }

    func testDeclinedStreamTellsTheUserWhatToDo() {
        XCTAssertEqual(
            StreamRetryPolicy.userMessage(for: StreamingError.httpStatus(403), isOffline: false),
            "YouTube Music declined this stream. Try another track."
        )
    }

    func testUnknownErrorStillReadsAsEnglish() {
        struct Weird: Error {}
        XCTAssertEqual(
            StreamRetryPolicy.userMessage(for: Weird(), isOffline: false),
            "Couldn't play this track. Try again."
        )
    }
}
