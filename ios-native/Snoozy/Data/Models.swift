import Foundation

public enum MusicPlaybackKind: String, Codable, Sendable {
    case fullStream
    case previewStream
    case externalApp
}

public enum MusicProviderID: String, Codable, CaseIterable, Identifiable, Sendable {
    case youTube
    case audius
    case applePreview
    case spotify

    /// Spotify stays decodable for saved libraries but is no longer offered:
    /// in-app audio would require DRM circumvention, so it is not a free source.
    public static var allCases: [MusicProviderID] {
        [.youTube]
    }

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .audius: return "Audius"
        case .applePreview: return "Apple Previews"
        case .spotify: return "Spotify"
        case .youTube: return "YouTube Music"
        }
    }

    public var shortName: String {
        switch self {
        case .audius: return "Audius"
        case .applePreview: return "Preview"
        case .spotify: return "Spotify"
        case .youTube: return "YT Music"
        }
    }

    public var systemImage: String {
        switch self {
        case .audius: return "waveform.circle.fill"
        case .applePreview: return "applelogo"
        case .spotify: return "dot.radiowaves.left.and.right"
        case .youTube: return "play.rectangle.fill"
        }
    }

    public var playbackKind: MusicPlaybackKind {
        switch self {
        case .audius, .youTube: return .fullStream
        case .applePreview: return .previewStream
        case .spotify: return .externalApp
        }
    }

    /// Providers that hand back metadata first and resolve an expiring stream
    /// URL on play. YouTube Music is the only one today.
    public var resolvesStreamsOnDemand: Bool {
        self == .youTube
    }

    public var accessSummary: String {
        switch self {
        case .audius: return "Free full tracks. No account."
        case .applePreview: return "30-second Apple Music previews."
        case .spotify: return "Official account and Spotify app."
        case .youTube: return "Free YouTube Music streaming. No account, no API key."
        }
    }

    public var orderIndex: Int {
        switch self {
        case .youTube: return 0
        case .audius: return 1
        case .applePreview: return 2
        case .spotify: return 3
        }
    }
}

public struct Track: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var artist: String
    public var album: String
    public var albumArtist: String?
    public var composer: String?
    public var genre: String?
    public var year: String?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var descriptionText: String?
    public var duration: Double
    public var relativePath: String
    public var artworkPath: String?
    public var addedAt: Int64
    // Online playback metadata. Every field is optional so older saved libraries
    // keep decoding without a migration.
    public var onlineProvider: MusicProviderID?
    public var streamURLString: String?
    public var artworkURLString: String?
    public var externalURLString: String?
    public var isPreviewStream: Bool?
    public var isLiveStream: Bool?
    /// Provider-native identifier (`videoId` for YouTube Music). Lets the player
    /// resolve a fresh stream URL after the previous one expires.
    public var onlineID: String?
    public var isExplicitStream: Bool?

    public init(
        id: String,
        title: String,
        artist: String,
        album: String,
        albumArtist: String? = nil,
        composer: String? = nil,
        genre: String? = nil,
        year: String? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        descriptionText: String? = nil,
        duration: Double,
        relativePath: String,
        artworkPath: String? = nil,
        addedAt: Int64,
        onlineProvider: MusicProviderID? = nil,
        streamURLString: String? = nil,
        artworkURLString: String? = nil,
        externalURLString: String? = nil,
        isPreviewStream: Bool? = nil,
        isLiveStream: Bool? = nil,
        onlineID: String? = nil,
        isExplicitStream: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.composer = composer
        self.genre = genre
        self.year = year
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.descriptionText = descriptionText
        self.duration = duration
        self.relativePath = relativePath
        self.artworkPath = artworkPath
        self.addedAt = addedAt
        self.onlineProvider = onlineProvider
        self.streamURLString = streamURLString
        self.artworkURLString = artworkURLString
        self.externalURLString = externalURLString
        self.isPreviewStream = isPreviewStream
        self.isLiveStream = isLiveStream
        self.onlineID = onlineID
        self.isExplicitStream = isExplicitStream
    }

    public var albumKey: String {
        let normalizedTitle = album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let effectiveArtist = (albumArtist?.isEmpty == false ? albumArtist! : artist)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return "\(normalizedTitle.isEmpty ? "unknown album" : normalizedTitle)::\(effectiveArtist.isEmpty ? "unknown artist" : effectiveArtist)"
    }

    public var folderName: String {
        let normalized = relativePath.replacingOccurrences(of: "\\", with: "/")
        let parts = normalized.split(separator: "/").map(String.init)
        guard parts.count > 1 else { return "Snoozy Root" }
        return parts.dropLast().joined(separator: "/")
    }

    public var isRemote: Bool {
        onlineProvider != nil
    }

    public var isLive: Bool {
        isLiveStream == true
    }

    public var isPreview: Bool {
        isPreviewStream == true
    }

    public var isExplicit: Bool {
        isExplicitStream == true
    }

    /// Stable cache identity. YouTube stream URLs rotate, so the downloaded
    /// file must be keyed by provider ID (`youTube:<videoID>`), not the URL.
    public var onlineCacheKey: String? {
        guard let onlineProvider, let onlineID, !onlineID.isEmpty else { return nil }
        return "\(onlineProvider.rawValue):\(onlineID)"
    }

    public var isPlayableInApp: Bool {
        guard isRemote, !isLive else { return false }
        if onlineProvider?.resolvesStreamsOnDemand == true { return onlineID != nil }
        return streamURL != nil
    }

    public var streamURL: URL? {
        guard let streamURLString else { return nil }
        return URL(string: streamURLString)
    }

    public var remoteArtworkURL: URL? {
        guard let artworkURLString else { return nil }
        return URL(string: artworkURLString)
    }

    public var externalPageURL: URL? {
        guard let externalURLString else { return nil }
        return URL(string: externalURLString)
    }

    public var onlineProviderLabel: String? {
        onlineProvider?.displayName
    }

    public var audioFormatBadge: String {
        if isPreview { return "PREVIEW" }
        if isRemote { return "STREAM" }
        let ext = (relativePath as NSString).pathExtension.uppercased()
        return ext.isEmpty ? "AUDIO" : ext
    }

    public var isLosslessFormat: Bool {
        guard !isRemote else { return false }
        switch audioFormatBadge {
        case "FLAC", "WAV", "ALAC", "AIFF", "AIF", "CAF":
            return true
        default:
            return false
        }
    }
}

public struct Album: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var artist: String
    public var year: String?
    public var descriptionText: String?
    public var artworkPath: String?
    /// Remote cover for albums built from online tracks. Optional so
    /// existing state files keep decoding.
    public var artworkURLString: String?
    public var trackIds: [String]
    public var duration: Double
    public var addedAt: Int64

    public init(
        id: String,
        title: String,
        artist: String,
        year: String? = nil,
        descriptionText: String? = nil,
        artworkPath: String? = nil,
        artworkURLString: String? = nil,
        trackIds: [String],
        duration: Double,
        addedAt: Int64
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.year = year
        self.descriptionText = descriptionText
        self.artworkPath = artworkPath
        self.artworkURLString = artworkURLString
        self.trackIds = trackIds
        self.duration = duration
        self.addedAt = addedAt
    }

    public var remoteArtworkURL: URL? {
        guard let artworkURLString else { return nil }
        return URL(string: artworkURLString)
    }
}

public struct Playlist: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var trackIds: [String]
    public var createdAt: Int64
    // Optional so existing state files keep decoding.
    public var descriptionText: String?
    public var artworkPath: String?

    public init(
        id: String,
        name: String,
        trackIds: [String],
        createdAt: Int64,
        descriptionText: String? = nil,
        artworkPath: String? = nil
    ) {
        self.id = id
        self.name = name
        self.trackIds = trackIds
        self.createdAt = createdAt
        self.descriptionText = descriptionText
        self.artworkPath = artworkPath
    }
}

public struct TrackOverride: Codable, Equatable, Sendable {
    public let trackId: String
    public var title: String?
    public var artist: String?
    public var album: String?
    public var albumArtist: String?
    public var composer: String?
    public var genre: String?
    public var year: String?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var descriptionText: String?
    public var artworkPath: String?
    public var lyrics: String?
    public var updatedAt: Int64

    public init(
        trackId: String,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        albumArtist: String? = nil,
        composer: String? = nil,
        genre: String? = nil,
        year: String? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        descriptionText: String? = nil,
        artworkPath: String? = nil,
        lyrics: String? = nil,
        updatedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.trackId = trackId
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.composer = composer
        self.genre = genre
        self.year = year
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.descriptionText = descriptionText
        self.artworkPath = artworkPath
        self.lyrics = lyrics
        self.updatedAt = updatedAt
    }
}

public struct AlbumOverride: Codable, Equatable, Sendable {
    public let albumKey: String
    public var title: String?
    public var artist: String?
    public var year: String?
    public var genre: String?
    public var descriptionText: String?
    public var artworkPath: String?
    public var updatedAt: Int64

    public init(
        albumKey: String,
        title: String? = nil,
        artist: String? = nil,
        year: String? = nil,
        genre: String? = nil,
        descriptionText: String? = nil,
        artworkPath: String? = nil,
        updatedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.albumKey = albumKey
        self.title = title
        self.artist = artist
        self.year = year
        self.genre = genre
        self.descriptionText = descriptionText
        self.artworkPath = artworkPath
        self.updatedAt = updatedAt
    }
}

public struct ArtistOverride: Codable, Equatable, Sendable {
    public let artistKey: String
    public var name: String?
    public var descriptionText: String?
    public var artworkPath: String?
    public var updatedAt: Int64

    public init(
        artistKey: String,
        name: String? = nil,
        descriptionText: String? = nil,
        artworkPath: String? = nil,
        updatedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.artistKey = artistKey
        self.name = name
        self.descriptionText = descriptionText
        self.artworkPath = artworkPath
        self.updatedAt = updatedAt
    }
}

public struct PlayHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let trackId: String
    public let playedAt: Int64
    public let durationListenedMs: Int64
}

public struct ListeningSession: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let soundId: String
    public let startedAt: Int64
    public var endedAt: Int64?
    public var durationSeconds: Int64
}

public struct ErrorLogEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let timestamp: Int64
    public let category: String
    public let message: String
    public let trackId: String?
}

public enum RepeatState: String, Codable, CaseIterable, Sendable {
    case off
    case all
    case one

    public func next() -> RepeatState {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    public var label: String {
        switch self {
        case .off: return "Repeat off"
        case .all: return "Repeat all"
        case .one: return "Repeat one"
        }
    }
}

public enum SongSort: String, Codable, CaseIterable, Sendable {
    case title
    case artist
    case recentlyAdded
    case duration

    public var label: String {
        switch self {
        case .title: return "Title"
        case .artist: return "Artist"
        case .recentlyAdded: return "Recently added"
        case .duration: return "Duration"
        }
    }
}

public enum AlbumSort: String, Codable, CaseIterable, Sendable {
    case title
    case artist
    case year
    case recentlyAdded

    public var label: String {
        switch self {
        case .title: return "Title"
        case .artist: return "Artist"
        case .year: return "Year"
        case .recentlyAdded: return "Recently added"
        }
    }
}

public enum ArtistSort: String, Codable, CaseIterable, Sendable {
    case name
    case albumCount
    case songCount

    public var label: String {
        switch self {
        case .name: return "Name"
        case .albumCount: return "Album count"
        case .songCount: return "Song count"
        }
    }
}

public enum PlaylistListSort: String, Codable, CaseIterable, Sendable {
    case manual
    case name
    case songCount

    public var label: String {
        switch self {
        case .manual: return "Custom order"
        case .name: return "Name"
        case .songCount: return "Song count"
        }
    }
}

public enum LibraryLayoutMode: String, Codable, CaseIterable, Sendable {
    case grid
    case list

    public var label: String {
        switch self {
        case .grid: return "Grid"
        case .list: return "List"
        }
    }
}

public enum PlaylistSort: String, Codable, CaseIterable, Sendable {
    case title
    case artist
    case album
    case duration

    public var label: String {
        switch self {
        case .title: return "Title"
        case .artist: return "Artist"
        case .album: return "Album"
        case .duration: return "Duration"
        }
    }
}

public enum LibraryTab: String, CaseIterable, Identifiable, Sendable {
    case overview = "Overview"
    case playlists = "Playlists"
    case artists = "Artists"
    case albums = "Albums"
    case songs = "Songs"
    case folders = "Folders"
    case genres = "Genres"
    case favorites = "Favorites"
    case downloads = "Downloads"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2.fill"
        case .playlists: return "music.note.list"
        case .artists: return "music.mic"
        case .albums: return "square.stack.fill"
        case .songs: return "music.note"
        case .folders: return "folder.fill"
        case .genres: return "guitars.fill"
        case .favorites: return "star.fill"
        case .downloads: return "arrow.down.circle.fill"
        }
    }

    public static var appleMusicCategories: [LibraryTab] {
        [.playlists, .artists, .albums, .songs, .folders, .genres, .favorites, .downloads]
    }
}

public enum ThemeMode: String, Codable, CaseIterable, Sendable {
    case system
    case dark
    case light

    public var label: String {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }
}

public enum PaletteSeed: String, Codable, CaseIterable, Sendable {
    case emerald
    case dynamicArtwork
    case cyan
    case violet
    case rose
    case amber

    public var label: String {
        switch self {
        case .emerald: return "Emerald (#10B981)"
        case .dynamicArtwork: return "Dynamic Artwork"
        case .cyan: return "Liquid Cyan"
        case .violet: return "Ultraviolet"
        case .rose: return "Neon Rose"
        case .amber: return "Warm Amber"
        }
    }
}

public enum GlassMode: String, Codable, CaseIterable, Sendable {
    case liquidGlass
    case frosted
    case reduceTransparency

    public var label: String {
        switch self {
        case .liquidGlass: return "iOS 27 Liquid Glass"
        case .frosted: return "Frosted Material"
        case .reduceTransparency: return "Reduce Transparency"
        }
    }
}

public enum MotionMode: String, Codable, CaseIterable, Sendable {
    case full
    case reduced

    public var label: String {
        switch self {
        case .full: return "Full Fluid Motion"
        case .reduced: return "Reduced Motion"
        }
    }
}

/// Content filter for online results. Snoozy only knows an explicit flag from
/// the provider, so "AI-generated" filtering is not faked here: it needs a tag
/// source that actually reports it.
public enum ExplicitContentFilter: String, Codable, CaseIterable, Sendable {
    case includeAll
    case sfwOnly
    case explicitOnly

    public var label: String {
        switch self {
        case .includeAll: return "Show Everything"
        case .sfwOnly: return "SFW Only"
        case .explicitOnly: return "Explicit Only"
        }
    }

    public func allows(explicit: Bool) -> Bool {
        switch self {
        case .includeAll: return true
        case .sfwOnly: return !explicit
        case .explicitOnly: return explicit
        }
    }
}

/// Audio quality preference for resolved online streams.
public enum StreamQualityPreference: String, Codable, CaseIterable, Sendable {
    case high
    case balanced
    case dataSaver

    public var label: String {
        switch self {
        case .high: return "High"
        case .balanced: return "Balanced"
        case .dataSaver: return "Data Saver"
        }
    }

    public var summary: String {
        switch self {
        case .high: return "Highest-bitrate audio. Uses more data."
        case .balanced: return "Standard bitrate. Good balance."
        case .dataSaver: return "Lowest-bitrate audio. Saves data and starts faster."
        }
    }
}

public struct SnoozyPreferences: Codable, Equatable, Sendable {
    public var themeMode: ThemeMode
    public var paletteSeed: PaletteSeed
    public var glassMode: GlassMode
    public var refractionIntensity: Double
    public var auraBackdropEnabled: Bool
    public var auraBackdropIntensity: Double
    public var audioReactiveAuraEnabled: Bool
    public var motionMode: MotionMode
    public var hapticsEnabled: Bool
    public var albumLayout: LibraryLayoutMode
    public var playlistLayout: LibraryLayoutMode
    public var hiddenLibrarySections: [String]
    public var librarySectionOrder: [String]
    public var automixEnabled: Bool
    public var automixCrossfadeSeconds: Double
    public var automixGaplessEnabled: Bool
    public var equalizerEnabled: Bool
    public var equalizerBandGains: [Double]
    public var equalizerPreampDb: Double
    public var equalizerCustomPresets: [EqualizerPreset]
    public var audiusEnabled: Bool
    public var applePreviewsEnabled: Bool
    public var spotifyEnabled: Bool
    public var youtubeEnabled: Bool
    public var explicitContentFilter: ExplicitContentFilter
    public var streamQuality: StreamQualityPreference
    public var streamCacheLimitMB: Int

    public init(
        themeMode: ThemeMode = .dark,
        paletteSeed: PaletteSeed = .emerald,
        glassMode: GlassMode = .liquidGlass,
        refractionIntensity: Double = 0.82,
        auraBackdropEnabled: Bool = true,
        auraBackdropIntensity: Double = 0.75,
        audioReactiveAuraEnabled: Bool = true,
        motionMode: MotionMode = .full,
        hapticsEnabled: Bool = true,
        albumLayout: LibraryLayoutMode = .grid,
        playlistLayout: LibraryLayoutMode = .grid,
        hiddenLibrarySections: [String] = [],
        librarySectionOrder: [String] = [],
        automixEnabled: Bool = true,
        automixCrossfadeSeconds: Double = 4.0,
        automixGaplessEnabled: Bool = false,
        equalizerEnabled: Bool = false,
        equalizerBandGains: [Double] = Array(repeating: 0.0, count: EqualizerBands.count),
        equalizerPreampDb: Double = 0.0,
        equalizerCustomPresets: [EqualizerPreset] = [],
        audiusEnabled: Bool = true,
        applePreviewsEnabled: Bool = true,
        spotifyEnabled: Bool = false,
        youtubeEnabled: Bool = true,
        explicitContentFilter: ExplicitContentFilter = .includeAll,
        streamQuality: StreamQualityPreference = .high,
        streamCacheLimitMB: Int = 512
    ) {
        self.themeMode = themeMode
        self.paletteSeed = paletteSeed
        self.glassMode = glassMode
        self.refractionIntensity = refractionIntensity
        self.auraBackdropEnabled = auraBackdropEnabled
        self.auraBackdropIntensity = auraBackdropIntensity
        self.audioReactiveAuraEnabled = audioReactiveAuraEnabled
        self.motionMode = motionMode
        self.hapticsEnabled = hapticsEnabled
        self.albumLayout = albumLayout
        self.playlistLayout = playlistLayout
        self.hiddenLibrarySections = hiddenLibrarySections
        self.librarySectionOrder = librarySectionOrder
        self.automixEnabled = automixEnabled
        self.automixCrossfadeSeconds = AutomixLogic.clampedCrossfade(automixCrossfadeSeconds)
        self.automixGaplessEnabled = automixGaplessEnabled
        self.equalizerEnabled = equalizerEnabled
        self.equalizerBandGains = EqualizerLogic.sanitizedGains(equalizerBandGains)
        self.equalizerPreampDb = EqualizerLogic.sanitizedPreamp(equalizerPreampDb)
        self.equalizerCustomPresets = equalizerCustomPresets
        self.audiusEnabled = audiusEnabled
        self.applePreviewsEnabled = applePreviewsEnabled
        self.spotifyEnabled = spotifyEnabled
        self.youtubeEnabled = youtubeEnabled
        self.explicitContentFilter = explicitContentFilter
        self.streamQuality = streamQuality
        self.streamCacheLimitMB = max(64, streamCacheLimitMB)
    }

    private enum CodingKeys: String, CodingKey {
        case themeMode
        case paletteSeed
        case glassMode
        case refractionIntensity
        case auraBackdropEnabled
        case auraBackdropIntensity
        case audioReactiveAuraEnabled
        case motionMode
        case hapticsEnabled
        case albumLayout
        case playlistLayout
        case hiddenLibrarySections
        case librarySectionOrder
        case automixEnabled
        case automixCrossfadeSeconds
        case automixGaplessEnabled
        case equalizerEnabled
        case equalizerBandGains
        case equalizerPreampDb
        case equalizerCustomPresets
        case audiusEnabled
        case applePreviewsEnabled
        case spotifyEnabled
        case youtubeEnabled
        case explicitContentFilter
        case streamQuality
        case streamCacheLimitMB
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.themeMode = try container.decodeIfPresent(ThemeMode.self, forKey: .themeMode) ?? .dark
        self.paletteSeed = try container.decodeIfPresent(PaletteSeed.self, forKey: .paletteSeed) ?? .emerald
        self.glassMode = try container.decodeIfPresent(GlassMode.self, forKey: .glassMode) ?? .liquidGlass
        self.refractionIntensity = try container.decodeIfPresent(Double.self, forKey: .refractionIntensity) ?? 0.82
        self.auraBackdropEnabled = try container.decodeIfPresent(Bool.self, forKey: .auraBackdropEnabled) ?? true
        self.auraBackdropIntensity = try container.decodeIfPresent(Double.self, forKey: .auraBackdropIntensity) ?? 0.75
        self.audioReactiveAuraEnabled = try container.decodeIfPresent(Bool.self, forKey: .audioReactiveAuraEnabled) ?? true
        self.motionMode = try container.decodeIfPresent(MotionMode.self, forKey: .motionMode) ?? .full
        self.hapticsEnabled = try container.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? true
        self.albumLayout = try container.decodeIfPresent(LibraryLayoutMode.self, forKey: .albumLayout) ?? .grid
        self.playlistLayout = try container.decodeIfPresent(LibraryLayoutMode.self, forKey: .playlistLayout) ?? .grid
        self.hiddenLibrarySections = try container.decodeIfPresent([String].self, forKey: .hiddenLibrarySections) ?? []
        self.librarySectionOrder = try container.decodeIfPresent([String].self, forKey: .librarySectionOrder) ?? []
        self.automixEnabled = try container.decodeIfPresent(Bool.self, forKey: .automixEnabled) ?? true
        self.automixCrossfadeSeconds = AutomixLogic.clampedCrossfade(
            try container.decodeIfPresent(Double.self, forKey: .automixCrossfadeSeconds) ?? 4.0
        )
        self.automixGaplessEnabled = try container.decodeIfPresent(Bool.self, forKey: .automixGaplessEnabled) ?? false
        self.equalizerEnabled = try container.decodeIfPresent(Bool.self, forKey: .equalizerEnabled) ?? false
        self.equalizerBandGains = EqualizerLogic.sanitizedGains(
            try container.decodeIfPresent([Double].self, forKey: .equalizerBandGains) ?? []
        )
        self.equalizerPreampDb = EqualizerLogic.sanitizedPreamp(
            try container.decodeIfPresent(Double.self, forKey: .equalizerPreampDb) ?? 0.0
        )
        self.equalizerCustomPresets = try container.decodeIfPresent(
            [EqualizerPreset].self,
            forKey: .equalizerCustomPresets
        ) ?? []
        self.audiusEnabled = try container.decodeIfPresent(Bool.self, forKey: .audiusEnabled) ?? true
        self.applePreviewsEnabled = try container.decodeIfPresent(Bool.self, forKey: .applePreviewsEnabled) ?? true
        self.spotifyEnabled = try container.decodeIfPresent(Bool.self, forKey: .spotifyEnabled) ?? false
        self.youtubeEnabled = try container.decodeIfPresent(Bool.self, forKey: .youtubeEnabled) ?? true
        self.explicitContentFilter = try container.decodeIfPresent(
            ExplicitContentFilter.self,
            forKey: .explicitContentFilter
        ) ?? .includeAll
        self.streamQuality = try container.decodeIfPresent(
            StreamQualityPreference.self,
            forKey: .streamQuality
        ) ?? .high
        self.streamCacheLimitMB = max(
            64,
            try container.decodeIfPresent(Int.self, forKey: .streamCacheLimitMB) ?? 512
        )
    }
}

public struct AudioReactiveLevels: Equatable, Sendable {
    public var bass: Double
    public var mid: Double
    public var high: Double
    public var overall: Double

    public static let zero = AudioReactiveLevels(bass: 0.0, mid: 0.0, high: 0.0, overall: 0.0)

    public init(bass: Double = 0.0, mid: Double = 0.0, high: Double = 0.0, overall: Double = 0.0) {
        self.bass = min(1.0, max(0.0, bass))
        self.mid = min(1.0, max(0.0, mid))
        self.high = min(1.0, max(0.0, high))
        self.overall = min(1.0, max(0.0, overall))
    }
}

public enum AudioReactiveAnalyzer {
    /// Converts decibel meter readings (-60 dBFS ... 0 dBFS) and previous envelope state into
    /// smoothed real-time Bass, Mid, High, and Overall visual energy levels (0.0 ... 1.0).
    public static func computeLevels(
        averagePowerLeftDb: Float,
        averagePowerRightDb: Float,
        peakPowerLeftDb: Float,
        peakPowerRightDb: Float,
        previous: AudioReactiveLevels
    ) -> AudioReactiveLevels {
        let avgLeft = normalizeDecibels(averagePowerLeftDb)
        let avgRight = normalizeDecibels(averagePowerRightDb)
        let peakLeft = normalizeDecibels(peakPowerLeftDb)
        let peakRight = normalizeDecibels(peakPowerRightDb)

        let avgMono = (avgLeft + avgRight) * 0.5
        let peakMono = max(peakLeft, peakRight)
        let stereoSpread = abs(avgLeft - avgRight)
        let transientCrest = max(0.0, peakMono - avgMono)

        // Bass responds to deep sustained body energy + low-end punch
        let rawBass = min(1.0, pow(avgMono, 0.85) * 0.82 + peakMono * 0.28)
        // Mid responds to harmonic core energy + stereo width modulation
        let rawMid = min(1.0, avgMono * 0.72 + stereoSpread * 0.65 + transientCrest * 0.25)
        // High responds to crisp transient peaks, crest factor, and stereo shimmer
        let rawHigh = min(1.0, transientCrest * 1.45 + peakMono * 0.35 + stereoSpread * 0.40)
        // Overall represents total perceived loudness
        let rawOverall = min(1.0, avgMono * 0.76 + peakMono * 0.24)

        return AudioReactiveLevels(
            bass: smoothEnvelope(current: previous.bass, target: rawBass, attack: 0.55, release: 0.24),
            mid: smoothEnvelope(current: previous.mid, target: rawMid, attack: 0.48, release: 0.26),
            high: smoothEnvelope(current: previous.high, target: rawHigh, attack: 0.62, release: 0.32),
            overall: smoothEnvelope(current: previous.overall, target: rawOverall, attack: 0.50, release: 0.22)
        )
    }

    public static func decayToZero(from previous: AudioReactiveLevels, factor: Double = 0.72) -> AudioReactiveLevels {
        let clampedFactor = min(0.95, max(0.0, factor))
        let nextBass = previous.bass * clampedFactor
        let nextMid = previous.mid * clampedFactor
        let nextHigh = previous.high * clampedFactor
        let nextOverall = previous.overall * clampedFactor
        if nextOverall < 0.008 && nextBass < 0.008 && nextMid < 0.008 && nextHigh < 0.008 {
            return .zero
        }
        return AudioReactiveLevels(bass: nextBass, mid: nextMid, high: nextHigh, overall: nextOverall)
    }

    public static func normalizeDecibels(_ db: Float) -> Double {
        guard db.isFinite else { return 0.0 }
        let minDb: Float = -54.0
        if db <= minDb { return 0.0 }
        if db >= 0.0 { return 1.0 }
        let linear = Double((db - minDb) / (-minDb))
        return min(1.0, max(0.0, linear * linear))
    }

    private static func smoothEnvelope(current: Double, target: Double, attack: Double, release: Double) -> Double {
        let coeff = target > current ? attack : release
        return min(1.0, max(0.0, current + (target - current) * coeff))
    }
}

public struct LibrarySearchResults: Equatable, Sendable {
    public let songs: [Track]
    public let albums: [Album]
    public let artists: [String]
    public let playlists: [Playlist]
    public let folders: [String]
    public let genres: [String]

    public var isEmpty: Bool {
        songs.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty && folders.isEmpty && genres.isEmpty
    }

    public var totalCount: Int {
        songs.count + albums.count + artists.count + playlists.count + folders.count + genres.count
    }

    public init(
        songs: [Track] = [],
        albums: [Album] = [],
        artists: [String] = [],
        playlists: [Playlist] = [],
        folders: [String] = [],
        genres: [String] = []
    ) {
        self.songs = songs
        self.albums = albums
        self.artists = artists
        self.playlists = playlists
        self.folders = folders
        self.genres = genres
    }
}

public struct PlaybackSession: Codable, Equatable, Sendable {
    public var version: Int
    public var activeTrackId: String
    public var queueIds: [String]
    public var queueIndex: Int
    public var positionSeconds: Double
    public var shuffle: Bool
    public var repeatMode: RepeatState
    public var playbackRate: Double
    public var updatedAt: Int64

    public init(
        version: Int = 1,
        activeTrackId: String,
        queueIds: [String],
        queueIndex: Int,
        positionSeconds: Double,
        shuffle: Bool,
        repeatMode: RepeatState,
        playbackRate: Double = 1.0,
        updatedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.version = version
        self.activeTrackId = activeTrackId
        self.queueIds = queueIds
        self.queueIndex = queueIndex
        self.positionSeconds = positionSeconds
        self.shuffle = shuffle
        self.repeatMode = repeatMode
        self.playbackRate = playbackRate
        self.updatedAt = updatedAt
    }
}

public struct QueueEntry: Identifiable, Equatable, Sendable {
    public var id: String { mediaId }
    public let mediaId: String
    public let title: String
    public let artist: String
    public let artworkPath: String?
}

public struct PlayedTrackSummary: Identifiable, Equatable, Sendable {
    public var id: String { track.id }
    public let track: Track
    public let plays: Int
}
