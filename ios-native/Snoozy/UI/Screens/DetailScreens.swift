import SwiftUI

public struct AlbumDetailScreen: View {
    public let albumKey: String
    @ObservedObject public var repository: LibraryRepository
    @ObservedObject public var playback: PlaybackController
    public let theme: SnoozyThemeColors
    public var onOpenArtist: ((String) -> Void)? = nil
    public let onSelectTrackForMenu: (Track) -> Void
    @State private var showEditSheet: Bool = false
    @State private var currentAlbumKey: String
    @State private var onlineAlbum: OnlineAlbum?
    @State private var isResolvingOnlineAlbum: Bool = false
    @State private var onlineResolutionAttempted: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.snoozyLayout) private var layout

    public init(
        albumKey: String,
        repository: LibraryRepository,
        playback: PlaybackController,
        theme: SnoozyThemeColors,
        onOpenArtist: ((String) -> Void)? = nil,
        onSelectTrackForMenu: @escaping (Track) -> Void
    ) {
        self.albumKey = albumKey
        self.repository = repository
        self.playback = playback
        self.theme = theme
        self.onOpenArtist = onOpenArtist
        self.onSelectTrackForMenu = onSelectTrackForMenu
        _currentAlbumKey = State(initialValue: albumKey)
    }

    private var album: Album? {
        repository.albums.first(where: { $0.id == currentAlbumKey })
    }

    private var tracks: [Track] {
        guard let album else { return [] }
        let byId = repository.tracksById
        return album.trackIds.compactMap { byId[$0] }
    }

    public var body: some View {
        Group {
            if album == nil, let onlineAlbum {
                OnlineAlbumDetailScreen(
                    album: onlineAlbum,
                    repository: repository,
                    playback: playback,
                    theme: theme,
                    onSelectTrackForMenu: onSelectTrackForMenu
                )
            } else {
                localAlbumContent
            }
        }
        .task(id: currentAlbumKey) { await resolveOnlineAlbumIfNeeded() }
    }

    /// Resolves an online album when navigation arrives with an album key
    /// that has no local library entry (online tracks, recent-played
    /// remote albums). The key has the form "title::artist".
    private func resolveOnlineAlbumIfNeeded() async {
        guard album == nil, onlineAlbum == nil, !onlineResolutionAttempted,
              !isResolvingOnlineAlbum,
              repository.preferences.youtubeEnabled
        else { return }
        let parts = currentAlbumKey.components(separatedBy: "::")
        guard parts.count >= 2 else { return }
        let title = parts[0]
        let artist = parts.dropFirst().joined(separator: "::")
        guard !title.isEmpty, !artist.isEmpty else { return }

        isResolvingOnlineAlbum = true
        defer { isResolvingOnlineAlbum = false }
        onlineResolutionAttempted = true
        onlineAlbum = await YouTubeMusicProvider.resolveOnlineAlbum(
            artistName: artist,
            title: title
        )
    }

    private var localAlbumContent: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 18) {
                HStack(spacing: 10) {
                    LiquidGlassIconButton(
                        systemImage: "chevron.left",
                        accessibilityLabel: "Back",
                        size: layout.headerButtonSize,
                        theme: theme,
                        preferences: repository.preferences
                    ) {
                        dismiss()
                    }
                    Spacer()
                    if album != nil {
                        Menu {
                            Button("Edit Album Details", systemImage: "slider.horizontal.3") {
                                showEditSheet = true
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: max(15, layout.headerButtonSize * 0.42), weight: .semibold))
                                .foregroundStyle(theme.ink)
                                .frame(width: layout.headerButtonSize, height: layout.headerButtonSize)
                                .liquidGlassSurface(
                                    cornerRadius: layout.headerButtonSize * 0.5,
                                    glassMode: repository.preferences.glassMode,
                                    refractionIntensity: repository.preferences.refractionIntensity,
                                    tintColor: theme.accent,
                                    variant: .ultraClear
                                )
                        }
                        .accessibilityLabel("Album options")
                    }
                }
                .padding(.top, layout.isLandscape ? 8 : 10)

                if let album {
                    // Apple Music Centered Large Album Artwork
                    SnoozyArtworkView(
                        artworkPath: album.artworkPath,
                        remoteArtworkURL: album.remoteArtworkURL,
                        size: layout.detailHeroArtworkSize,
                        cornerRadius: 18,
                        theme: theme
                    )
                    .shadow(color: Color.black.opacity(0.38), radius: 18, x: 0, y: 10)
                    .padding(.top, 2)

                    // Apple Music Album Title + Tappable Accent Artist + Metadata Overline
                    VStack(spacing: 5) {
                        Text(album.title)
                            .font(SnoozyTypography.title(22))
                            .foregroundStyle(theme.ink)
                            .multilineTextAlignment(.center)

                        if let onOpenArtist {
                            Button {
                                onOpenArtist(album.artist)
                            } label: {
                                Text(album.artist)
                                    .font(SnoozyTypography.body(17, bold: true))
                                    .foregroundStyle(theme.accent)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text(album.artist)
                                .font(SnoozyTypography.body(17, bold: true))
                                .foregroundStyle(theme.accent)
                        }

                        let hasLossless = tracks.contains(where: \.isLosslessFormat)
                        let metaParts = [
                            tracks.first?.genre?.uppercased(),
                            album.year,
                            hasLossless ? "LOSSLESS" : nil
                        ].compactMap { $0 }

                        if !metaParts.isEmpty {
                            Text(metaParts.joined(separator: " · "))
                                .font(SnoozyTypography.caption(11, bold: true))
                                .foregroundStyle(theme.inkMuted)
                        }
                    }

                    SnoozyCollectionActionsRow(
                        playLabel: "Play album",
                        shuffleLabel: "Shuffle album",
                        isEnabled: !tracks.isEmpty,
                        theme: theme,
                        preferences: repository.preferences,
                        onPlay: {
                            if let first = tracks.first {
                                playback.playTrack(first, queue: tracks, shuffleOverride: false)
                            }
                        },
                        onShuffle: {
                            let shuffled = tracks.shuffled()
                            if let first = shuffled.first {
                                playback.playTrack(first, queue: shuffled, shuffleOverride: true)
                            }
                        }
                    )

                    // Numbered Apple Music Album Track List
                    SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                                SnoozyTrackRowView(
                                    track: track,
                                    subtitle: track.artist,
                                    trackNumberBadge: track.trackNumber ?? (index + 1),
                                    isActive: playback.activeTrack?.id == track.id,
                                    isFavorite: repository.isFavorite(track.id),
                                    showTopSeparator: index > 0,
                                    isGrouped: true,
                                    theme: theme,
                                    preferences: repository.preferences,
                                    onTap: { playback.playTrack(track, queue: tracks) },
                                    onMenu: { onSelectTrackForMenu(track) },
                                    onPlayNext: { playback.playNext(track) },
                                    onAddToQueue: { playback.addToQueue(track) },
                                    onToggleFavorite: { repository.toggleFavorite(track) }
                                )
                            }
                        }
                    }

                    // Apple Music Album Footer
                    VStack(alignment: .leading, spacing: 3) {
                        if let year = album.year {
                            Text("Released \(year)")
                        }
                        Text("\(SnoozyFormat.countLabel(tracks.count, "song", "songs")), \(SnoozyFormat.formatDuration(album.duration))")
                    }
                    .font(SnoozyTypography.footnote(13))
                    .foregroundStyle(theme.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                } else if isResolvingOnlineAlbum {
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(theme.accent)
                        Text("Loading album…")
                            .font(SnoozyTypography.footnote(13))
                            .foregroundStyle(theme.inkMuted)
                    }
                    .padding(.top, 48)
                } else {
                    Text("Album not found")
                        .font(SnoozyTypography.headline(17))
                        .foregroundStyle(theme.inkMuted)
                        .padding(.top, 48)
                }
            }
            .padding(.horizontal, layout.horizontalPadding)
            .padding(.bottom, layout.scrollBottomPadding(hasMiniPlayer: playback.activeTrack != nil))
        }
        .background(
            LiquidAuraBackgroundView(
                theme: theme,
                palette: playback.activePalette,
                preferences: repository.preferences,
                audioLevels: playback.audioLevels
            )
        )
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showEditSheet) {
            if let album {
                AlbumEditSheetView(
                    album: album,
                    repository: repository,
                    theme: theme,
                    preferences: repository.preferences,
                    onSaved: { currentAlbumKey = $0 }
                )
            }
        }
    }
}

public struct ArtistDetailScreen: View {
    public let artistName: String
    @ObservedObject public var repository: LibraryRepository
    @ObservedObject public var playback: PlaybackController
    @ObservedObject public var streaming: StreamingService
    public let theme: SnoozyThemeColors
    public let onOpenAlbum: (String) -> Void
    public let onOpenOnlineAlbum: (OnlineAlbum) -> Void
    public let onOpenOnlinePlaylist: (OnlinePlaylistRef) -> Void
    public let onOpenRelatedArtist: (String) -> Void
    public let onSelectTrackForMenu: (Track) -> Void
    @State private var showEditSheet: Bool = false
    @State private var currentArtistName: String
    @State private var onlineTracks: [Track] = []
    @State private var onlinePage: YouTubeArtistPage?
    @State private var isLoadingOnlineTracks: Bool = false
    @State private var isDownloadingAll: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.snoozyLayout) private var layout

    public init(
        artistName: String,
        repository: LibraryRepository,
        playback: PlaybackController,
        streaming: StreamingService,
        theme: SnoozyThemeColors,
        onOpenAlbum: @escaping (String) -> Void,
        onOpenOnlineAlbum: @escaping (OnlineAlbum) -> Void = { _ in },
        onOpenOnlinePlaylist: @escaping (OnlinePlaylistRef) -> Void = { _ in },
        onOpenRelatedArtist: @escaping (String) -> Void = { _ in },
        onSelectTrackForMenu: @escaping (Track) -> Void
    ) {
        self.artistName = artistName
        self.repository = repository
        self.playback = playback
        self.streaming = streaming
        self.theme = theme
        self.onOpenAlbum = onOpenAlbum
        self.onOpenOnlineAlbum = onOpenOnlineAlbum
        self.onOpenOnlinePlaylist = onOpenOnlinePlaylist
        self.onOpenRelatedArtist = onOpenRelatedArtist
        self.onSelectTrackForMenu = onSelectTrackForMenu
        _currentArtistName = State(initialValue: artistName)
    }

    private var localTracks: [Track] {
        LibraryRepository.sortTracks(repository.tracksForArtist(currentArtistName), by: repository.songSort)
    }

    /// Online songs only fill the profile when the artist has no local
    /// tracks, so library artists keep their exact local listing.
    private var tracks: [Track] {
        localTracks.isEmpty ? onlineTracks : localTracks
    }

    private var albums: [Album] {
        LibraryRepository.sortAlbums(repository.albumsForArtist(currentArtistName), by: repository.albumSort)
    }

    private var artistHeaderSubtitle: String {
        if let page = onlinePage {
            var parts: [String] = []
            if let monthly = page.monthlyListeners, !monthly.isEmpty {
                parts.append(monthly.contains("monthly") ? monthly : "\(monthly) monthly listeners")
            } else if let subscribers = page.subscriberText, !subscribers.isEmpty {
                parts.append(subscribers)
            }
            parts.append(SnoozyFormat.countLabel(tracks.count, "song", "songs"))
            let releaseCount = page.albums.count + page.singles.count
            if releaseCount > 0 {
                parts.append(SnoozyFormat.countLabel(releaseCount, "release", "releases"))
            }
            return parts.joined(separator: " · ")
        }
        return "\(SnoozyFormat.countLabel(tracks.count, "song", "songs")) · \(SnoozyFormat.countLabel(albums.count, "album", "albums"))"
    }

    private var downloadTargets: [Track] {
        (onlinePage?.songs ?? []).map(\.asTrack)
    }

    private var allTopSongsDownloaded: Bool {
        !downloadTargets.isEmpty
            && downloadTargets.allSatisfy { target in
                repository.downloadedRemoteTracks.contains { $0.id == target.id }
            }
    }

    private func toggleDownloadAllTopSongs() {
        guard !isDownloadingAll, !downloadTargets.isEmpty else { return }
        isDownloadingAll = true
        Task { @MainActor in
            defer { isDownloadingAll = false }
            if allTopSongsDownloaded {
                streaming.removeDownloads(downloadTargets)
            } else {
                for track in downloadTargets
                where !repository.downloadedRemoteTracks.contains(where: { $0.id == track.id }) {
                    await streaming.downloadForOffline(track)
                }
            }
        }
    }

    private func loadOnlineTracksIfNeeded() async {
        guard !isLoadingOnlineTracks, onlinePage == nil else { return }
        let prefs = repository.preferences
        guard prefs.youtubeEnabled else { return }

        isLoadingOnlineTracks = true
        defer { isLoadingOnlineTracks = false }

        let filter = prefs.explicitContentFilter

        if let page = try? await YouTubeMusicProvider.artistPage(artistName: currentArtistName) {
            onlinePage = page
            if localTracks.isEmpty {
                onlineTracks = page.songs
                    .filter { filter.allows(explicit: $0.isExplicit) }
                    .map(\.asTrack)
            }
            return
        }

        guard localTracks.isEmpty, onlineTracks.isEmpty else { return }
        let results = (try? await YouTubeMusicProvider.search(query: currentArtistName, limit: 25)) ?? []
        let allowed = results.filter { filter.allows(explicit: $0.isExplicit) }
        let matching = allowed.filter {
            $0.artist.localizedCaseInsensitiveContains(currentArtistName)
        }
        onlineTracks = (matching.isEmpty ? allowed : matching).map(\.asTrack)
    }

    @ViewBuilder
    private func onlineAlbumShelf(title: String, albums: [OnlineAlbum]) -> some View {
        if !albums.isEmpty {
            Text(title)
                .font(SnoozyTypography.title(layout.sectionTitleSize))
                .foregroundStyle(theme.ink)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(albums) { album in
                        Button {
                            onOpenOnlineAlbum(album)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                SnoozyArtworkView(
                                    artworkPath: nil,
                                    remoteArtworkURL: album.artworkURL,
                                    size: layout.shelfItemSize,
                                    cornerRadius: 14,
                                    theme: theme
                                )
                                .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 4)
                                Text(album.title)
                                    .font(SnoozyTypography.body(14, bold: true))
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(1)
                                if let year = album.year {
                                    Text(year)
                                        .font(SnoozyTypography.footnote(12))
                                        .foregroundStyle(theme.inkMuted)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: layout.shelfItemSize)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .snoozyHorizontalScrollZone(id: "artist-online-\(title)")
        }
    }

    @ViewBuilder
    private func videoShelf(_ videos: [OnlineTrack]) -> some View {
        if !videos.isEmpty {
            Text("Videos")
                .font(SnoozyTypography.title(layout.sectionTitleSize))
                .foregroundStyle(theme.ink)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(videos) { video in
                        Button {
                            let queue = videos.map(\.asTrack)
                            playback.playTrack(video.asTrack, queue: queue)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                SnoozyArtworkView(
                                    artworkPath: nil,
                                    remoteArtworkURL: video.artworkURL,
                                    size: layout.shelfItemSize,
                                    cornerRadius: 14,
                                    theme: theme
                                )
                                .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 4)
                                Text(video.title)
                                    .font(SnoozyTypography.body(14, bold: true))
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(1)
                                Text(video.artist)
                                    .font(SnoozyTypography.footnote(12))
                                    .foregroundStyle(theme.inkMuted)
                                    .lineLimit(1)
                            }
                            .frame(width: layout.shelfItemSize)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .snoozyHorizontalScrollZone(id: "artist-videos-shelf")
        }
    }

    @ViewBuilder
    private func relatedArtistShelf(_ artists: [OnlineArtistRef]) -> some View {
        if !artists.isEmpty {
            Text("Fans might also like")
                .font(SnoozyTypography.title(layout.sectionTitleSize))
                .foregroundStyle(theme.ink)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(artists) { artist in
                        Button {
                            onOpenRelatedArtist(artist.name)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                SnoozyArtworkView(
                                    artworkPath: nil,
                                    remoteArtworkURL: artist.artworkURL,
                                    size: layout.shelfItemSize,
                                    cornerRadius: layout.shelfItemSize * 0.5,
                                    theme: theme
                                )
                                .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 4)
                                Text(artist.name)
                                    .font(SnoozyTypography.body(14, bold: true))
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(1)
                                if let monthly = artist.monthlyListeners {
                                    Text(monthly)
                                        .font(SnoozyTypography.footnote(12))
                                        .foregroundStyle(theme.inkMuted)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: layout.shelfItemSize)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .snoozyHorizontalScrollZone(id: "artist-related-shelf")
        }
    }

    @ViewBuilder
    private func playlistShelf(_ playlists: [OnlinePlaylistRef]) -> some View {
        if !playlists.isEmpty {
            Text("Playlists")
                .font(SnoozyTypography.title(layout.sectionTitleSize))
                .foregroundStyle(theme.ink)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(playlists) { playlist in
                        Button {
                            onOpenOnlinePlaylist(playlist)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                SnoozyArtworkView(
                                    artworkPath: nil,
                                    remoteArtworkURL: playlist.artworkURL,
                                    size: layout.shelfItemSize,
                                    cornerRadius: 14,
                                    theme: theme
                                )
                                .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 4)
                                Text(playlist.title)
                                    .font(SnoozyTypography.body(14, bold: true))
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(1)
                                if let author = playlist.author {
                                    Text(author)
                                        .font(SnoozyTypography.footnote(12))
                                        .foregroundStyle(theme.inkMuted)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: layout.shelfItemSize)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .snoozyHorizontalScrollZone(id: "artist-playlists-shelf")
        }
    }

    public var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 10) {
                    LiquidGlassIconButton(
                        systemImage: "chevron.left",
                        accessibilityLabel: "Back",
                        size: layout.headerButtonSize,
                        theme: theme,
                        preferences: repository.preferences
                    ) {
                        dismiss()
                    }
                    Spacer()
                    Menu {
                        Button("Edit Artist", systemImage: "slider.horizontal.3") {
                            showEditSheet = true
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: max(15, layout.headerButtonSize * 0.42), weight: .semibold))
                            .foregroundStyle(theme.ink)
                            .frame(width: layout.headerButtonSize, height: layout.headerButtonSize)
                            .liquidGlassSurface(
                                cornerRadius: layout.headerButtonSize * 0.5,
                                glassMode: repository.preferences.glassMode,
                                refractionIntensity: repository.preferences.refractionIntensity,
                                tintColor: theme.accent,
                                variant: .ultraClear
                            )
                    }
                    .accessibilityLabel("Artist options")
                }

                HStack(spacing: 16) {
                    SnoozyArtworkView(
                        artworkPath: repository.artistOverrideArtwork(for: currentArtistName)
                            ?? tracks.compactMap(\.artworkPath).first,
                        remoteArtworkURL: onlinePage?.imageURL ?? tracks.first?.remoteArtworkURL,
                        size: 76,
                        cornerRadius: 38,
                        theme: theme
                    )
                    .shadow(color: Color.black.opacity(0.28), radius: 10, x: 0, y: 5)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(currentArtistName)
                            .font(SnoozyTypography.display(26))
                            .foregroundStyle(theme.ink)
                            .lineLimit(2)
                        Text(artistHeaderSubtitle)
                            .font(SnoozyTypography.footnote(13))
                            .foregroundStyle(theme.inkMuted)
                    }
                    Spacer()
                }

                SnoozyCollectionActionsRow(
                    playLabel: "Play \(currentArtistName)",
                    shuffleLabel: "Shuffle \(currentArtistName)",
                    isEnabled: !tracks.isEmpty,
                    theme: theme,
                    preferences: repository.preferences,
                    onPlay: {
                        if let first = tracks.first {
                            playback.playTrack(first, queue: tracks, shuffleOverride: false)
                        }
                    },
                    onShuffle: {
                        let shuffled = tracks.shuffled()
                        if let first = shuffled.first {
                            playback.playTrack(first, queue: shuffled, shuffleOverride: true)
                        }
                    },
                    trailing: AnyView(
                        Button {
                            toggleDownloadAllTopSongs()
                        } label: {
                            Image(systemName: allTopSongsDownloaded ? "checkmark.circle.fill" : "arrow.down.circle")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(theme.accent)
                                .frame(width: 46, height: 46)
                                .liquidGlassSurface(
                                    cornerRadius: 23,
                                    glassMode: repository.preferences.glassMode,
                                    refractionIntensity: repository.preferences.refractionIntensity,
                                    tintColor: theme.accent,
                                    variant: .ultraClear
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(downloadTargets.isEmpty || isDownloadingAll)
                        .opacity(downloadTargets.isEmpty ? 0.45 : 1.0)
                        .accessibilityLabel(allTopSongsDownloaded ? "Remove downloaded top songs" : "Download top songs for offline playback")
                    )
                )

                if !albums.isEmpty {
                    Text("Albums")
                        .font(SnoozyTypography.title(layout.sectionTitleSize))
                        .foregroundStyle(theme.ink)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(albums) { album in
                                Button {
                                    onOpenAlbum(album.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        SnoozyArtworkView(artworkPath: album.artworkPath, size: layout.shelfItemSize, cornerRadius: 14, theme: theme)
                                            .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 4)
                                        Text(album.title)
                                            .font(SnoozyTypography.body(14, bold: true))
                                            .foregroundStyle(theme.ink)
                                            .lineLimit(1)
                                        if let year = album.year {
                                            Text(year)
                                                .font(SnoozyTypography.footnote(12))
                                                .foregroundStyle(theme.inkMuted)
                                        }
                                    }
                                    .frame(width: layout.shelfItemSize)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .snoozyHorizontalScrollZone(id: "artist-albums-shelf")
                }

                if let onlinePage {
                    onlineAlbumShelf(title: "Albums", albums: onlinePage.albums)
                    onlineAlbumShelf(title: "Singles & EPs", albums: onlinePage.singles)
                    videoShelf(onlinePage.videos)
                    relatedArtistShelf(onlinePage.relatedArtists)
                    playlistShelf(onlinePage.playlists)
                }

                Text("Songs")
                    .font(SnoozyTypography.title(layout.sectionTitleSize))
                    .foregroundStyle(theme.ink)

                if isLoadingOnlineTracks && tracks.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(theme.accent)
                        Text("Loading songs…")
                            .font(SnoozyTypography.footnote(13))
                            .foregroundStyle(theme.inkMuted)
                    }
                    .padding(.vertical, 6)
                }

                SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                            SnoozyTrackRowView(
                                track: track,
                                subtitle: track.album,
                                trackNumberBadge: localTracks.isEmpty ? index + 1 : nil,
                                isActive: playback.activeTrack?.id == track.id,
                                isFavorite: repository.isFavorite(track.id),
                                showTopSeparator: index > 0,
                                isGrouped: true,
                                theme: theme,
                                preferences: repository.preferences,
                                onTap: { playback.playTrack(track, queue: tracks) },
                                onMenu: { onSelectTrackForMenu(track) },
                                onPlayNext: { playback.playNext(track) },
                                onAddToQueue: { playback.addToQueue(track) },
                                onToggleFavorite: { repository.toggleFavorite(track) }
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, layout.horizontalPadding)
            .padding(.top, layout.isLandscape ? 8 : 10)
            .padding(.bottom, layout.scrollBottomPadding(hasMiniPlayer: playback.activeTrack != nil))
        }
        .background(
            LiquidAuraBackgroundView(
                theme: theme,
                palette: playback.activePalette,
                preferences: repository.preferences,
                audioLevels: playback.audioLevels
            )
        )
        .toolbar(.hidden, for: .navigationBar)
        .task { await loadOnlineTracksIfNeeded() }
        .sheet(isPresented: $showEditSheet) {
            ArtistEditSheetView(
                artistName: currentArtistName,
                repository: repository,
                theme: theme,
                preferences: repository.preferences,
                onSaved: { currentArtistName = $0 }
            )
        }
    }
}

public struct OnlineAlbumDetailScreen: View {
    public let album: OnlineAlbum
    @ObservedObject public var repository: LibraryRepository
    @ObservedObject public var playback: PlaybackController
    public let theme: SnoozyThemeColors
    public let onSelectTrackForMenu: (Track) -> Void
    @State private var resolvedAlbum: OnlineAlbum?
    @State private var songs: [Track] = []
    @State private var isLoadingSongs: Bool = false
    @State private var didLoadSongs: Bool = false
    @State private var loadFailed: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.snoozyLayout) private var layout

    public init(
        album: OnlineAlbum,
        repository: LibraryRepository,
        playback: PlaybackController,
        theme: SnoozyThemeColors,
        onSelectTrackForMenu: @escaping (Track) -> Void
    ) {
        self.album = album
        self.repository = repository
        self.playback = playback
        self.theme = theme
        self.onSelectTrackForMenu = onSelectTrackForMenu
    }

    private var displayAlbum: OnlineAlbum {
        resolvedAlbum ?? album
    }

    private var albumSubtitle: String {
        var parts: [String] = []
        if let kindLabel = displayAlbum.kindLabel {
            parts.append(kindLabel)
        }
        if !displayAlbum.artistName.isEmpty {
            parts.append(displayAlbum.artistName)
        }
        if let year = displayAlbum.year {
            parts.append(year)
        }
        return parts.isEmpty ? "YouTube Music" : parts.joined(separator: " · ")
    }

    public var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 10) {
                    LiquidGlassIconButton(
                        systemImage: "chevron.left",
                        accessibilityLabel: "Back",
                        size: layout.headerButtonSize,
                        theme: theme,
                        preferences: repository.preferences
                    ) {
                        dismiss()
                    }
                    Spacer()
                }

                HStack(spacing: 16) {
                    SnoozyArtworkView(
                        artworkPath: nil,
                        remoteArtworkURL: displayAlbum.artworkURL,
                        size: 76,
                        cornerRadius: 14,
                        theme: theme
                    )
                    .shadow(color: Color.black.opacity(0.28), radius: 10, x: 0, y: 5)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayAlbum.title)
                            .font(SnoozyTypography.display(26))
                            .foregroundStyle(theme.ink)
                            .lineLimit(2)
                        Text(albumSubtitle)
                            .font(SnoozyTypography.footnote(13))
                            .foregroundStyle(theme.inkMuted)
                    }
                    Spacer()
                }

                SnoozyCollectionActionsRow(
                    playLabel: "Play \(displayAlbum.title)",
                    shuffleLabel: "Shuffle \(displayAlbum.title)",
                    isEnabled: !songs.isEmpty,
                    theme: theme,
                    preferences: repository.preferences,
                    onPlay: {
                        if let first = songs.first {
                            playback.playTrack(first, queue: songs, shuffleOverride: false)
                        }
                    },
                    onShuffle: {
                        let shuffled = songs.shuffled()
                        if let first = shuffled.first {
                            playback.playTrack(first, queue: shuffled, shuffleOverride: true)
                        }
                    }
                )

                Text("Songs")
                    .font(SnoozyTypography.title(layout.sectionTitleSize))
                    .foregroundStyle(theme.ink)

                if isLoadingSongs && songs.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(theme.accent)
                        Text("Loading songs…")
                            .font(SnoozyTypography.footnote(13))
                            .foregroundStyle(theme.inkMuted)
                    }
                    .padding(.vertical, 6)
                } else if songs.isEmpty && loadFailed {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Couldn't load songs for this album.")
                            .font(SnoozyTypography.footnote(13))
                            .foregroundStyle(theme.inkMuted)
                        Button("Retry") {
                            Task { await loadAlbumIfNeeded(force: true) }
                        }
                        .font(SnoozyTypography.body(14, bold: true))
                        .foregroundStyle(theme.accent)
                    }
                    .padding(.vertical, 6)
                } else if songs.isEmpty {
                    Text("No songs found for this album yet.")
                        .font(SnoozyTypography.footnote(13))
                        .foregroundStyle(theme.inkMuted)
                }

                if !songs.isEmpty {
                    SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(songs.enumerated()), id: \.element.id) { index, track in
                                SnoozyTrackRowView(
                                    track: track,
                                    subtitle: track.artist,
                                    trackNumberBadge: index + 1,
                                    isActive: playback.activeTrack?.id == track.id,
                                    isFavorite: repository.isFavorite(track.id),
                                    showTopSeparator: index > 0,
                                    isGrouped: true,
                                    theme: theme,
                                    preferences: repository.preferences,
                                    onTap: { playback.playTrack(track, queue: songs) },
                                    onMenu: { onSelectTrackForMenu(track) },
                                    onPlayNext: { playback.playNext(track) },
                                    onAddToQueue: { playback.addToQueue(track) },
                                    onToggleFavorite: { repository.toggleFavorite(track) }
                                )
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, layout.horizontalPadding)
            .padding(.top, layout.isLandscape ? 8 : 10)
            .padding(.bottom, layout.scrollBottomPadding(hasMiniPlayer: playback.activeTrack != nil))
        }
        .background(
            LiquidAuraBackgroundView(
                theme: theme,
                palette: playback.activePalette,
                preferences: repository.preferences,
                audioLevels: playback.audioLevels
            )
        )
        .toolbar(.hidden, for: .navigationBar)
        .task(id: album.id) { await loadAlbumIfNeeded() }
    }

    private func loadAlbumIfNeeded(force: Bool = false) async {
        guard !isLoadingSongs, force || !didLoadSongs else { return }
        isLoadingSongs = true
        defer { isLoadingSongs = false }

        var page: YouTubeAlbumPage?
        for _ in 0..<2 {
            page = try? await YouTubeMusicProvider.albumPage(
                browseID: album.id,
                artistName: album.artistName,
                fallbackTitle: album.title,
                fallbackArtworkURLString: album.artworkURLString
            )
            if page != nil { break }
        }
        guard let page else {
            loadFailed = true
            return
        }

        didLoadSongs = true
        loadFailed = false
        resolvedAlbum = page.album
        let filter = repository.preferences.explicitContentFilter
        songs = page.songs
            .filter { filter.allows(explicit: $0.isExplicit) }
            .map(\.asTrack)
    }
}

/// A YouTube Music playlist opened from an artist page: header artwork,
/// play/shuffle, download-all toggle, save-to-library, and the tracklist.
public struct OnlinePlaylistDetailScreen: View {
    public let playlist: OnlinePlaylistRef
    @ObservedObject public var repository: LibraryRepository
    @ObservedObject public var playback: PlaybackController
    @ObservedObject public var streaming: StreamingService
    public let theme: SnoozyThemeColors
    public let onSelectTrackForMenu: (Track) -> Void
    @State private var resolvedPlaylist: OnlinePlaylistRef?
    @State private var songs: [Track] = []
    @State private var isLoadingSongs: Bool = false
    @State private var didLoadSongs: Bool = false
    @State private var loadFailed: Bool = false
    @State private var isDownloadingAll: Bool = false
    @State private var savedPlaylistID: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.snoozyLayout) private var layout

    public init(
        playlist: OnlinePlaylistRef,
        repository: LibraryRepository,
        playback: PlaybackController,
        streaming: StreamingService,
        theme: SnoozyThemeColors,
        onSelectTrackForMenu: @escaping (Track) -> Void
    ) {
        self.playlist = playlist
        self.repository = repository
        self.playback = playback
        self.streaming = streaming
        self.theme = theme
        self.onSelectTrackForMenu = onSelectTrackForMenu
    }

    private var displayPlaylist: OnlinePlaylistRef {
        resolvedPlaylist ?? playlist
    }

    private var playlistSubtitle: String {
        var parts: [String] = []
        if let author = displayPlaylist.author, !author.isEmpty {
            parts.append(author)
        }
        parts.append("Playlist")
        if !songs.isEmpty {
            parts.append(SnoozyFormat.countLabel(songs.count, "song", "songs"))
        }
        return parts.joined(separator: " · ")
    }

    private var allSongsDownloaded: Bool {
        !songs.isEmpty
            && songs.allSatisfy { track in
                repository.downloadedRemoteTracks.contains { $0.id == track.id }
            }
    }

    public var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 10) {
                    LiquidGlassIconButton(
                        systemImage: "chevron.left",
                        accessibilityLabel: "Back",
                        size: layout.headerButtonSize,
                        theme: theme,
                        preferences: repository.preferences
                    ) {
                        dismiss()
                    }
                    Spacer()
                }

                HStack(spacing: 16) {
                    SnoozyArtworkView(
                        artworkPath: nil,
                        remoteArtworkURL: displayPlaylist.artworkURL,
                        size: 76,
                        cornerRadius: 14,
                        theme: theme
                    )
                    .shadow(color: Color.black.opacity(0.28), radius: 10, x: 0, y: 5)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayPlaylist.title)
                            .font(SnoozyTypography.display(26))
                            .foregroundStyle(theme.ink)
                            .lineLimit(2)
                        Text(playlistSubtitle)
                            .font(SnoozyTypography.footnote(13))
                            .foregroundStyle(theme.inkMuted)
                    }
                    Spacer()
                }

                SnoozyCollectionActionsRow(
                    playLabel: "Play \(displayPlaylist.title)",
                    shuffleLabel: "Shuffle \(displayPlaylist.title)",
                    isEnabled: !songs.isEmpty,
                    theme: theme,
                    preferences: repository.preferences,
                    onPlay: {
                        if let first = songs.first {
                            playback.playTrack(first, queue: songs, shuffleOverride: false)
                        }
                    },
                    onShuffle: {
                        let shuffled = songs.shuffled()
                        if let first = shuffled.first {
                            playback.playTrack(first, queue: shuffled, shuffleOverride: true)
                        }
                    },
                    trailing: AnyView(
                        Button {
                            toggleDownloadAll()
                        } label: {
                            Image(systemName: allSongsDownloaded ? "checkmark.circle.fill" : "arrow.down.circle")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(theme.accent)
                                .frame(width: 46, height: 46)
                                .liquidGlassSurface(
                                    cornerRadius: 23,
                                    glassMode: repository.preferences.glassMode,
                                    refractionIntensity: repository.preferences.refractionIntensity,
                                    tintColor: theme.accent,
                                    variant: .ultraClear
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(songs.isEmpty || isDownloadingAll)
                        .opacity(songs.isEmpty ? 0.45 : 1.0)
                        .accessibilityLabel(allSongsDownloaded ? "Remove downloaded songs" : "Download playlist for offline playback")
                    )
                )

                if let savedPlaylistID {
                    Label("Saved to Library", systemImage: "checkmark.circle.fill")
                        .font(SnoozyTypography.body(14, bold: true))
                        .foregroundStyle(theme.accent)
                } else {
                    LiquidGlassButton(
                        title: "Save to Library",
                        systemImage: "plus.circle",
                        isProminent: false,
                        isDisabled: songs.isEmpty,
                        theme: theme,
                        preferences: repository.preferences
                    ) {
                        saveToLibrary()
                    }
                }

                Text("Songs")
                    .font(SnoozyTypography.title(layout.sectionTitleSize))
                    .foregroundStyle(theme.ink)

                if isLoadingSongs && songs.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(theme.accent)
                        Text("Loading songs…")
                            .font(SnoozyTypography.footnote(13))
                            .foregroundStyle(theme.inkMuted)
                    }
                    .padding(.vertical, 6)
                } else if songs.isEmpty && loadFailed {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Couldn't load songs for this playlist.")
                            .font(SnoozyTypography.footnote(13))
                            .foregroundStyle(theme.inkMuted)
                        Button("Retry") {
                            Task { await loadPlaylistIfNeeded(force: true) }
                        }
                        .font(SnoozyTypography.body(14, bold: true))
                        .foregroundStyle(theme.accent)
                    }
                    .padding(.vertical, 6)
                } else if songs.isEmpty {
                    Text("No songs found for this playlist yet.")
                        .font(SnoozyTypography.footnote(13))
                        .foregroundStyle(theme.inkMuted)
                }

                if !songs.isEmpty {
                    SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(songs.enumerated()), id: \.element.id) { index, track in
                                SnoozyTrackRowView(
                                    track: track,
                                    subtitle: track.artist,
                                    trackNumberBadge: index + 1,
                                    isActive: playback.activeTrack?.id == track.id,
                                    isFavorite: repository.isFavorite(track.id),
                                    showTopSeparator: index > 0,
                                    isGrouped: true,
                                    theme: theme,
                                    preferences: repository.preferences,
                                    onTap: { playback.playTrack(track, queue: songs) },
                                    onMenu: { onSelectTrackForMenu(track) },
                                    onPlayNext: { playback.playNext(track) },
                                    onAddToQueue: { playback.addToQueue(track) },
                                    onToggleFavorite: { repository.toggleFavorite(track) }
                                )
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, layout.horizontalPadding)
            .padding(.top, layout.isLandscape ? 8 : 10)
            .padding(.bottom, layout.scrollBottomPadding(hasMiniPlayer: playback.activeTrack != nil))
        }
        .background(
            LiquidAuraBackgroundView(
                theme: theme,
                palette: playback.activePalette,
                preferences: repository.preferences,
                audioLevels: playback.audioLevels
            )
        )
        .toolbar(.hidden, for: .navigationBar)
        .task(id: playlist.id) { await loadPlaylistIfNeeded() }
    }

    private func loadPlaylistIfNeeded(force: Bool = false) async {
        guard !isLoadingSongs, force || !didLoadSongs else { return }
        isLoadingSongs = true
        defer { isLoadingSongs = false }

        var page: YouTubePlaylistPage?
        for _ in 0..<2 {
            page = try? await YouTubeMusicProvider.playlistPage(
                browseID: playlist.id,
                fallbackTitle: playlist.title,
                fallbackAuthor: playlist.author,
                fallbackArtworkURLString: playlist.artworkURLString
            )
            if page != nil { break }
        }
        guard let page else {
            loadFailed = true
            return
        }

        didLoadSongs = true
        loadFailed = false
        resolvedPlaylist = page.playlist
        let filter = repository.preferences.explicitContentFilter
        songs = page.songs
            .filter { filter.allows(explicit: $0.isExplicit) }
            .map(\.asTrack)
    }

    private func toggleDownloadAll() {
        guard !isDownloadingAll, !songs.isEmpty else { return }
        isDownloadingAll = true
        Task { @MainActor in
            defer { isDownloadingAll = false }
            if allSongsDownloaded {
                streaming.removeDownloads(songs)
            } else {
                for track in songs
                where track.isRemote
                    && !repository.downloadedRemoteTracks.contains(where: { $0.id == track.id }) {
                    await streaming.downloadForOffline(track)
                }
            }
        }
    }

    private func saveToLibrary() {
        guard savedPlaylistID == nil,
              let playlistID = repository.createPlaylist(name: displayPlaylist.title)
        else { return }
        for track in songs {
            repository.addToPlaylist(playlistId: playlistID, track: track)
        }
        savedPlaylistID = playlistID
        repository.bannerMessage = "Saved \"\(displayPlaylist.title)\" to your library."
    }
}

public struct GenreDetailScreen: View {
    public let genreName: String
    @ObservedObject public var repository: LibraryRepository
    @ObservedObject public var playback: PlaybackController
    public let theme: SnoozyThemeColors
    public let onSelectTrackForMenu: (Track) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.snoozyLayout) private var layout

    private var tracks: [Track] {
        LibraryRepository.sortTracks(repository.tracksForGenre(genreName), by: repository.songSort)
    }

    public var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    LiquidGlassIconButton(
                        systemImage: "chevron.left",
                        accessibilityLabel: "Back",
                        size: layout.headerButtonSize,
                        theme: theme,
                        preferences: repository.preferences
                    ) {
                        dismiss()
                    }
                    Spacer()
                }

                HStack(spacing: 16) {
                    SnoozyPlaylistCollageView(
                        artworkPaths: tracks.map(\.artworkPath),
                        remoteArtworkURLs: tracks.map(\.remoteArtworkURL),
                        size: 76,
                        cornerRadius: 18,
                        theme: theme
                    )
                    .shadow(color: Color.black.opacity(0.26), radius: 10, x: 0, y: 5)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(genreName)
                            .font(SnoozyTypography.display(26))
                            .foregroundStyle(theme.ink)
                            .lineLimit(2)
                        Text("\(SnoozyFormat.countLabel(tracks.count, "song", "songs")) · Local Genre")
                            .font(SnoozyTypography.footnote(13))
                            .foregroundStyle(theme.inkMuted)
                    }
                    Spacer()
                }

                SnoozyCollectionActionsRow(
                    playLabel: "Play \(genreName)",
                    shuffleLabel: "Shuffle \(genreName)",
                    isEnabled: !tracks.isEmpty,
                    theme: theme,
                    preferences: repository.preferences,
                    onPlay: {
                        if let first = tracks.first {
                            playback.playTrack(first, queue: tracks, shuffleOverride: false)
                        }
                    },
                    onShuffle: {
                        let shuffled = tracks.shuffled()
                        if let first = shuffled.first {
                            playback.playTrack(first, queue: shuffled, shuffleOverride: true)
                        }
                    }
                )

                SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                            SnoozyTrackRowView(
                                track: track,
                                subtitle: "\(track.artist) · \(track.album)",
                                isActive: playback.activeTrack?.id == track.id,
                                isFavorite: repository.isFavorite(track.id),
                                showTopSeparator: index > 0,
                                isGrouped: true,
                                theme: theme,
                                preferences: repository.preferences,
                                onTap: { playback.playTrack(track, queue: tracks) },
                                onMenu: { onSelectTrackForMenu(track) },
                                onPlayNext: { playback.playNext(track) },
                                onAddToQueue: { playback.addToQueue(track) },
                                onToggleFavorite: { repository.toggleFavorite(track) }
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, layout.horizontalPadding)
            .padding(.top, layout.isLandscape ? 8 : 10)
            .padding(.bottom, layout.scrollBottomPadding(hasMiniPlayer: playback.activeTrack != nil))
        }
        .background(
            LiquidAuraBackgroundView(
                theme: theme,
                palette: playback.activePalette,
                preferences: repository.preferences,
                audioLevels: playback.audioLevels
            )
        )
        .toolbar(.hidden, for: .navigationBar)
    }
}

public struct FolderDetailScreen: View {
    public let folderName: String
    @ObservedObject public var repository: LibraryRepository
    @ObservedObject public var playback: PlaybackController
    public let theme: SnoozyThemeColors
    public let onSelectTrackForMenu: (Track) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.snoozyLayout) private var layout

    private var tracks: [Track] {
        LibraryRepository.sortTracks(repository.tracksForFolder(folderName), by: repository.songSort)
    }

    public var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    LiquidGlassIconButton(
                        systemImage: "chevron.left",
                        accessibilityLabel: "Back",
                        size: layout.headerButtonSize,
                        theme: theme,
                        preferences: repository.preferences
                    ) {
                        dismiss()
                    }
                    Spacer()
                }

                HStack(spacing: 16) {
                    ZStack(alignment: .bottomTrailing) {
                        SnoozyArtworkView(
                            artworkPath: tracks.compactMap(\.artworkPath).first,
                            size: 76,
                            cornerRadius: 18,
                            theme: theme,
                            placeholderSymbol: "folder.fill"
                        )
                        .shadow(color: Color.black.opacity(0.26), radius: 10, x: 0, y: 5)

                        Circle()
                            .fill(theme.accent)
                            .frame(width: 24, height: 24)
                            .overlay(
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Color.white)
                            )
                            .offset(x: 3, y: 3)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(folderName)
                            .font(SnoozyTypography.display(26))
                            .foregroundStyle(theme.ink)
                            .lineLimit(2)
                        Text("\(SnoozyFormat.countLabel(tracks.count, "song", "songs")) · On My iPhone > Snoozy")
                            .font(SnoozyTypography.footnote(13))
                            .foregroundStyle(theme.inkMuted)
                    }
                    Spacer()
                }

                SnoozyCollectionActionsRow(
                    playLabel: "Play folder",
                    shuffleLabel: "Shuffle folder",
                    isEnabled: !tracks.isEmpty,
                    theme: theme,
                    preferences: repository.preferences,
                    onPlay: {
                        if let first = tracks.first {
                            playback.playTrack(first, queue: tracks, shuffleOverride: false)
                        }
                    },
                    onShuffle: {
                        let shuffled = tracks.shuffled()
                        if let first = shuffled.first {
                            playback.playTrack(first, queue: shuffled, shuffleOverride: true)
                        }
                    }
                )

                SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                            SnoozyTrackRowView(
                                track: track,
                                subtitle: "\(track.artist) · \(track.album)",
                                isActive: playback.activeTrack?.id == track.id,
                                isFavorite: repository.isFavorite(track.id),
                                showTopSeparator: index > 0,
                                isGrouped: true,
                                theme: theme,
                                preferences: repository.preferences,
                                onTap: { playback.playTrack(track, queue: tracks) },
                                onMenu: { onSelectTrackForMenu(track) },
                                onPlayNext: { playback.playNext(track) },
                                onAddToQueue: { playback.addToQueue(track) },
                                onToggleFavorite: { repository.toggleFavorite(track) }
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, layout.horizontalPadding)
            .padding(.top, layout.isLandscape ? 8 : 10)
            .padding(.bottom, layout.scrollBottomPadding(hasMiniPlayer: playback.activeTrack != nil))
        }
        .background(
            LiquidAuraBackgroundView(
                theme: theme,
                palette: playback.activePalette,
                preferences: repository.preferences,
                audioLevels: playback.audioLevels
            )
        )
        .toolbar(.hidden, for: .navigationBar)
    }
}
