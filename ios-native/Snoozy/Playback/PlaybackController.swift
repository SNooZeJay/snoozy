import AVFoundation
import Combine
import Foundation
import MediaPlayer
import SwiftUI
import UIKit

@MainActor
public final class PlaybackController: NSObject, ObservableObject {
    private let repository: LibraryRepository

    @Published public private(set) var activeTrack: Track? = nil
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var queueTracks: [Track] = []
    @Published public private(set) var queueIndex: Int = -1
    // High-frequency transport values stay unpublished so observing screens do not
    // rebuild at meter rate. Timeline-driven leaf views read them directly.
    public private(set) var positionSeconds: Double = 0.0
    @Published public private(set) var durationSeconds: Double = 0.0
    @Published public private(set) var repeatMode: RepeatState = .off
    @Published public private(set) var shuffle: Bool = false
    @Published public private(set) var playbackRate: Double = 1.0
    @Published public private(set) var volume: Double = 1.0
    @Published public private(set) var activeLyrics: ParsedLyrics? = nil
    @Published public private(set) var activePalette: ArtworkPalette = .emeraldDefault
    public private(set) var audioLevels: AudioReactiveLevels = .zero
    @Published public var playbackError: String? = nil
    @Published public private(set) var isBuffering: Bool = false

    private let audioEngine: SnoozyAudioEngine
    private let streamCache: StreamCache?
    /// Resolves an expiring provider stream URL on demand. Queue tracks carry
    /// metadata only; the payload URL is fetched the moment playback starts.
    private let streamResolver: (@Sendable (Track) async throws -> URL)?
    private var remoteLoadID = UUID()
    private var streamResolveTask: Task<Void, Never>?
    private var streamingPlayer: AVPlayer?
    private var currentStreamURL: URL?
    private let streamMeter = StreamBurstMeter()
    private let streamEQProcessor = StreamEQProcessor()
    /// Set by the full-screen player while visible. Stream level bursts
    /// decode a second copy of the audio, so they only run on screen.
    public var isReactiveMeteringVisible: Bool = false
    private var streamingEndObserver: NSObjectProtocol?
    private var streamingFailureObserver: NSObjectProtocol?
    private var streamingStallSeconds: Double = 0
    private var didStallRestart: Bool = false
    private var progressTimer: Timer? = nil
    private var automixTimer: Timer? = nil
    private var isAutomixTransitioning: Bool = false
    private var preloadedNextTrackId: String? = nil
    private var automixPreResolvedURL: URL?
    private var automixSecondaryPlayer: AVPlayer?
    private var automixFadeGeneration = UUID()
    private var automixFadeTimer: Timer?
    private var ticksSinceSave: Int = 0
    private var coldStartRestored: Bool = false
    private var interruptionState = PlaybackInterruptionState()
    private var listeningTracker = PlaybackListeningTracker()
    private var sessionStartedAtMs: Int64? = nil
    private var originalQueueTracks: [Track] = []
    private var isAppInForeground: Bool = true
    private var cachedNowPlayingArtworkKey: String? = nil
    private var cachedNowPlayingArtwork: MPMediaItemArtwork? = nil
    /// Downloaded cover for the active remote track, keyed by its artwork
    /// URL so a stale image can never attach to a different track.
    private var nowPlayingRemoteArtwork: (key: String, image: UIImage)? = nil
    /// Set when a track-end event has been handled for the current load, so
    /// duplicate completion events cannot advance the queue twice.
    private var didHandleTrackFinish: Bool = false
    private var activeLyricsOverride: String? = nil
    /// Session cache of provider/local lyric resolutions keyed by track ID,
    /// including negative results, so replaying a track does not repeat the
    /// YouTube Music and LRCLIB requests. Custom overrides bypass it.
    private var lyricsCache: [String: ParsedLyrics?] = [:]
    private var notificationTokens: [NSObjectProtocol] = []
    private var cancellables = Set<AnyCancellable>()

    public init(
        repository: LibraryRepository,
        streamCache: StreamCache? = nil,
        streamResolver: (@Sendable (Track) async throws -> URL)? = nil
    ) {
        self.repository = repository
        self.streamCache = streamCache
        self.streamResolver = streamResolver
        self.audioEngine = SnoozyAudioEngine()
        super.init()
        audioEngine.onTrackFinished = { [weak self] in
            self?.handleTrackFinished()
        }
        configureAudioSession()
        configureRemoteCommands()
        observeAudioNotifications()
        observeLibraryChanges()
        observePreferences()
    }

    deinit {
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }

    public func restoreColdStartIfNeeded() {
        guard !coldStartRestored else { return }
        let tracks = repository.tracks
        guard !tracks.isEmpty else { return }
        coldStartRestored = true

        let byId = Dictionary(
            tracks.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let saved = repository.store.load().playbackSession
        guard let resolved = PlaybackQueueOps.resolvePlaybackSession(session: saved, tracksById: byId) else {
            return
        }

        self.originalQueueTracks = resolved.queueTracks
        self.queueTracks = resolved.queueTracks
        self.queueIndex = resolved.activeIndex
        self.activeTrack = resolved.activeTrack
        self.positionSeconds = resolved.positionSeconds
        self.durationSeconds = resolved.activeTrack.duration
        self.shuffle = resolved.shuffle
        self.repeatMode = resolved.repeatMode
        self.playbackRate = resolved.playbackRate

        preparePlayer(for: resolved.activeTrack, seekTo: resolved.positionSeconds, autoPlay: false)
        loadAuxiliaryTrackData(for: resolved.activeTrack)
        updateNowPlayingInfo()
    }

    public func prepareInitialTrackIfNeeded(_ track: Track, queue: [Track]) {
        guard activeTrack == nil else { return }
        let ordered = queue.isEmpty ? [track] : queue
        self.originalQueueTracks = ordered
        self.queueTracks = ordered
        self.queueIndex = ordered.firstIndex(where: { $0.id == track.id }) ?? 0
        self.activeTrack = track
        self.positionSeconds = 0.0
        self.durationSeconds = track.duration
        preparePlayer(for: track, seekTo: 0.0, autoPlay: false)
        loadAuxiliaryTrackData(for: track)
        persistSession()
    }

    public func playTrack(
        _ track: Track,
        queue: [Track] = [],
        shuffleOverride: Bool? = nil,
        repeatOverride: RepeatState? = nil
    ) {
        triggerHaptic(.light)
        flushCurrentPlayHistoryIfQualified()

        let baseQueue: [Track] = {
            if !queue.isEmpty {
                return queue.contains(where: { $0.id == track.id }) ? queue : ([track] + queue)
            }
            let all = repository.sortedSongs
            return all.contains(where: { $0.id == track.id }) ? all : [track]
        }()

        self.originalQueueTracks = baseQueue

        let nextShuffle = shuffleOverride ?? self.shuffle
        let nextRepeat = repeatOverride ?? self.repeatMode

        let orderedQueue: [Track]
        if nextShuffle {
            let others = baseQueue.filter { $0.id != track.id }.shuffled()
            orderedQueue = [track] + others
        } else {
            orderedQueue = baseQueue
        }

        let startIdx = orderedQueue.firstIndex(where: { $0.id == track.id }) ?? 0

        self.queueTracks = orderedQueue
        self.queueIndex = startIdx
        self.activeTrack = track
        self.shuffle = nextShuffle
        self.repeatMode = nextRepeat
        self.positionSeconds = 0.0
        self.durationSeconds = track.duration
        self.listeningTracker.start(atMs: 0)
        self.playbackError = nil

        repository.recordRecent(track)
        preparePlayer(for: track, seekTo: 0.0, autoPlay: true)
        loadAuxiliaryTrackData(for: track)
        persistSession()
    }

    public func togglePlayback() {
        triggerHaptic(.light)
        // Buffering still counts as playing intent, so pause must work while
        // the stream URL is being resolved. Only a tap that tries to start
        // something new waits for the buffering state to clear.
        if isBuffering && !isPlaying { return }
        if isPlaying {
            pause()
            return
        }

        if let player = streamingPlayer {
            didHandleTrackFinish = false
            do {
                try AVAudioSession.sharedInstance().setActive(true)
                player.play()
                player.rate = Float(playbackRate)
                isPlaying = true
                sessionStartedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
                startProgressTimer()
                refreshAutomixPreparation()
                updateNowPlayingInfo()
            } catch {
                playbackError = error.localizedDescription
                repository.logError(category: "Playback", message: error.localizedDescription, trackId: activeTrack?.id)
            }
            return
        }

        if !audioEngine.hasScheduledTrack, let active = activeTrack {
            preparePlayer(for: active, seekTo: positionSeconds, autoPlay: true)
            return
        }

        if !audioEngine.hasScheduledTrack, let first = repository.sortedSongs.first {
            playTrack(first, queue: repository.sortedSongs)
            return
        }

        didHandleTrackFinish = false
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try audioEngine.play()
            isPlaying = true
            sessionStartedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
            startProgressTimer()
            refreshAutomixPreparation()
            updateNowPlayingInfo()
        } catch {
            playbackError = error.localizedDescription
            repository.logError(category: "Playback", message: error.localizedDescription, trackId: activeTrack?.id)
        }
    }

    public func pause() {
        // A pending extraction must not start audio after the user pauses.
        streamResolveTask?.cancel()
        streamResolveTask = nil
        remoteLoadID = UUID()
        isBuffering = false
        cancelStreamAutomix()
        streamingPlayer?.pause()
        audioEngine.pause()
        isPlaying = false
        audioLevels = .zero
        automixTimer?.invalidate()
        automixTimer = nil
        stopProgressTimer()
        finishActiveListeningSession()
        persistSession()
        updateNowPlayingInfo()
    }

    public func next() {
        triggerHaptic(.light)
        guard !queueTracks.isEmpty else { return }
        flushCurrentPlayHistoryIfQualified()

        let nextIdx: Int
        if queueIndex + 1 < queueTracks.count {
            nextIdx = queueIndex + 1
        } else {
            nextIdx = 0
        }
        jumpToQueueIndex(nextIdx, autoPlay: true)
    }

    public func previous() {
        triggerHaptic(.light)
        guard !queueTracks.isEmpty else { return }
        let currentPos = activePositionSeconds
        if PlaybackQueueOps.shouldRestartOnPrevious(positionSeconds: currentPos) {
            seek(to: 0.0)
            return
        }
        flushCurrentPlayHistoryIfQualified()
        let prevIdx = queueIndex > 0 ? (queueIndex - 1) : (queueTracks.count - 1)
        jumpToQueueIndex(prevIdx, autoPlay: true)
    }

    public func seek(to seconds: Double) {
        cancelStreamAutomix()
        didHandleTrackFinish = false
        let clamped = max(0.0, min(seconds, max(durationSeconds, 0.0)))
        if let streamingPlayer {
            streamingPlayer.seek(to: CMTime(seconds: clamped, preferredTimescale: 600))
        } else {
            do {
                try audioEngine.seek(to: clamped)
            } catch {
                repository.logError(category: "Playback", message: error.localizedDescription, trackId: activeTrack?.id)
            }
        }
        positionSeconds = clamped
        listeningTracker.reposition(toMs: Int64(clamped * 1000.0))
        refreshAutomixPreparation()
        persistSession()
        updateNowPlayingInfo()
    }

    public func playNext(_ track: Track) {
        triggerHaptic(.soft)
        if queueTracks.isEmpty {
            playTrack(track, queue: [track])
            return
        }
        let ids = queueTracks.map(\.id)
        let mutation = PlaybackQueueOps.playNextOrder(
            queue: ids,
            activeIndex: queueIndex,
            trackId: track.id
        )
        guard mutation.insertIndex >= 0 else { return }
        var updated = queueTracks
        if mutation.removeIndex >= 0, updated.indices.contains(mutation.removeIndex) {
            updated.remove(at: mutation.removeIndex)
        }
        let target = min(max(0, mutation.insertIndex), updated.count)
        updated.insert(track, at: target)
        queueTracks = updated
        queueIndex = PlaybackQueueOps.activeIndexAfterPlayNext(
            currentIndex: queueIndex,
            mutation: mutation
        )
        repository.bannerMessage = "Playing \"\(track.title)\" next."
        persistSession()
        refreshAutomixPreparation()
    }

    public func addToQueue(_ track: Track) {
        triggerHaptic(.soft)
        if queueTracks.isEmpty {
            playTrack(track, queue: [track])
            return
        }
        guard !queueTracks.contains(where: { $0.id == track.id }) else {
            repository.bannerMessage = "\"\(track.title)\" is already in the queue."
            return
        }
        queueTracks.append(track)
        repository.bannerMessage = "Added \"\(track.title)\" to queue."
        persistSession()
        refreshAutomixPreparation()
    }

    /// Replaces what plays next without touching the active track, so a radio
    /// station can be started mid-song without restarting it.
    public func replaceUpcomingQueue(with tracks: [Track]) {
        guard let active = activeTrack else {
            if let first = tracks.first {
                playTrack(first, queue: tracks)
            }
            return
        }
        let current = queueTracks.indices.contains(queueIndex) ? queueTracks[queueIndex] : active
        let upcoming = tracks.filter { $0.id != current.id }
        originalQueueTracks = [current] + upcoming
        queueTracks = [current] + upcoming
        queueIndex = 0
        persistSession()
        refreshAutomixPreparation()
        updateNowPlayingInfo()
    }

    public func playQueueItem(at index: Int) {
        guard queueTracks.indices.contains(index) else { return }
        triggerHaptic(.light)
        flushCurrentPlayHistoryIfQualified()
        jumpToQueueIndex(index, autoPlay: true)
    }

    public func moveQueueItem(from: Int, to: Int) {
        guard queueTracks.indices.contains(from),
              queueTracks.indices.contains(to),
              from != to
        else { return }
        var updated = queueTracks
        let item = updated.remove(at: from)
        updated.insert(item, at: to)
        queueTracks = updated
        queueIndex = PlaybackQueueOps.activeIndexAfterMove(
            currentIndex: queueIndex,
            from: from,
            to: to
        )
        persistSession()
        refreshAutomixPreparation()
    }

    public func removeQueueItem(at index: Int) {
        guard queueTracks.indices.contains(index) else { return }
        let removingActive = (index == queueIndex)
        queueTracks.remove(at: index)
        if queueTracks.isEmpty {
            clearQueue()
            return
        }
        if removingActive {
            let nextIdx = min(index, queueTracks.count - 1)
            jumpToQueueIndex(nextIdx, autoPlay: isPlaying)
        } else if let active = activeTrack, let newIdx = queueTracks.firstIndex(where: { $0.id == active.id }) {
            queueIndex = newIdx
            persistSession()
            refreshAutomixPreparation()
        }
    }

    public func clearQueue() {
        flushCurrentPlayHistoryIfQualified()
        finishActiveListeningSession()
        stopProgressTimer()
        automixTimer?.invalidate()
        automixTimer = nil
        isAutomixTransitioning = false
        preloadedNextTrackId = nil
        isBuffering = false
        remoteLoadID = UUID()
        streamResolveTask?.cancel()
        streamResolveTask = nil
        audioEngine.stop()
        stopStreamingPlayer()
        activeTrack = nil
        isPlaying = false
        queueTracks = []
        queueIndex = -1
        positionSeconds = 0.0
        durationSeconds = 0.0
        activeLyrics = nil
        _ = repository.store.update { $0.playbackSession = nil }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    public func cycleRepeat() {
        triggerHaptic(.selection)
        repeatMode = repeatMode.next()
        persistSession()
        refreshAutomixPreparation()
    }

    public func toggleShuffle() {
        triggerHaptic(.selection)
        shuffle.toggle()
        guard let active = activeTrack, queueTracks.count > 1 else {
            persistSession()
            refreshAutomixPreparation()
            return
        }
        if shuffle {
            if originalQueueTracks.isEmpty {
                originalQueueTracks = queueTracks
            }
            let others = queueTracks.filter { $0.id != active.id }.shuffled()
            queueTracks = [active] + others
            queueIndex = 0
        } else {
            let validById = Dictionary(
                queueTracks.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            var restored = originalQueueTracks.compactMap { validById[$0.id] }
            for extra in queueTracks where !restored.contains(where: { $0.id == extra.id }) {
                restored.append(extra)
            }
            if !restored.isEmpty {
                queueTracks = restored
                queueIndex = restored.firstIndex(where: { $0.id == active.id }) ?? 0
            }
        }
        persistSession()
        refreshAutomixPreparation()
    }

    public func setSpeed(_ speed: Double) {
        triggerHaptic(.selection)
        let clamped = PlaybackQueueOps.clampPlaybackSpeed(speed)
        playbackRate = clamped
        audioEngine.setRate(clamped)
        // Setting AVPlayer.rate starts playback. Only retime a stream that is
        // already meant to be playing, or changing speed while paused would
        // resume audio.
        if isPlaying {
            streamingPlayer?.rate = Float(clamped)
            automixSecondaryPlayer?.rate = Float(clamped)
        }
        persistSession()
        refreshAutomixPreparation()
        updateNowPlayingInfo()
    }

    public func setVolume(_ newVolume: Double) {
        let clamped = min(1.0, max(0.0, newVolume))
        volume = clamped
        audioEngine.setVolume(clamped)
        streamingPlayer?.volume = Float(clamped)
    }

    public func previewEqualizer(enabled: Bool, gainsDb: [Double], preampDb: Double) {
        audioEngine.applyEqualizer(enabled: enabled, gainsDb: gainsDb, preampDb: preampDb)
        streamEQProcessor.update(enabled: enabled, gainsDb: gainsDb, preampDb: preampDb)
    }

    private func handleTrackFinished() {
        guard !didHandleTrackFinish else { return }
        didHandleTrackFinish = true
        flushCurrentPlayHistoryIfQualified()

        switch repeatMode {
        case .one:
            if let active = activeTrack {
                listeningTracker.start(atMs: 0)
                preparePlayer(for: active, seekTo: 0.0, autoPlay: true)
            }
        case .all:
            next()
        case .off:
            if queueIndex + 1 < queueTracks.count {
                jumpToQueueIndex(queueIndex + 1, autoPlay: true)
            } else {
                isPlaying = false
                positionSeconds = 0.0
                try? audioEngine.seek(to: 0.0)
                // Rewind the stream player too; an AVPlayer left at the end
                // ignores play() until it is seeked.
                streamingPlayer?.seek(to: .zero)
                stopProgressTimer()
                finishActiveListeningSession()
                persistSession()
                updateNowPlayingInfo()
            }
        }
    }

    private func jumpToQueueIndex(_ index: Int, autoPlay: Bool) {
        guard queueTracks.indices.contains(index) else { return }
        let track = queueTracks[index]
        queueIndex = index
        activeTrack = track
        positionSeconds = 0.0
        durationSeconds = track.duration
        listeningTracker.start(atMs: 0)
        if autoPlay {
            repository.recordRecent(track)
        }
        preparePlayer(for: track, seekTo: 0.0, autoPlay: autoPlay)
        loadAuxiliaryTrackData(for: track)
        persistSession()
    }

    private func preparePlayer(for track: Track, seekTo seconds: Double, autoPlay: Bool) {
        didHandleTrackFinish = false
        finishActiveListeningSession()
        stopProgressTimer()
        automixTimer?.invalidate()
        automixTimer = nil
        isAutomixTransitioning = false
        preloadedNextTrackId = nil
        audioLevels = .zero
        remoteLoadID = UUID()
        streamResolveTask?.cancel()
        streamResolveTask = nil
        stopStreamingPlayer()
        streamingStallSeconds = 0
        didStallRestart = false

        if track.isRemote {
            prepareRemoteTrack(track, seekTo: seconds, autoPlay: autoPlay)
            return
        }

        let url = repository.fileURL(for: track)
        guard FileManager.default.fileExists(atPath: url.path) else {
            let msg = "Audio file not found: \(track.relativePath)"
            playbackError = msg
            isPlaying = false
            repository.logError(category: "MissingFile", message: msg, trackId: track.id)
            return
        }

        startPlayer(with: url, track: track, seekTo: seconds, autoPlay: autoPlay)
    }

    /// Remote playback streams through AVPlayer only. Downloading is
    /// optional and user-initiated (Download for Offline, download toggles);
    /// playing a track never writes to the cache. A track with an existing
    /// explicit download plays from the local file instead. A newer
    /// selection invalidates the pending load. YouTube Music resolves its
    /// stream URL here, lazily, because the URL expires.
    private func prepareRemoteTrack(_ track: Track, seekTo seconds: Double, autoPlay: Bool) {
        guard let streamCache else {
            playbackError = "Streaming is not configured in this build."
            isPlaying = false
            isBuffering = false
            updateNowPlayingInfo()
            return
        }

        audioEngine.stop()
        isPlaying = false
        playbackError = nil
        durationSeconds = track.duration
        positionSeconds = 0.0

        // A cached download skips both the network and the extraction pass.
        if let cached = streamCache.cachedFileURL(
            for: track.streamURL,
            identifier: track.onlineCacheKey
        ) {
            startPlayer(with: cached, track: track, seekTo: seconds, autoPlay: autoPlay)
            return
        }

        // Play is an intent: keep the transport in the playing state while
        // the URL resolves, instead of dropping back to Play during every
        // buffering pass. `pause()` invalidates the load.
        isPlaying = autoPlay
        isBuffering = true
        let loadID = UUID()
        remoteLoadID = loadID
        updateNowPlayingInfo()
        streamResolveTask = Task { [weak self] in
            guard let self else { return }
            var attempt = 1
            while true {
                do {
                    let remoteURL = try await self.resolveStreamURL(for: track)
                    await MainActor.run {
                        guard self.remoteLoadID == loadID,
                              self.activeTrack?.id == track.id
                        else { return }
                        self.streamResolveTask = nil
                        self.startStreamingPlayback(url: remoteURL, track: track, seekTo: seconds, autoPlay: autoPlay)
                    }
                    return
                } catch {
                    if Task.isCancelled { return }

                    let canRetry = attempt < StreamRetryPolicy.maxAttempts
                        && StreamRetryPolicy.isRetryable(error)
                    if canRetry {
                        try? await Task.sleep(for: StreamRetryPolicy.delayBeforeRetry(attempt: attempt))
                        if Task.isCancelled { return }
                        attempt += 1
                        continue
                    }

                    let attemptsUsed = attempt
                    await MainActor.run {
                        guard self.remoteLoadID == loadID else { return }
                        self.streamResolveTask = nil
                        self.isBuffering = false
                        self.isPlaying = false
                        // A download that finished mid-retry is still the best
                        // outcome, and it is the only one that works offline.
                        if let cached = self.streamCache?.cachedFileURL(
                            for: track.streamURL,
                            identifier: track.onlineCacheKey
                        ) {
                            self.playbackError = nil
                            self.startPlayer(with: cached, track: track, seekTo: seconds, autoPlay: autoPlay)
                            return
                        }
                        let msg = StreamRetryPolicy.userMessage(for: error, isOffline: false)
                        self.playbackError = msg
                        self.repository.logError(
                            category: "StreamCache",
                            message: "Stream resolution failed after \(attemptsUsed) attempt(s): \(error.localizedDescription)",
                            trackId: track.id
                        )
                        self.updateNowPlayingInfo()
                    }
                    return
                }
            }
        }
    }

    private var activePositionSeconds: Double {
        if let streamingPlayer {
            let seconds = CMTimeGetSeconds(streamingPlayer.currentTime())
            return seconds.isFinite ? max(0.0, seconds) : 0.0
        }
        return audioEngine.currentTime()
    }

    private func startStreamingPlayback(url: URL, track: Track, seekTo: Double, autoPlay: Bool) {
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        streamingPlayer = player
        currentStreamURL = url
        player.volume = Float(volume)
        applyStreamEQ(to: item)
        if seekTo > 0 {
            player.seek(to: CMTime(seconds: seekTo, preferredTimescale: 600))
        }
        observeStreamItem(item, track: track)
        isPlaying = false
        if autoPlay {
            activateAudioSession(for: track)
            player.play()
            player.rate = Float(playbackRate)
            isBuffering = true
            isPlaying = true
            sessionStartedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
            startProgressTimer()
        } else {
            isBuffering = false
        }
        refreshAutomixPreparation()
        updateNowPlayingInfo()
    }

    /// Attaches end/failure observers for the item actually playing. Also
    /// used when an automix fade promotes the incoming player.
    private func observeStreamItem(_ item: AVPlayerItem, track: Track) {
        if let observer = streamingEndObserver {
            NotificationCenter.default.removeObserver(observer)
            streamingEndObserver = nil
        }
        if let observer = streamingFailureObserver {
            NotificationCenter.default.removeObserver(observer)
            streamingFailureObserver = nil
        }
        streamingEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.streamingPlayer?.currentItem === item,
                      self.activeTrack?.id == track.id
                else { return }
                self.handleTrackFinished()
            }
        }
        streamingFailureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.streamingPlayer?.currentItem === item,
                      self.activeTrack?.id == track.id
                else { return }
                self.stopStreamingPlayer()
                self.isBuffering = false
                self.isPlaying = false
                let msg = "Unable to stream \"\(track.title)\" right now. Try again."
                self.playbackError = msg
                self.repository.logError(category: "StreamCache", message: msg, trackId: track.id)
            }
        }
    }

    private func stopStreamingPlayer() {
        if let observer = streamingEndObserver {
            NotificationCenter.default.removeObserver(observer)
            streamingEndObserver = nil
        }
        if let failureObserver = streamingFailureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
            streamingFailureObserver = nil
        }
        automixFadeGeneration = UUID()
        automixFadeTimer?.invalidate()
        automixFadeTimer = nil
        automixSecondaryPlayer?.pause()
        automixSecondaryPlayer = nil
        isAutomixTransitioning = false
        streamingPlayer?.pause()
        streamingPlayer?.currentItem?.audioMix = nil
        streamingPlayer = nil
        // SABR tracks play from an assembled temp file; drop it on stop so
        // repeated plays do not accumulate copies in tmp.
        if let url = currentStreamURL, url.isFileURL,
           url.lastPathComponent.hasPrefix("sabr-") {
            try? FileManager.default.removeItem(at: url)
        }
        currentStreamURL = nil
        streamMeter.cancel()
    }

    /// Stops an in-flight stream crossfade and restores the outgoing
    /// player's volume. Used when the user pauses or seeks mid-fade.
    private func cancelStreamAutomix() {
        guard automixSecondaryPlayer != nil else { return }
        automixFadeTimer?.invalidate()
        automixFadeTimer = nil
        automixFadeGeneration = UUID()
        automixSecondaryPlayer?.pause()
        automixSecondaryPlayer = nil
        isAutomixTransitioning = false
        if let player = streamingPlayer {
            player.volume = Float(volume)
        }
    }

    /// Runs the shared EQ settings on a stream through an audio processing
    /// tap. The processor checks the enabled flag per block, so the tap can
    /// stay attached while EQ is off.
    private func applyStreamEQ(to item: AVPlayerItem) {
        let prefs = repository.preferences
        streamEQProcessor.update(
            enabled: prefs.equalizerEnabled,
            gainsDb: prefs.equalizerBandGains,
            preampDb: prefs.equalizerPreampDb
        )
        guard let tap = streamEQProcessor.makeTap() else { return }
        Task { [weak self] in
            guard let self,
                  self.streamingPlayer?.currentItem === item,
                  let track = try? await item.asset.loadTracks(withMediaType: .audio).first,
                  self.streamingPlayer?.currentItem === item
            else { return }
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.audioTapProcessor = tap
            let mix = AVMutableAudioMix()
            mix.inputParameters = [parameters]
            item.audioMix = mix
        }
    }

    /// Runs provider extraction off the main actor behind a timeout, so a
    /// stuck extraction cannot freeze the UI or buffer forever.
    private func resolveStreamURL(for track: Track) async throws -> URL {
        // Providers that resolve on demand must re-resolve. A persisted
        // snapshot URL expires, so trusting it strands favorites and recents.
        if track.onlineProvider?.resolvesStreamsOnDemand != true,
           let direct = track.streamURL {
            return direct
        }
        guard let resolver = streamResolver else {
            throw StreamingError.notConfigured("This track needs a stream resolver.")
        }
        return try await StreamResolutionTimeout.run(after: .seconds(45)) {
            try await resolver(track)
        }
    }

    private func startPlayer(with url: URL, track: Track, seekTo seconds: Double, autoPlay: Bool) {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
            if autoPlay {
                try AVAudioSession.sharedInstance().setActive(true)
            }
            let duration = try audioEngine.load(
                url: url,
                startAt: seconds,
                rate: playbackRate,
                volume: volume
            )
            durationSeconds = duration > 0 ? duration : track.duration
            positionSeconds = (seconds > 0 && seconds < durationSeconds) ? seconds : 0.0
            listeningTracker.reposition(toMs: Int64(positionSeconds * 1000.0))

            if autoPlay {
                try audioEngine.play()
                isPlaying = true
                sessionStartedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
                startProgressTimer()
            } else {
                isPlaying = false
            }
            isBuffering = false
            refreshAutomixPreparation()
            updateNowPlayingInfo()
        } catch {
            let msg = "Unable to play \"\(track.title)\": \(error.localizedDescription)"
            playbackError = msg
            isPlaying = false
            isBuffering = false
            audioLevels = .zero
            repository.logError(category: "AudioEngine", message: msg, trackId: track.id)
        }
    }

    private func resolvedLocalURL(for track: Track) -> URL? {
        if track.isRemote {
            guard let streamCache else { return nil }
            return streamCache.cachedFileURL(
                for: track.streamURL,
                identifier: track.onlineCacheKey
            )
        }
        let url = repository.fileURL(for: track)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func loadAuxiliaryTrackData(for track: Track) {
        let docsURL = repository.store.documentsURL
        let artPath = track.artworkPath
        let customLyrics = repository.lyricsOverride(for: track.id)
        Task {
            var palette = ArtworkPaletteExtractor.extract(from: artPath)
            let lyrics: ParsedLyrics?
            if let customLyrics {
                lyrics = LyricsEngine.parseLrc(customLyrics, sourceLabel: "Snoozy Lyrics")
            } else {
                var resolved: ParsedLyrics?
                if let cached = lyricsCache[track.id] {
                    resolved = cached
                } else {
                    resolved = await AudioScanner.loadLyrics(for: track, documentsURL: docsURL)
                    if resolved == nil, track.onlineProvider == .youTube, let videoID = track.onlineID {
                        resolved = try? await YouTubeMusicProvider.lyrics(videoID: videoID)
                    }
                    if resolved == nil {
                        resolved = await LRCLibLyricsProvider.lyrics(for: track)
                    }
                    lyricsCache[track.id] = resolved
                }
                lyrics = resolved
            }
            // Online tracks carry no local artwork file. Download the cover
            // so the palette and the Lock Screen artwork use the real image
            // instead of the generated fallback. Keyed by URL: a late
            // completion for a previous track is discarded by the ID check.
            var remoteImage: UIImage?
            if artPath == nil,
               let artworkKey = track.artworkURLString, !artworkKey.isEmpty,
               let artworkURL = track.remoteArtworkURL {
                var request = URLRequest(url: artworkURL)
                request.timeoutInterval = 10
                if let (data, response) = try? await URLSession.shared.data(for: request),
                   let http = response as? HTTPURLResponse,
                   (200..<300).contains(http.statusCode),
                   let image = UIImage(data: data) {
                    remoteImage = image
                    palette = ArtworkPaletteExtractor.extract(from: image, cacheKey: artworkKey)
                }
            }
            await MainActor.run {
                if self.activeTrack?.id == track.id {
                    self.activePalette = palette
                    if let remoteImage, let artworkKey = track.artworkURLString {
                        self.nowPlayingRemoteArtwork = (key: artworkKey, image: remoteImage)
                    } else if self.nowPlayingRemoteArtwork?.key != track.artworkURLString {
                        self.nowPlayingRemoteArtwork = nil
                    }
                    self.activeLyrics = lyrics
                    self.activeLyricsOverride = customLyrics
                    self.cachedNowPlayingArtworkKey = nil
                    self.updateNowPlayingInfo()
                }
            }
        }
    }

    private func startProgressTimer() {
        stopProgressTimer()
        ticksSinceSave = 0
        let interval: TimeInterval = isAppInForeground ? 0.05 : 0.50
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sampleProgress()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        progressTimer = timer
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    private func sampleProgress() {
        let isStreaming = streamingPlayer != nil
        guard isStreaming || audioEngine.hasScheduledTrack else { return }
        let pos = max(0.0, activePositionSeconds)
        positionSeconds = pos
        if isStreaming, let player = streamingPlayer {
            if player.timeControlStatus == .playing {
                isBuffering = false
                streamingStallSeconds = 0
            } else if isPlaying {
                streamingStallSeconds += isAppInForeground ? 0.05 : 0.5
                if streamingStallSeconds > 30, !didStallRestart, let active = activeTrack {
                    didStallRestart = true
                    streamingStallSeconds = 0
                    preparePlayer(for: active, seekTo: positionSeconds, autoPlay: true)
                    return
                }
            }
            if let item = player.currentItem {
                let itemDuration = CMTimeGetSeconds(item.duration)
                if itemDuration.isFinite, itemDuration > 0, abs(durationSeconds - itemDuration) > 0.01 {
                    durationSeconds = itemDuration
                }
            }
        } else if audioEngine.duration > 0, abs(durationSeconds - audioEngine.duration) > 0.01 {
            durationSeconds = audioEngine.duration
        }
        let posMs = Int64(pos * 1000.0)
        listeningTracker.tick(positionMs: posMs, isPlaying: isPlaying)

        // Real-time lightweight audio-reactive level sampling (foreground only).
        // Local files read the engine meter tap directly. Streams have no
        // tap on AVPlayer, so while the full player is visible the burst
        // meter decodes short slices of the same URL in the background;
        // any failure there only leaves levels decaying, never touches audio.
        let prefs = repository.preferences
        let reactiveEnabled = isPlaying && isAppInForeground && prefs.auraBackdropEnabled
            && prefs.audioReactiveAuraEnabled && prefs.motionMode != .reduced
        if reactiveEnabled, streamingPlayer != nil {
            if isReactiveMeteringVisible, let url = currentStreamURL, let active = activeTrack {
                let trackID = active.id
                streamMeter.measure(url: url, at: pos) { [weak self] readings in
                    Task { @MainActor [weak self] in
                        guard let self,
                              self.activeTrack?.id == trackID,
                              self.isPlaying
                        else { return }
                        self.audioLevels = AudioReactiveAnalyzer.computeLevels(
                            averagePowerLeftDb: readings.averageLeftDb,
                            averagePowerRightDb: readings.averageRightDb,
                            peakPowerLeftDb: readings.peakLeftDb,
                            peakPowerRightDb: readings.peakRightDb,
                            previous: self.audioLevels
                        )
                    }
                }
            } else if audioLevels != .zero {
                audioLevels = AudioReactiveAnalyzer.decayToZero(from: audioLevels)
            }
        } else if reactiveEnabled {
            let meters = audioEngine.latestMeterReadings()
            audioLevels = AudioReactiveAnalyzer.computeLevels(
                averagePowerLeftDb: meters.averageLeftDb,
                averagePowerRightDb: meters.averageRightDb,
                peakPowerLeftDb: meters.peakLeftDb,
                peakPowerRightDb: meters.peakRightDb,
                previous: audioLevels
            )
        } else if audioLevels != .zero {
            audioLevels = AudioReactiveAnalyzer.decayToZero(from: audioLevels)
        }

        if isPlaying {
            beginAutomixIfDue()
        }

        ticksSinceSave += 1
        let saveThreshold = isAppInForeground ? 60 : 10
        if ticksSinceSave >= saveThreshold {
            ticksSinceSave = 0
            persistSession()
            updateNowPlayingInfo()
        }
    }

    // MARK: - Automix

    private func observePreferences() {
        repository.$preferences
            .receive(on: RunLoop.main)
            .sink { [weak self] prefs in
                guard let self else { return }
                self.audioEngine.applyEqualizer(
                    enabled: prefs.equalizerEnabled,
                    gainsDb: prefs.equalizerBandGains,
                    preampDb: prefs.equalizerPreampDb
                )
                self.streamEQProcessor.update(
                    enabled: prefs.equalizerEnabled,
                    gainsDb: prefs.equalizerBandGains,
                    preampDb: prefs.equalizerPreampDb
                )
                self.refreshAutomixPreparation()
            }
            .store(in: &cancellables)
    }

    private var currentAutomixPlan: AutomixPlan? {
        let prefs = repository.preferences
        guard prefs.automixEnabled,
              !queueTracks.isEmpty,
              queueTracks.indices.contains(queueIndex)
        else { return nil }

        let nextInsertIndex = queueIndex + 1
        let nextDuration: Double
        if nextInsertIndex < queueTracks.count {
            nextDuration = queueTracks[nextInsertIndex].duration
        } else if repeatMode == .all, let first = queueTracks.first {
            nextDuration = first.duration
        } else {
            nextDuration = 0.0
        }

        let streamedDuration: Double = streamingPlayer.flatMap { player in
            player.currentItem.flatMap { item in
                let seconds = CMTimeGetSeconds(item.duration)
                return seconds.isFinite && seconds > 0 ? seconds : nil
            }
        } ?? 0
        let currentDuration = audioEngine.duration > 0
            ? audioEngine.duration
            : (streamedDuration > 0 ? streamedDuration : (activeTrack?.duration ?? 0))

        return AutomixLogic.plan(
            repeatMode: repeatMode,
            queueCount: queueTracks.count,
            currentIndex: queueIndex,
            currentDuration: currentDuration,
            nextDuration: nextDuration,
            crossfadeSeconds: prefs.automixCrossfadeSeconds,
            gaplessEnabled: prefs.automixGaplessEnabled
        )
    }

    private func refreshAutomixPreparation() {
        automixTimer?.invalidate()
        automixTimer = nil

        guard isPlaying,
              !isAutomixTransitioning,
              let plan = currentAutomixPlan,
              queueTracks.indices.contains(plan.nextIndex)
        else {
            if !isAutomixTransitioning {
                audioEngine.cancelPreload()
                preloadedNextTrackId = nil
            }
            return
        }

        let nextTrack = queueTracks[plan.nextIndex]
        if streamingPlayer != nil {
            // Streamed current track: pre-resolve the next URL (never its
            // audio) so the fade can start on time. Local next tracks use
            // their file URL directly.
            if preloadedNextTrackId != nextTrack.id {
                preloadedNextTrackId = nextTrack.id
                automixPreResolvedURL = resolvedLocalURL(for: nextTrack)
                if automixPreResolvedURL == nil, nextTrack.onlineProvider == .youTube {
                    let trackID = nextTrack.id
                    Task { [weak self] in
                        guard let self,
                              let url = try? await self.resolveStreamURL(for: nextTrack),
                              self.preloadedNextTrackId == trackID
                        else { return }
                        self.automixPreResolvedURL = url
                    }
                }
            }
            armAutomixTrigger(plan: plan)
            return
        }
        if preloadedNextTrackId != nextTrack.id || !audioEngine.hasPreparedNextTrack {
            guard let url = resolvedLocalURL(for: nextTrack),
                  (try? audioEngine.preloadNext(url: url)) != nil
            else {
                audioEngine.cancelPreload()
                preloadedNextTrackId = nil
                return
            }
            preloadedNextTrackId = nextTrack.id
        }
        armAutomixTrigger(plan: plan)
    }

    private func armAutomixTrigger(plan: AutomixPlan) {
        automixTimer?.invalidate()
        let remainingSourceSeconds = durationSeconds - plan.overlapSeconds - activePositionSeconds
        let delay = max(0.05, remainingSourceSeconds / max(0.5, playbackRate))
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.beginAutomixIfDue()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        automixTimer = timer
    }

    private func beginAutomixIfDue() {
        guard isPlaying,
              !isAutomixTransitioning,
              durationSeconds > 0,
              let plan = currentAutomixPlan
        else { return }

        let threshold = durationSeconds - plan.overlapSeconds
        if activePositionSeconds + 0.05 < threshold {
            armAutomixTrigger(plan: plan)
            return
        }
        performAutomix(plan: plan)
    }

    private func performAutomix(plan: AutomixPlan) {
        guard queueTracks.indices.contains(plan.nextIndex) else { return }
        if let currentPlayer = streamingPlayer {
            performStreamAutomix(plan: plan, currentPlayer: currentPlayer)
            return
        }
        let nextTrack = queueTracks[plan.nextIndex]
        guard let nextURL = resolvedLocalURL(for: nextTrack) else {
            jumpToQueueIndex(plan.nextIndex, autoPlay: true)
            return
        }

        if !audioEngine.hasPreparedNextTrack || preloadedNextTrackId != nextTrack.id {
            guard (try? audioEngine.preloadNext(url: nextURL)) != nil else {
                jumpToQueueIndex(plan.nextIndex, autoPlay: true)
                return
            }
            preloadedNextTrackId = nextTrack.id
        }

        automixTimer?.invalidate()
        automixTimer = nil
        isAutomixTransitioning = true
        do {
            // The plan is in source time; the fade runs in wall time.
            let fadeSeconds = plan.overlapSeconds / max(0.5, playbackRate)
            try audioEngine.startTransition(overlapSeconds: fadeSeconds) { [weak self] in
                guard let self else { return }
                self.isAutomixTransitioning = false
                self.refreshAutomixPreparation()
            }
        } catch {
            isAutomixTransitioning = false
            jumpToQueueIndex(plan.nextIndex, autoPlay: true)
            return
        }

        finishActiveListeningSession()
        flushCurrentPlayHistoryIfQualified()

        queueIndex = plan.nextIndex
        activeTrack = nextTrack
        positionSeconds = 0.0
        durationSeconds = audioEngine.duration
        listeningTracker.start(atMs: 0)
        sessionStartedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        repository.recordRecent(nextTrack)
        preloadedNextTrackId = nil
        loadAuxiliaryTrackData(for: nextTrack)
        persistSession()
        updateNowPlayingInfo()
    }

    /// Crossfades from a streamed track into the next queue item on a second
    /// AVPlayer with scheduled volume ramps. The incoming player is promoted
    /// to `streamingPlayer` when the fade completes; pausing, seeking, or
    /// skipping mid-fade cancels back to the outgoing track.
    private func performStreamAutomix(plan: AutomixPlan, currentPlayer: AVPlayer) {
        let nextTrack = queueTracks[plan.nextIndex]
        let nextURL = automixPreResolvedURL ?? resolvedLocalURL(for: nextTrack)
        guard let nextURL else {
            jumpToQueueIndex(plan.nextIndex, autoPlay: true)
            return
        }

        automixTimer?.invalidate()
        automixTimer = nil
        let generation = UUID()
        automixFadeGeneration = generation
        isAutomixTransitioning = true

        let fadeSeconds = max(0.05, plan.overlapSeconds / max(0.5, playbackRate))
        let incoming = AVPlayer(url: nextURL)
        automixSecondaryPlayer = incoming
        incoming.volume = 0
        incoming.play()
        incoming.rate = Float(playbackRate)
        currentPlayer.volume = Float(volume)

        // Equal-power fade on a short timer: AVPlayer has no scheduled
        // volume-ramp API in this SDK, and the plain volume property is
        // exact at 40 Hz for a fade of a few seconds.
        let fadeStartedAt = Date()
        let targetVolume = Float(volume)
        let timer = Timer(timeInterval: 1.0 / 40.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.automixFadeGeneration == generation,
                      self.isAutomixTransitioning,
                      self.streamingPlayer === currentPlayer,
                      self.automixSecondaryPlayer === incoming
                else { return }
                let progress = min(1.0, Date().timeIntervalSince(fadeStartedAt) / fadeSeconds)
                let outgoingGain = cos(progress * Double.pi / 2)
                let incomingGain = sin(progress * Double.pi / 2)
                currentPlayer.volume = targetVolume * Float(outgoingGain)
                incoming.volume = targetVolume * Float(incomingGain)
                if progress >= 1.0 {
                    self.automixFadeTimer?.invalidate()
                    self.automixFadeTimer = nil
                    self.finishStreamAutomix(
                        plan: plan,
                        outgoing: currentPlayer,
                        incoming: incoming,
                        nextTrack: nextTrack,
                        nextURL: nextURL
                    )
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        automixFadeTimer = timer
    }

    private func finishStreamAutomix(
        plan: AutomixPlan,
        outgoing: AVPlayer,
        incoming: AVPlayer,
        nextTrack: Track,
        nextURL: URL
    ) {
        automixSecondaryPlayer = nil
        isAutomixTransitioning = false
        automixPreResolvedURL = nil
        preloadedNextTrackId = nil

        outgoing.pause()
        outgoing.currentItem?.audioMix = nil
        streamingPlayer = incoming
        currentStreamURL = nextURL
        incoming.volume = Float(volume)
        didHandleTrackFinish = false
        if let item = incoming.currentItem {
            observeStreamItem(item, track: nextTrack)
            applyStreamEQ(to: item)
        }

        finishActiveListeningSession()
        flushCurrentPlayHistoryIfQualified()

        queueIndex = plan.nextIndex
        activeTrack = nextTrack
        positionSeconds = 0.0
        durationSeconds = nextTrack.duration
        listeningTracker.start(atMs: 0)
        sessionStartedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        repository.recordRecent(nextTrack)
        loadAuxiliaryTrackData(for: nextTrack)
        persistSession()
        updateNowPlayingInfo()
        refreshAutomixPreparation()
    }

    private func flushCurrentPlayHistoryIfQualified() {
        guard let current = activeTrack else { return }
        let listenedMs = listeningTracker.listenedMs
        if PlaybackQueueOps.shouldRecordPlay(
            durationSeconds: max(durationSeconds, current.duration),
            listenedMs: listenedMs
        ) {
            repository.recordPlay(trackId: current.id, durationListenedMs: listenedMs)
        }
        listeningTracker.reset()
    }

    private func finishActiveListeningSession() {
        guard let started = sessionStartedAtMs, let current = activeTrack else { return }
        sessionStartedAtMs = nil
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        repository.recordListeningSession(soundId: current.id, startedAt: started, endedAt: now)
    }

    private func persistSession() {
        guard let active = activeTrack, !queueTracks.isEmpty else { return }
        let session = PlaybackSession(
            activeTrackId: active.id,
            queueIds: queueTracks.map(\.id),
            queueIndex: max(0, queueIndex),
            positionSeconds: positionSeconds,
            shuffle: shuffle,
            repeatMode: repeatMode,
            playbackRate: playbackRate
        )
        _ = repository.store.update { $0.playbackSession = session }
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
        } catch {
            repository.logError(category: "AudioSession", message: error.localizedDescription)
        }
    }

    /// Streamed playback bypasses `startPlayer`, so it must activate the
    /// session itself or silent mode, Lock Screen, and background audio can
    /// behave differently from local playback.
    private func activateAudioSession(for track: Track) {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            repository.logError(
                category: "AudioSession",
                message: error.localizedDescription,
                trackId: track.id
            )
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                if self?.isPlaying == false { self?.togglePlayback() }
            }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.pause()
            }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.togglePlayback()
            }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.next()
            }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.previous()
            }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in
                self?.seek(to: posEvent.positionTime)
            }
            return .success
        }
        center.changeShuffleModeCommand.isEnabled = true
        center.changeShuffleModeCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.toggleShuffle()
            }
            return .success
        }
        center.changeRepeatModeCommand.isEnabled = true
        center.changeRepeatModeCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.cycleRepeat()
            }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard let track = activeTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            cachedNowPlayingArtworkKey = nil
            cachedNowPlayingArtwork = nil
            return
        }

        let center = MPRemoteCommandCenter.shared()
        center.changeShuffleModeCommand.currentShuffleType = shuffle ? .items : .off
        switch repeatMode {
        case .off: center.changeRepeatModeCommand.currentRepeatType = .off
        case .all: center.changeRepeatModeCommand.currentRepeatType = .all
        case .one: center.changeRepeatModeCommand.currentRepeatType = .one
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: max(durationSeconds, track.duration),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: positionSeconds,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? playbackRate : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: max(0, queueIndex),
            MPNowPlayingInfoPropertyPlaybackQueueCount: queueTracks.count,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
        if let albumArtist = track.albumArtist, !albumArtist.isEmpty {
            info[MPMediaItemPropertyAlbumArtist] = albumArtist
        }
        if let composer = track.composer, !composer.isEmpty {
            info[MPMediaItemPropertyComposer] = composer
        }
        if let genre = track.genre, !genre.isEmpty {
            info[MPMediaItemPropertyGenre] = genre
        }
        if let trackNum = track.trackNumber {
            info[MPMediaItemPropertyAlbumTrackNumber] = trackNum
        }
        if let discNum = track.discNumber {
            info[MPMediaItemPropertyDiscNumber] = discNum
        }

        let remoteArtworkKey = track.artworkURLString ?? ""
        let remoteLoaded = nowPlayingRemoteArtwork?.key == remoteArtworkKey && !remoteArtworkKey.isEmpty
        let artKey = "\(track.id)|\(track.artworkPath ?? "")|\(remoteArtworkKey)|\(remoteLoaded)|\(track.title)|\(track.artist)"
        if cachedNowPlayingArtworkKey != artKey || cachedNowPlayingArtwork == nil {
            let remoteImage = remoteLoaded ? nowPlayingRemoteArtwork?.image : nil
            let highResSquare = Self.buildLockScreenFullResolutionArtwork(
                for: track,
                palette: activePalette,
                remoteImage: remoteImage
            )
            let fullBounds = CGSize(width: 1024, height: 1024)
            cachedNowPlayingArtwork = MPMediaItemArtwork(boundsSize: fullBounds) { requestedSize in
                guard requestedSize.width > 0,
                      requestedSize.height > 0,
                      abs(requestedSize.width - fullBounds.width) > 4.0
                else {
                    return highResSquare
                }
                let side = max(256.0, min(1024.0, max(requestedSize.width, requestedSize.height)))
                let targetSize = CGSize(width: side, height: side)
                let format = UIGraphicsImageRendererFormat.default()
                format.scale = 1.0
                format.opaque = true
                return UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
                    highResSquare.draw(in: CGRect(origin: .zero, size: targetSize))
                }
            }
            cachedNowPlayingArtworkKey = artKey
        }
        if let artwork = cachedNowPlayingArtwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Generates an opaque 1024x1024 square high-resolution album cover so iOS Lock Screen
    /// supports tapping compact artwork to expand into full-screen Lock Screen album artwork.
    private static func buildLockScreenFullResolutionArtwork(for track: Track, palette: ArtworkPalette, remoteImage: UIImage? = nil) -> UIImage {
        let canvasSize = CGSize(width: 1024, height: 1024)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        format.opaque = true

        let localSource = track.artworkPath.flatMap {
            SnoozyArtworkCache.loadThumbnail(at: $0, pointSize: 1024) ?? UIImage(contentsOfFile: $0)
        }
        if let sourceImage = localSource ?? remoteImage {
            return UIGraphicsImageRenderer(size: canvasSize, format: format).image { ctx in
                UIColor.black.setFill()
                ctx.fill(CGRect(origin: .zero, size: canvasSize))

                let srcSize = sourceImage.size
                guard srcSize.width > 0, srcSize.height > 0 else { return }
                let scale = max(canvasSize.width / srcSize.width, canvasSize.height / srcSize.height)
                let drawWidth = srcSize.width * scale
                let drawHeight = srcSize.height * scale
                let drawRect = CGRect(
                    x: (canvasSize.width - drawWidth) * 0.5,
                    y: (canvasSize.height - drawHeight) * 0.5,
                    width: drawWidth,
                    height: drawHeight
                )
                sourceImage.draw(in: drawRect)
            }
        }

        // High-resolution fallback cover when a track has no external/embedded artwork
        return UIGraphicsImageRenderer(size: canvasSize, format: format).image { ctx in
            let cg = ctx.cgContext
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let topColor = UIColor(palette.primary)
            let bottomColor = UIColor(red: 0.03, green: 0.06, blue: 0.09, alpha: 1.0)
            let accentColor = UIColor(palette.secondary)

            if let grad = CGGradient(
                colorsSpace: colorSpace,
                colors: [topColor.cgColor, bottomColor.cgColor] as CFArray,
                locations: [0.0, 1.0]
            ) {
                cg.drawLinearGradient(
                    grad,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: canvasSize.width, y: canvasSize.height),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }

            if let orb = CGGradient(
                colorsSpace: colorSpace,
                colors: [accentColor.withAlphaComponent(0.55).cgColor, accentColor.withAlphaComponent(0.0).cgColor] as CFArray,
                locations: [0.0, 1.0]
            ) {
                cg.drawRadialGradient(
                    orb,
                    startCenter: CGPoint(x: 720, y: 280),
                    startRadius: 20,
                    endCenter: CGPoint(x: 720, y: 280),
                    endRadius: 620,
                    options: []
                )
            }

            if let brand = SnoozyBrandAssetLoader.loadBrandLogoImage() {
                let logoRect = CGRect(x: 312, y: 220, width: 400, height: 400)
                let clip = UIBezierPath(roundedRect: logoRect, cornerRadius: 92)
                cg.saveGState()
                clip.addClip()
                brand.draw(in: logoRect)
                cg.restoreGState()
            }

            let titleFont = UIFont(name: "BricolageGrotesque-SemiBold", size: 54) ?? UIFont.systemFont(ofSize: 54, weight: .bold)
            let subFont = UIFont(name: "AtkinsonHyperlegible-Bold", size: 34) ?? UIFont.systemFont(ofSize: 34, weight: .semibold)
            let style = NSMutableParagraphStyle()
            style.alignment = .center

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: titleFont,
                .foregroundColor: UIColor.white,
                .paragraphStyle: style
            ]
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: subFont,
                .foregroundColor: UIColor.white.withAlphaComponent(0.78),
                .paragraphStyle: style
            ]

            (track.title as NSString).draw(in: CGRect(x: 72, y: 700, width: 880, height: 76), withAttributes: titleAttrs)
            (track.artist as NSString).draw(in: CGRect(x: 72, y: 784, width: 880, height: 54), withAttributes: subAttrs)
        }
    }

    private func observeAudioNotifications() {
        let interruptionToken = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue)
            else { return }
            Task { @MainActor in
                switch type {
                case .began:
                    self?.interruptionState.began(wasPlaying: self?.isPlaying ?? false)
                    self?.pause()
                case .ended:
                    if let optVal = info[AVAudioSessionInterruptionOptionKey] as? UInt {
                        let options = AVAudioSession.InterruptionOptions(rawValue: optVal)
                        let shouldResume = self?.interruptionState.ended(
                            canResume: options.contains(.shouldResume)
                        ) ?? false
                        if shouldResume {
                            self?.togglePlayback()
                        }
                    } else {
                        _ = self?.interruptionState.ended(canResume: false)
                    }
                @unknown default:
                    break
                }
            }
        }
        notificationTokens.append(interruptionToken)

        let routeToken = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let reasonVal = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonVal)
            else { return }
            if reason == .oldDeviceUnavailable {
                Task { @MainActor in
                    self?.pause()
                }
            }
        }
        notificationTokens.append(routeToken)

        let bgToken = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isAppInForeground = false
                self.audioLevels = .zero
                if self.isPlaying {
                    self.startProgressTimer()
                }
                self.persistSession()
                self.updateNowPlayingInfo()
            }
        }
        notificationTokens.append(bgToken)

        let fgToken = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isAppInForeground = true
                if self.isPlaying {
                    self.startProgressTimer()
                }
                self.updateNowPlayingInfo()
            }
        }
        notificationTokens.append(fgToken)
    }

    private func observeLibraryChanges() {
        repository.$tracks
            .receive(on: RunLoop.main)
            .sink { [weak self] updatedTracks in
                guard let self else { return }
                if !self.coldStartRestored && !updatedTracks.isEmpty {
                    self.restoreColdStartIfNeeded()
                    return
                }
                let byId = Dictionary(
                    updatedTracks.map { ($0.id, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                // Remote queue items are not part of the scanned library; keep
                // them while pruning local entries that no longer exist.
                self.originalQueueTracks = self.originalQueueTracks.filter { $0.isRemote || byId[$0.id] != nil }
                self.queueTracks = self.queueTracks.filter { $0.isRemote || byId[$0.id] != nil }

                guard let current = self.activeTrack else { return }
                if current.isRemote {
                    if let newIdx = self.queueTracks.firstIndex(where: { $0.id == current.id }) {
                        self.queueIndex = newIdx
                    }
                    return
                }
                if let refreshed = byId[current.id] {
                    let artworkChanged = (current.artworkPath != refreshed.artworkPath)
                    let lyricsChanged = self.activeLyricsOverride != self.repository.lyricsOverride(for: refreshed.id)
                    self.activeTrack = refreshed
                    if let newIdx = self.queueTracks.firstIndex(where: { $0.id == refreshed.id }) {
                        self.queueIndex = newIdx
                    }
                    if artworkChanged || lyricsChanged {
                        self.loadAuxiliaryTrackData(for: refreshed)
                    }
                    self.updateNowPlayingInfo()
                    self.refreshAutomixPreparation()
                } else {
                    // The active track was deleted or removed from the library
                    if self.queueTracks.isEmpty {
                        self.clearQueue()
                    } else {
                        let nextIdx = min(max(0, self.queueIndex), self.queueTracks.count - 1)
                        self.jumpToQueueIndex(nextIdx, autoPlay: self.isPlaying)
                    }
                }
            }
            .store(in: &cancellables)
    }

    private enum HapticStyle {
        case light
        case soft
        case selection
    }

    private func triggerHaptic(_ style: HapticStyle) {
        guard repository.preferences.hapticsEnabled else { return }
        switch style {
        case .light:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .soft:
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        case .selection:
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }
}

/// Races work against a deadline. The first finisher wins and the loser is
/// cancelled, so a stuck stream extraction surfaces an error instead of
/// buffering forever.
///
/// A structured task group cannot enforce this deadline by itself: leaving a
/// group waits for its children, so a resolver that ignores cancellation
/// would hold the timeout open. This resumes the caller exactly once and
/// cancels the losing task.
enum StreamResolutionTimeout {
    static func run<T: Sendable>(
        after duration: Duration,
        work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let race = Race<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                race.attach(continuation)
                let workTask = Task {
                    do {
                        race.finish(.success(try await work()))
                    } catch {
                        race.finish(.failure(error))
                    }
                }
                let timeoutTask = Task {
                    try? await Task.sleep(for: duration)
                    race.finish(.failure(StreamingError.streamResolutionTimedOut))
                }
                race.setTasks(workTask, timeoutTask)
            }
        } onCancel: {
            race.finish(.failure(CancellationError()))
        }
    }

    private final class Race<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?
        private var isFinished = false
        private var workTask: Task<Void, Never>?
        private var timeoutTask: Task<Void, Never>?

        func attach(_ continuation: CheckedContinuation<T, Error>) {
            lock.lock()
            if isFinished {
                lock.unlock()
                continuation.resume(throwing: CancellationError())
                return
            }
            self.continuation = continuation
            lock.unlock()
        }

        func setTasks(_ work: Task<Void, Never>, _ timeout: Task<Void, Never>) {
            lock.lock()
            workTask = work
            timeoutTask = timeout
            let finished = isFinished
            lock.unlock()
            if finished {
                work.cancel()
                timeout.cancel()
            }
        }

        func finish(_ result: Result<T, Error>) {
            lock.lock()
            guard !isFinished else {
                lock.unlock()
                return
            }
            isFinished = true
            let continuation = self.continuation
            self.continuation = nil
            let work = workTask
            let timeout = timeoutTask
            workTask = nil
            timeoutTask = nil
            lock.unlock()
            work?.cancel()
            timeout?.cancel()
            continuation?.resume(with: result)
        }
    }
}

/// Measures short slices of a streamed asset with AVAssetReader so the
/// reactive aura can follow audio that AVPlayer itself cannot meter.
/// Single-flight and generation-guarded, and fully failure-isolated: a
/// failed burst reports silence and playback is never touched.
private final class StreamBurstMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var isMeasuring = false
    private var generation = 0

    func cancel() {
        lock.lock()
        generation += 1
        lock.unlock()
    }

    func measure(url: URL, at seconds: Double, completion: @escaping (AudioMeterReadings) -> Void) {
        lock.lock()
        guard !isMeasuring else {
            lock.unlock()
            return
        }
        isMeasuring = true
        let gen = generation
        lock.unlock()
        Task.detached(priority: .utility) { [weak self] in
            let readings = await Self.readBurst(url: url, at: seconds)
            guard let self else { return }
            self.lock.lock()
            self.isMeasuring = false
            let valid = self.generation == gen
            self.lock.unlock()
            if valid {
                completion(readings)
            }
        }
    }

    private static func readBurst(url: URL, at seconds: Double) async -> AudioMeterReadings {
        do {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard let track = tracks.first else { return .silence }
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: max(0.0, seconds - 0.15), preferredTimescale: 600),
                duration: CMTime(seconds: 0.35, preferredTimescale: 600)
            )
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: true,
            ])
            reader.add(output)
            guard reader.startReading() else { return .silence }
            defer { reader.cancelReading() }

            guard let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48_000,
                channels: 2,
                interleaved: false
            ), let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_096) else {
                return .silence
            }
            var sumSquares = [Double](repeating: 0, count: 2)
            var peaks = [Float](repeating: 0, count: 2)
            var frameCounts = [Int](repeating: 0, count: 2)
            while let sample = output.copyNextSampleBuffer() {
                let frameCount = CMSampleBufferGetNumSamples(sample)
                guard frameCount > 0, frameCount <= 4_096 else { continue }
                let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
                    sample,
                    at: 0,
                    frameCount: Int32(frameCount),
                    into: buffer.mutableAudioBufferList
                )
                guard status == noErr, let channels = buffer.floatChannelData else { continue }
                for channel in 0..<2 {
                    let samples = channels[channel]
                    var channelSum: Double = 0
                    var channelPeak: Float = 0
                    for index in 0..<frameCount {
                        let value = samples[index]
                        channelSum += Double(value) * Double(value)
                        channelPeak = max(channelPeak, abs(value))
                    }
                    sumSquares[channel] += channelSum
                    peaks[channel] = max(peaks[channel], channelPeak)
                    frameCounts[channel] += frameCount
                }
                if frameCounts[0] >= 14_400 { break }
            }
            guard frameCounts[0] > 0 else { return .silence }
            func decibels(_ value: Double) -> Float {
                guard value > 0.000_000_1 else { return -80 }
                return Float(20.0 * log10(value))
            }
            func rmsDb(_ channel: Int) -> Float {
                guard frameCounts[channel] > 0 else { return -80 }
                return decibels(sqrt(sumSquares[channel] / Double(frameCounts[channel])))
            }
            let rightChannel = frameCounts[1] > 0 ? 1 : 0
            return AudioMeterReadings(
                averageLeftDb: rmsDb(0),
                averageRightDb: rmsDb(rightChannel),
                peakLeftDb: decibels(Double(peaks[0])),
                peakRightDb: decibels(Double(peaks[rightChannel]))
            )
        } catch {
            return .silence
        }
    }
}
