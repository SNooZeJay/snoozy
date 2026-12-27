import Combine
import Foundation

/// Orchestrates the enabled catalogs. Every provider reports its own state so the
/// search screen can show why results are missing instead of silently lying.
@MainActor
public final class StreamingService: ObservableObject {
    public let cache: StreamCache
    public let providers: [MusicStreamingProvider] = [YouTubeMusicStreamingProvider()]

    @Published public private(set) var sections: [OnlineTrackSection] = []
    @Published public private(set) var providerStates: [MusicProviderID: StreamingProviderState] = [:]
    @Published public private(set) var isSearching: Bool = false
    @Published public private(set) var lastQuery: String = ""
    @Published public private(set) var cacheSizeBytes: Int64 = 0

    private let repository: LibraryRepository
    private var searchGeneration = 0
    private var cancellables = Set<AnyCancellable>()

    public init(
        repository: LibraryRepository,
        cache: StreamCache
    ) {
        self.repository = repository
        self.cache = cache
        self.providerStates = Dictionary(
            uniqueKeysWithValues: MusicProviderID.allCases.map { ($0, StreamingProviderState.idle) }
        )

        applyCacheLimit()
        repository.$preferences
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.applyCacheLimit()
            }
            .store(in: &cancellables)
    }

    // MARK: - Search

    public func search(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchGeneration += 1
        let generation = searchGeneration
        lastQuery = trimmed

        guard !trimmed.isEmpty else {
            sections = []
            isSearching = false
            for id in MusicProviderID.allCases {
                providerStates[id] = .idle
            }
            return
        }

        let prefs = repository.preferences
        var jobs: [ProviderJob] = []

        for provider in providers where isEnabled(provider.id, prefs: prefs) {
            jobs.append(ProviderJob(id: provider.id) {
                try await provider.search(query: trimmed, limit: 25)
            })
        }

        if jobs.isEmpty {
            sections = []
            isSearching = false
            for id in MusicProviderID.allCases {
                providerStates[id] = .idle
            }
            return
        }

        for id in MusicProviderID.allCases {
            providerStates[id] = .idle
        }
        for job in jobs {
            providerStates[job.id] = .loading
        }
        isSearching = true

        var outcomes: [MusicProviderID: ProviderOutcome] = [:]
        await withTaskGroup(of: ProviderOutcome.self) { group in
            for job in jobs {
                group.addTask {
                    do {
                        let tracks = try await job.run()
                        return ProviderOutcome(id: job.id, tracks: tracks, errorDescription: nil, notConfiguredReason: nil)
                    } catch {
                        var notConfiguredReason: String?
                        if let streamingError = error as? StreamingError,
                           case .notConfigured(let reason) = streamingError {
                            notConfiguredReason = reason
                        }
                        return ProviderOutcome(
                            id: job.id,
                            tracks: [],
                            errorDescription: error.localizedDescription,
                            notConfiguredReason: notConfiguredReason
                        )
                    }
                }
            }
            for await outcome in group {
                outcomes[outcome.id] = outcome
            }
        }

        guard generation == searchGeneration else { return }

        var freshSections: [OnlineTrackSection] = []
        for provider in MusicProviderID.allCases {
            guard let outcome = outcomes[provider] else { continue }
            if let reason = outcome.notConfiguredReason {
                providerStates[provider] = .unavailable(reason: reason)
            } else if let message = outcome.errorDescription {
                providerStates[provider] = .failed(message: message)
            } else {
                let filtered = outcome.tracks.filter {
                    prefs.explicitContentFilter.allows(explicit: $0.isExplicit)
                }
                providerStates[provider] = .ready(count: filtered.count)
                if !filtered.isEmpty {
                    freshSections.append(OnlineTrackSection(provider: provider, tracks: filtered))
                }
            }
        }

        sections = freshSections.sorted { $0.provider.orderIndex < $1.provider.orderIndex }
        isSearching = false
        refreshCacheSize()
    }

    // MARK: - Cache

    /// Downloads a remote track to the stream cache for offline playback.
    /// This explicit path is the only way tracks enter the cache; streaming
    /// playback never downloads.
    public func downloadForOffline(_ track: Track) async {
        guard track.isRemote else { return }
        guard !track.isLive else {
            repository.bannerMessage = "Live streams cannot be downloaded."
            return
        }
        guard track.onlineProvider == .youTube else {
            repository.bannerMessage = "This provider does not support downloads yet."
            return
        }
        if cache.cachedFileURL(for: track.streamURL, identifier: track.onlineCacheKey) != nil {
            repository.recordDownloadedTrack(track)
            refreshPinnedCacheKeys()
            repository.bannerMessage = "\"\(track.title)\" is already downloaded."
            return
        }

        repository.bannerMessage = "Downloading \"\(track.title)\"…"
        do {
            let url = try await YouTubeMusicProvider.streamURL(
                for: track,
                quality: repository.preferences.streamQuality
            )
            _ = try await cache.localFile(for: url, identifier: track.onlineCacheKey)
            repository.recordDownloadedTrack(track)
            repository.bannerMessage = "Downloaded \"\(track.title)\" for offline playback."
            forgetMissingDownloads()
        } catch {
            repository.bannerMessage = "Download failed: \(error.localizedDescription)"
            repository.logError(category: "StreamCache", message: error.localizedDescription, trackId: track.id)
        }
    }

    /// Deletes a downloaded track's cached file and forgets its snapshot.
    public func removeDownload(_ track: Track) {
        if let identifier = track.onlineCacheKey {
            cache.removeDownload(identifier: identifier)
        }
        repository.forgetDownloadedTrack(track.id)
        refreshPinnedCacheKeys()
        refreshCacheSize()
        repository.bannerMessage = "Removed \"\(track.title)\" from downloads."
    }

    /// Deletes several downloaded tracks and forgets their snapshots.
    public func removeDownloads(_ tracks: [Track]) {
        for track in tracks {
            if let identifier = track.onlineCacheKey {
                cache.removeDownload(identifier: identifier)
            }
            repository.forgetDownloadedTrack(track.id)
        }
        refreshPinnedCacheKeys()
        refreshCacheSize()
        repository.bannerMessage = tracks.count == 1
            ? "Removed download."
            : "Removed \(tracks.count) downloads."
    }

    public func refreshCacheSize() {
        cacheSizeBytes = cache.totalSizeBytes()
    }

    public func clearStreamCache() {
        do {
            try cache.clear()
            cacheSizeBytes = 0
            // Files are gone, so the download registry and the green badges
            // must not keep claiming those tracks are available offline.
            for track in repository.downloadedRemoteTracks {
                repository.forgetDownloadedTrack(track.id)
            }
            refreshPinnedCacheKeys()
        } catch {
            repository.logError(category: "StreamCache", message: error.localizedDescription)
        }
    }

    public func applyCacheLimit() {
        // Setting maxCacheBytes prunes synchronously, so pins must be live
        // before the assignment (this also covers the init path).
        refreshPinnedCacheKeys()
        let megabytes = max(64, repository.preferences.streamCacheLimitMB)
        cache.maxCacheBytes = Int64(megabytes) * 1024 * 1024
        forgetMissingDownloads()
    }

    /// Rebuilds the cache pin set from the download registry. Tracks without
    /// an online cache key contribute nothing.
    public func refreshPinnedCacheKeys() {
        cache.pinnedCacheKeys = Set(
            repository.downloadedRemoteTracks.compactMap { $0.onlineCacheKey }
                .map { StreamCache.cacheKey(forIdentifier: $0) }
        )
    }

    /// Pinned downloads survive pruning, so this sweep only forgets tracks
    /// whose file disappeared some other way (manual deletion, clear). The
    /// registry must follow the files, or badges claim offline copies that
    /// are gone.
    private func forgetMissingDownloads() {
        for track in repository.downloadedRemoteTracks
        where cache.cachedFileURL(for: track.streamURL, identifier: track.onlineCacheKey) == nil {
            repository.forgetDownloadedTrack(track.id)
        }
        refreshPinnedCacheKeys()
        refreshCacheSize()
    }

    // MARK: - Availability

    private func isEnabled(_ id: MusicProviderID, prefs: SnoozyPreferences) -> Bool {
        switch id {
        case .youTube:
            return prefs.youtubeEnabled
        case .audius, .applePreview, .spotify:
            return false
        }
    }

    public var anyProviderEnabled: Bool {
        let prefs = repository.preferences
        return prefs.youtubeEnabled
    }

    public var cacheLimitLabel: String {
        "\(repository.preferences.streamCacheLimitMB) MB"
    }

    // MARK: - Internal work types

    private struct ProviderJob {
        let id: MusicProviderID
        let run: @Sendable () async throws -> [OnlineTrack]
    }

    private struct ProviderOutcome: Sendable {
        let id: MusicProviderID
        let tracks: [OnlineTrack]
        let errorDescription: String?
        let notConfiguredReason: String?
    }
}
