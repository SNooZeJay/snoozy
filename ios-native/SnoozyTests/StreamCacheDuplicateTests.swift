import Foundation
import XCTest
@testable import Snoozy

/// Counts stubbed network requests so duplicate-download behavior is
/// asserted against the cache, not against timing.
private enum StubCounter {
    private static let lock = NSLock()
    private static var count = 0

    static var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    static func reset() {
        lock.lock()
        count = 0
        lock.unlock()
    }

    static func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

private final class StubAudioProtocol: URLProtocol {
    static let payload = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70] + Array(repeating: 0x41, count: 256))

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "example.invalid"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        StubCounter.increment()
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "audio/mp4", "Content-Length": "\(Self.payload.count)"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.payload)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class StreamCacheDuplicateTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        StubCounter.reset()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StreamCacheTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeCache() -> StreamCache {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubAudioProtocol.self]
        return StreamCache(directory: directory, session: URLSession(configuration: configuration))
    }

    func testConcurrentDownloadsForSameTrackShareOneFetch() async throws {
        let cache = makeCache()
        let url = try XCTUnwrap(URL(string: "https://example.invalid/track.mp4?sig=abc"))

        async let first = cache.localFile(for: url, identifier: "youTube:video1")
        async let second = cache.localFile(for: url, identifier: "youTube:video1")
        let results = try await [first, second]

        XCTAssertEqual(results[0], results[1])
        XCTAssertEqual(StubCounter.value, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: results[0].path))
    }

    func testCachedTrackSkipsNetworkOnLaterCalls() async throws {
        let cache = makeCache()
        let url = try XCTUnwrap(URL(string: "https://example.invalid/track.mp4?sig=abc"))

        let first = try await cache.localFile(for: url, identifier: "youTube:video1")
        let refreshedURL = try XCTUnwrap(URL(string: "https://example.invalid/track.mp4?sig=rotated"))
        let second = try await cache.localFile(for: refreshedURL, identifier: "youTube:video1")

        XCTAssertEqual(first, second)
        XCTAssertEqual(StubCounter.value, 1)
    }
}
