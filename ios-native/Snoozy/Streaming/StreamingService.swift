import Combine
import Foundation

/// Orchestrates the enabled catalogs. Every provider reports its own state so the
/// search screen can show why results are missing instead of silently lying.
@MainActor
public final class StreamingService: ObservableObject {
    public let cache: StreamCache

    @Published public private(set) var sections: [OnlineTrackSection] = []
    @Published public private(set) var trendingTracks: [OnlineTrack] = []
    @Published public private(set) var providerStates: [MusicProviderID: StreamingProviderState] = [:]
    @Published public private(set) var isSearching: Bool = false
    @Published public private(set) var isTrendingLoading: Bool = false
    @Published public private(set) var lastQuery: String = ""
    @Published public private(set) var cacheSizeBytes: Int64 = 0

    private let repository: LibraryRepository
    private var searchGeneration = 0
    private var cancellables = Set<AnyCancellable>()
    private var didAttemptTrending = false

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

        if prefs.audiusEnabled {
            jobs.append(ProviderJob(id: .audius) {
                try await AudiusProvider.search(query: trimmed, limit: 25)
            })
        }
        if prefs.applePreviewsEnabled {
            jobs.append(ProviderJob(id: .applePreview) {
                try await ApplePreviewProvider.search(query: trimmed, limit: 25)
            })
        }
        if prefs.youtubeEnabled {
            jobs.append(ProviderJob(id: .youTube) {
                try await YouTubeMusicProvider.search(query: trimmed, limit: 25)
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

    // MARK: - Trending

    public func loadTrendingIfNeeded() async {
        guard !didAttemptTrending else { return }
        guard repository.preferences.audiusEnabled else { return }
        didAttemptTrending = true
        isTrendingLoading = true
        do {
            trendingTracks = try await AudiusProvider.trending(limit: 20)
            providerStates[.audius] = .ready(count: trendingTracks.count)
        } catch {
            providerStates[.audius] = .failed(message: error.localizedDescription)
        }
        isTrendingLoading = false
    }

    public func retryTrending() async {
        didAttemptTrending = false
        await loadTrendingIfNeeded()
    }

    // MARK: - Cache

    public func refreshCacheSize() {
        cacheSizeBytes = cache.totalSizeBytes()
    }

    public func clearStreamCache() {
        do {
            try cache.clear()
            cacheSizeBytes = 0
        } catch {
            repository.logError(category: "StreamCache", message: error.localizedDescription)
        }
    }

    public func applyCacheLimit() {
        let megabytes = max(64, repository.preferences.streamCacheLimitMB)
        cache.maxCacheBytes = Int64(megabytes) * 1024 * 1024
    }

    // MARK: - Availability

    public var anyProviderEnabled: Bool {
        let prefs = repository.preferences
        return prefs.youtubeEnabled || prefs.audiusEnabled || prefs.applePreviewsEnabled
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
