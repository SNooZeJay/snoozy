import XCTest
@testable import Snoozy

final class SnoozyStoreTests: XCTestCase {
    private var rootURL: URL!

    override func setUpWithError() throws {
        rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnoozyStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: rootURL)
    }

    private func makeStore() throws -> (SnoozyStore, URL) {
        let support = rootURL.appendingPathComponent("Support", isDirectory: true)
        let documents = rootURL.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        let store = SnoozyStore(
            fileManager: .default,
            supportDirectory: support,
            documentsDirectory: documents
        )
        return (store, support.appendingPathComponent("snoozy-state-v1.json"))
    }

    func testCorruptStateIsBackedUpAndNotOverwritten() throws {
        let (store, storeURL) = try makeStore()
        let corrupt = Data("{ this is not valid json".utf8)
        try corrupt.write(to: storeURL, options: .atomic)

        let loaded = store.load()

        XCTAssertTrue(loaded.playlists.isEmpty)
        XCTAssertNotNil(store.recoveryNotice)

        let backups = try FileManager.default.contentsOfDirectory(
            at: storeURL.deletingLastPathComponent(),
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("snoozy-state-v1.corrupt-") }

        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: backups[0]), corrupt)

        let updated = store.update { state in
            state.playlists = [Playlist(id: "p1", name: "Keep Me", trackIds: [], createdAt: 1)]
        }

        XCTAssertEqual(updated.playlists.count, 1)
        XCTAssertEqual(try Data(contentsOf: backups[0]), corrupt)
    }

    func testUnreadableStateBlocksWritesInsteadOfOverwriting() throws {
        let (store, storeURL) = try makeStore()
        try FileManager.default.createDirectory(at: storeURL, withIntermediateDirectories: true)

        let loaded = store.load()

        XCTAssertTrue(loaded.playlists.isEmpty)
        XCTAssertNotNil(store.recoveryNotice)

        let updated = store.update { state in
            state.playlists = [Playlist(id: "p1", name: "Must Not Persist", trackIds: [], createdAt: 1)]
        }

        XCTAssertTrue(updated.playlists.isEmpty)
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: storeURL.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
    }

    func testPlaylistRemoteTrackSnapshotsRoundTrip() throws {
        let (store, _) = try makeStore()
        let remote = Track(
            id: "youTube:video1",
            title: "Online Song",
            artist: "Online Artist",
            album: "Online Album",
            duration: 200,
            relativePath: "Streams/youTube",
            artworkPath: nil,
            addedAt: 42,
            onlineProvider: .youTube,
            artworkURLString: "https://example.com/cover=w544-h544",
            onlineID: "video1"
        )
        let updated = store.update { state in
            state.playlists = [Playlist(id: "p1", name: "Mixed", trackIds: [remote.id], createdAt: 1)]
            state.playlistRemoteTracks = [remote]
        }

        let data = try JSONEncoder().encode(updated)
        let decoded = try JSONDecoder().decode(PersistedAppState.self, from: data)
        XCTAssertEqual(decoded.playlistRemoteTracks.count, 1)
        XCTAssertEqual(decoded.playlistRemoteTracks.first?.id, remote.id)
        XCTAssertEqual(
            decoded.playlistRemoteTracks.first?.artworkURLString,
            "https://example.com/cover=w544-h544"
        )
        XCTAssertEqual(decoded.playlistRemoteTracks.first?.onlineID, "video1")
    }

    func testLegacyStateWithoutPlaylistSnapshotsDecodes() throws {
        let json = #"{"playlists":[]}"#
        let decoded = try JSONDecoder().decode(PersistedAppState.self, from: Data(json.utf8))
        XCTAssertTrue(decoded.playlistRemoteTracks.isEmpty)
        XCTAssertTrue(decoded.downloadedRemoteTracks.isEmpty)
    }

    func testDownloadedRemoteTrackSnapshotsRoundTrip() throws {
        let (store, _) = try makeStore()
        let remote = Track(
            id: "youTube:video9",
            title: "Downloaded Song",
            artist: "Online Artist",
            album: "Online Album",
            duration: 180,
            relativePath: "Streams/youTube",
            artworkPath: nil,
            addedAt: 7,
            onlineProvider: .youTube,
            artworkURLString: "https://example.com/d.jpg",
            onlineID: "video9"
        )
        let updated = store.update { state in
            state.downloadedRemoteTracks = [remote]
        }

        let data = try JSONEncoder().encode(updated)
        let decoded = try JSONDecoder().decode(PersistedAppState.self, from: data)
        XCTAssertEqual(decoded.downloadedRemoteTracks.count, 1)
        XCTAssertEqual(decoded.downloadedRemoteTracks.first?.id, remote.id)
        XCTAssertEqual(decoded.downloadedRemoteTracks.first?.onlineID, "video9")
    }

    func testAlbumRemoteArtworkDecodesAndLegacyAlbumDefaultsToNil() throws {
        let withArtwork = #"{"id":"k","title":"T","artist":"A","artworkURLString":"https://example.com/a.jpg","trackIds":[],"duration":1,"addedAt":2}"#
        let album = try JSONDecoder().decode(Album.self, from: Data(withArtwork.utf8))
        XCTAssertEqual(album.remoteArtworkURL?.absoluteString, "https://example.com/a.jpg")

        let legacy = #"{"id":"k","title":"T","artist":"A","trackIds":[],"duration":1,"addedAt":2}"#
        let legacyAlbum = try JSONDecoder().decode(Album.self, from: Data(legacy.utf8))
        XCTAssertNil(legacyAlbum.remoteArtworkURL)
    }
}
