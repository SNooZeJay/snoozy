import Foundation

/// One playlist inside a library transfer file, with full track snapshots
/// so remote tracks survive the round trip without a local lookup.
public struct LibraryTransferPlaylist: Codable, Sendable {
    public var name: String
    public var tracks: [Track]

    public init(name: String, tracks: [Track]) {
        self.name = name
        self.tracks = tracks
    }
}

/// Versioned backup of playlists, favorites, and downloaded-track records.
/// Local tracks resolve again only where their files exist in the library;
/// remote tracks keep working through their snapshots.
public struct LibraryTransfer: Codable, Sendable {
    public var version: Int = 1
    public var exportedAt: Int64 = 0
    public var playlists: [LibraryTransferPlaylist] = []
    public var favorites: [Track] = []
    public var downloaded: [Track] = []

    public init(
        version: Int = 1,
        exportedAt: Int64 = 0,
        playlists: [LibraryTransferPlaylist] = [],
        favorites: [Track] = [],
        downloaded: [Track] = []
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.playlists = playlists
        self.favorites = favorites
        self.downloaded = downloaded
    }
}
