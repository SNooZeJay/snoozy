import SwiftUI
import UIKit

@main
public struct SnoozyApp: App {
    @StateObject private var repository: LibraryRepository
    @StateObject private var playback: PlaybackController
    @StateObject private var streaming: StreamingService
    @State private var foregroundScanThrottle = ForegroundScanThrottle()
    @Environment(\.scenePhase) private var scenePhase

    public init() {
        SnoozyFontRegistrar.registerBundledFontsIfNeeded()

        let accentUIColor = UIColor(red: 16.0 / 255.0, green: 185.0 / 255.0, blue: 129.0 / 255.0, alpha: 1.0)
        UINavigationBar.appearance().tintColor = accentUIColor
        UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = accentUIColor

        let store = SnoozyStore()
        let repo = LibraryRepository(store: store)
        let streamCache = StreamCache(
            directory: store.artworkCacheURL
                .deletingLastPathComponent()
                .appendingPathComponent("StreamCache", isDirectory: true)
        )
        let pb = PlaybackController(
            repository: repo,
            streamCache: streamCache,
            streamResolver: { track in
                try await YouTubeMusicProvider.streamURL(for: track, quality: repo.preferences.streamQuality)
            }
        )
        let streamingService = StreamingService(
            repository: repo,
            cache: streamCache
        )
        _repository = StateObject(wrappedValue: repo)
        _playback = StateObject(wrappedValue: pb)
        _streaming = StateObject(wrappedValue: streamingService)
    }

    public var body: some Scene {
        WindowGroup {
            RootScaffoldView(repository: repository, playback: playback, streaming: streaming)
                .task {
                    await repository.seedShowcaseLibraryIfNeeded()
                    await repository.scanLibrary()
                    foregroundScanThrottle.recordScan(at: .now)
                    playback.restoreColdStartIfNeeded()
                    if playback.activeTrack == nil, let first = repository.recentTracks.first ?? repository.sortedSongs.first {
                        playback.prepareInitialTrackIfNeeded(first, queue: repository.sortedSongs)
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    guard newPhase == .active, foregroundScanThrottle.shouldScan(at: .now) else { return }
                    foregroundScanThrottle.recordScan(at: .now)
                    Task {
                        await repository.scanLibrary()
                        playback.restoreColdStartIfNeeded()
                    }
                }
                .onOpenURL { url in
                    Task {
                        await repository.importFiles(from: [url])
                    }
                }
        }
    }
}
