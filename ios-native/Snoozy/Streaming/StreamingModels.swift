import Foundation

/// One remote search result before it becomes a `Track` in the queue.
/// Providers that only hand off to another app leave `streamURLString` nil;
/// nothing pretends to be playable in Snoozy unless a real stream URL exists.
public struct OnlineTrack: Identifiable, Equatable, Sendable {
    public let id: String
    public let provider: MusicProviderID
    public let title: String
    public let artist: String
    public let album: String
    public let duration: Double
    public let streamURLString: String?
    public let artworkURLString: String?
    public let externalURLString: String?
    public let isPreview: Bool
    public let isExplicit: Bool

    public init(
        id: String,
        provider: MusicProviderID,
        title: String,
        artist: String,
        album: String,
        duration: Double,
        streamURLString: String? = nil,
        artworkURLString: String? = nil,
        externalURLString: String? = nil,
        isPreview: Bool = false,
        isExplicit: Bool = false
    ) {
        self.id = id
        self.provider = provider
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = max(0, duration)
        self.streamURLString = streamURLString
        self.artworkURLString = artworkURLString
        self.externalURLString = externalURLString
        self.isPreview = isPreview
        self.isExplicit = isExplicit
    }

    /// Stable queue identifier. Provider namespaces keep two catalogs from colliding.
    public var trackID: String {
        "online:\(provider.rawValue):\(id)"
    }

    public var canPlayInApp: Bool {
        guard provider.playbackKind == .fullStream else { return false }
        return streamURL != nil || provider.resolvesStreamsOnDemand
    }

    public var streamURL: URL? {
        guard let streamURLString,
              let url = URL(string: streamURLString),
              url.scheme?.lowercased() == "https"
        else { return nil }
        return url
    }

    public var artworkURL: URL? {
        guard let artworkURLString else { return nil }
        return URL(string: artworkURLString)
    }

    public var externalURL: URL? {
        guard let externalURLString else { return nil }
        return URL(string: externalURLString)
    }

    public var durationLabel: String {
        duration > 0 ? SnoozyFormat.formatDuration(duration) : ""
    }

    public var badgeLabel: String {
        if isPreview { return "PREVIEW" }
        switch provider {
        case .audius: return "FULL TRACK"
        case .spotify: return "SPOTIFY"
        case .youTube: return "FULL TRACK"
        case .applePreview: return "PREVIEW"
        }
    }

    /// Converts the result into the queue's native type. The relative path is a
    /// marker only; remote playback resolves through `StreamCache`, never the
    /// documents directory.
    public var asTrack: Track {
        Track(
            id: trackID,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            relativePath: "Streams/\(provider.rawValue)",
            artworkPath: nil,
            addedAt: Int64(Date().timeIntervalSince1970 * 1000),
            onlineProvider: provider,
            streamURLString: streamURLString,
            artworkURLString: artworkURLString,
            externalURLString: externalURLString,
            isPreviewStream: isPreview,
            isLiveStream: false,
            onlineID: id,
            isExplicitStream: isExplicit
        )
    }
}

public struct OnlineTrackSection: Identifiable, Equatable, Sendable {
    public let provider: MusicProviderID
    public let tracks: [OnlineTrack]

    public init(provider: MusicProviderID, tracks: [OnlineTrack]) {
        self.provider = provider
        self.tracks = tracks
    }

    public var id: MusicProviderID { provider }

    public var title: String { provider.displayName }

    public var playableTracks: [Track] {
        tracks.filter(\.canPlayInApp).map(\.asTrack)
    }
}

/// One artist derived from online song results, used for artist rows in
/// search. Tracks are the provider results that named this artist.
public struct OnlineArtistGroup: Equatable, Sendable {
    public let name: String
    public let providers: [MusicProviderID]
    public let tracks: [OnlineTrack]
}

public enum OnlineArtistGrouping {
    private static let genericNames: Set<String> = ["youtube music", "unknown artist"]

    public static func groups(
        from sections: [OnlineTrackSection],
        excluding artistNames: Set<String> = []
    ) -> [OnlineArtistGroup] {
        let excluded = Set(artistNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var order: [String] = []
        var names: [String: String] = [:]
        var tracksByKey: [String: [OnlineTrack]] = [:]
        var providersByKey: [String: [MusicProviderID]] = [:]
        var seenTrackIDs: [String: Set<String>] = [:]

        for section in sections {
            for track in section.tracks {
                let name = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = name.lowercased()
                guard !name.isEmpty,
                      !genericNames.contains(key),
                      !excluded.contains(key)
                else { continue }

                if tracksByKey[key] == nil {
                    order.append(key)
                    names[key] = name
                    tracksByKey[key] = []
                    providersByKey[key] = []
                    seenTrackIDs[key] = []
                }
                let trackKey = "\(section.provider.rawValue):\(track.id)"
                if seenTrackIDs[key]?.insert(trackKey).inserted == true {
                    tracksByKey[key]?.append(track)
                }
                if providersByKey[key]?.contains(section.provider) == false {
                    providersByKey[key]?.append(section.provider)
                }
            }
        }

        return order.compactMap { key in
            guard let name = names[key], let tracks = tracksByKey[key], !tracks.isEmpty else { return nil }
            return OnlineArtistGroup(name: name, providers: providersByKey[key] ?? [], tracks: tracks)
        }
    }
}

/// Album or single entry from a YouTube Music artist page, opened through
/// the browse endpoint when tapped.
public struct OnlineAlbum: Identifiable, Equatable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let artistName: String
    public let year: String?
    public let kindLabel: String?
    public let artworkURLString: String?

    public init(
        id: String,
        title: String,
        artistName: String,
        year: String? = nil,
        kindLabel: String? = nil,
        artworkURLString: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artistName = artistName
        self.year = year
        self.kindLabel = kindLabel
        self.artworkURLString = artworkURLString
    }

    public var artworkURL: URL? {
        guard let artworkURLString else { return nil }
        return URL(string: artworkURLString)
    }
}

/// Another artist suggested on a profile. Tapping browses that channel.
public struct OnlineArtistRef: Identifiable, Equatable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let monthlyListeners: String?
    public let artworkURLString: String?

    public init(
        id: String,
        name: String,
        monthlyListeners: String? = nil,
        artworkURLString: String? = nil
    ) {
        self.id = id
        self.name = name
        self.monthlyListeners = monthlyListeners
        self.artworkURLString = artworkURLString
    }

    public var artworkURL: URL? {
        guard let artworkURLString else { return nil }
        return URL(string: artworkURLString)
    }
}

/// A YouTube Music artist channel page: official image, audience stats,
/// top songs, albums, singles, videos, and related artists.
public struct YouTubeArtistPage: Equatable, Sendable {
    public let browseID: String
    public let name: String
    public let imageURLString: String?
    public let monthlyListeners: String?
    public let subscriberText: String?
    public let songs: [OnlineTrack]
    public let albums: [OnlineAlbum]
    public let singles: [OnlineAlbum]
    public let videos: [OnlineTrack]
    public let relatedArtists: [OnlineArtistRef]
    public let playlists: [OnlinePlaylistRef]

    public var imageURL: URL? {
        guard let imageURLString else { return nil }
        return URL(string: imageURLString)
    }
}

/// One album page from the browse endpoint: header metadata plus tracklist.
public struct YouTubeAlbumPage: Equatable, Sendable {
    public let album: OnlineAlbum
    public let songs: [OnlineTrack]
}

/// A YouTube Music playlist entry (featured or artist-made), opened through
/// the browse endpoint when tapped.
public struct OnlinePlaylistRef: Identifiable, Equatable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let author: String?
    public let artworkURLString: String?

    public init(
        id: String,
        title: String,
        author: String? = nil,
        artworkURLString: String? = nil
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.artworkURLString = artworkURLString
    }

    public var artworkURL: URL? {
        guard let artworkURLString else { return nil }
        return URL(string: artworkURLString)
    }
}

/// One playlist page from the browse endpoint: header metadata plus tracks.
public struct YouTubePlaylistPage: Equatable, Sendable {
    public let playlist: OnlinePlaylistRef
    public let songs: [OnlineTrack]
}

/// A pluggable catalog source. Providers only fetch metadata and resolve
/// playable URLs; playback, caching, and queue behavior stay in Snoozy.
public protocol MusicStreamingProvider: Sendable {
    var id: MusicProviderID { get }
    func search(query: String, limit: Int) async throws -> [OnlineTrack]
}

/// YouTube Music through the keyless InnerTube catalog and player stream
/// resolution.
public struct YouTubeMusicStreamingProvider: MusicStreamingProvider {
    public init() {}

    public var id: MusicProviderID { .youTube }

    public func search(query: String, limit: Int) async throws -> [OnlineTrack] {
        try await YouTubeMusicProvider.search(query: query, limit: limit)
    }
}

public enum StreamingProviderState: Equatable, Sendable {
    case idle
    case loading
    case ready(count: Int)
    case unavailable(reason: String)
    case failed(message: String)

    public var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    public var shortDescription: String? {
        switch self {
        case .idle, .loading:
            return nil
        case .ready(let count):
            return count == 0 ? "No matches" : "\(count) match\(count == 1 ? "" : "es")"
        case .unavailable(let reason):
            return reason
        case .failed(let message):
            return message
        }
    }
}

public enum StreamingError: LocalizedError, Equatable {
    case invalidURL
    case httpStatus(Int)
    case invalidResponse
    case decodingFailed
    case emptyResponse
    case notConfigured(String)
    case cacheMiss
    case downloadTooLarge
    case unsupportedContent
    case noAudioStream
    case streamResolutionTimedOut
    case provider(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "The provider returned an invalid address."
        case .httpStatus(let status):
            return "The provider answered with HTTP \(status)."
        case .invalidResponse:
            return "The provider returned an unreadable response."
        case .decodingFailed:
            return "The provider response did not match the expected format."
        case .emptyResponse:
            return "No results came back."
        case .notConfigured(let message):
            return message
        case .cacheMiss:
            return "The stream is not cached yet."
        case .downloadTooLarge:
            return "That stream is larger than the cache allows."
        case .unsupportedContent:
            return "The download was not audio."
        case .noAudioStream:
            return "No playable audio stream was returned for that track."
        case .streamResolutionTimedOut:
            return "Resolving that stream took too long. Check your connection and try again."
        case .provider(let message):
            return message
        }
    }
}

enum StreamingHTTP {
    static func get<T: Decodable>(_ url: URL, headers: [String: String] = [:]) async throws -> T {
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue("Snoozy/3.5 (iOS)", forHTTPHeaderField: "User-Agent")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw StreamingError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw StreamingError.httpStatus(http.statusCode)
        }
        guard !data.isEmpty else {
            throw StreamingError.emptyResponse
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw StreamingError.decodingFailed
        }
    }

    static func url(_ base: String, query: [URLQueryItem]) throws -> URL {
        guard var components = URLComponents(string: base) else {
            throw StreamingError.invalidURL
        }
        components.queryItems = query
        guard let url = components.url else {
            throw StreamingError.invalidURL
        }
        return url
    }
}
