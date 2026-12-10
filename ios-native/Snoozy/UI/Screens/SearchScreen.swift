import SwiftUI
import UIKit

public enum LocalSearchScope: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case songs = "Songs"
    case artists = "Artists"
    case albums = "Albums"
    case playlists = "Playlists"
    case genres = "Genres"

    public var id: String { rawValue }
}

public struct SearchScreen: View {
    @ObservedObject public var repository: LibraryRepository
    @ObservedObject public var playback: PlaybackController
    @ObservedObject public var streaming: StreamingService
    public let theme: SnoozyThemeColors
    public let onOpenAlbum: (String) -> Void
    public let onOpenArtist: (String) -> Void
    public let onOpenGenre: (String) -> Void
    public let onOpenPlaylist: (String) -> Void
    public let onOpenLibraryCategory: (LibraryTab) -> Void
    public let onSelectTrackForMenu: (Track) -> Void

    @State private var query: String = ""
    @State private var selectedScope: LocalSearchScope = .all
    @Environment(\.snoozyLayout) private var layout

    public init(
        repository: LibraryRepository,
        playback: PlaybackController,
        streaming: StreamingService,
        theme: SnoozyThemeColors,
        onOpenAlbum: @escaping (String) -> Void,
        onOpenArtist: @escaping (String) -> Void,
        onOpenGenre: @escaping (String) -> Void,
        onOpenPlaylist: @escaping (String) -> Void = { _ in },
        onOpenLibraryCategory: @escaping (LibraryTab) -> Void = { _ in },
        onSelectTrackForMenu: @escaping (Track) -> Void
    ) {
        self.repository = repository
        self.playback = playback
        self.streaming = streaming
        self.theme = theme
        self.onOpenAlbum = onOpenAlbum
        self.onOpenArtist = onOpenArtist
        self.onOpenGenre = onOpenGenre
        self.onOpenPlaylist = onOpenPlaylist
        self.onOpenLibraryCategory = onOpenLibraryCategory
        self.onSelectTrackForMenu = onSelectTrackForMenu
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searchResults: LibrarySearchResults {
        guard !trimmedQuery.isEmpty else { return LibrarySearchResults() }
        return repository.searchLibrary(query: trimmedQuery)
    }

    private var matchingSongs: [Track] { searchResults.songs }
    private var matchingAlbums: [Album] { searchResults.albums }
    private var matchingArtists: [String] { searchResults.artists }
    private var matchingPlaylists: [Playlist] { searchResults.playlists }
    private var matchingGenres: [String] { searchResults.genres }

    private var onlineArtistGroups: [OnlineArtistGroup] {
        OnlineArtistGrouping.groups(
            from: streaming.sections,
            excluding: Set(matchingArtists)
        )
    }

    private var hasAnyMatches: Bool {
        !searchResults.isEmpty
    }

    public var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                headerRow
                liquidGlassSearchBar

                if !trimmedQuery.isEmpty {
                    scopeFilterRow
                }

                if trimmedQuery.isEmpty {
                    recentSearchesView
                    trendingStreamingSection
                    browseLocalCategoriesSection
                } else {
                    searchResultsContent
                    onlineStreamingResultsSection
                    onlineProviderNotices
                    if !hasAnyMatches && !streaming.isSearching && streaming.sections.isEmpty {
                        emptySearchResultsView
                    }
                }
            }
            .padding(.horizontal, layout.horizontalPadding)
            .padding(.top, layout.isLandscape ? 8 : 10)
            .padding(.bottom, layout.scrollBottomPadding(hasMiniPlayer: playback.activeTrack != nil))
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: trimmedQuery) {
            await runOnlineSearch()
        }
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Search")
                    .font(SnoozyTypography.display(layout.headerTitleSize))
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Text("Offline library and free streaming, \(SnoozyFormat.countLabel(repository.tracks.count, "song", "songs")) local")
                    .font(SnoozyTypography.footnote(12))
                    .foregroundStyle(theme.inkMuted)
                    .lineLimit(1)
            }

            Spacer()
        }
    }

    private var liquidGlassSearchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(theme.accent)

            TextField("Songs, artists, albums, playlists, folders…", text: $query)
                .font(SnoozyTypography.body(15))
                .foregroundStyle(theme.ink)
                .submitLabel(.search)
                .onSubmit {
                    if !trimmedQuery.isEmpty {
                        repository.addRecentSearch(trimmedQuery)
                    }
                }

            if !query.isEmpty {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                        query = ""
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.inkMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .liquidGlassSurface(
            cornerRadius: 16,
            glassMode: repository.preferences.glassMode,
            refractionIntensity: repository.preferences.refractionIntensity,
            tintColor: theme.accent
        )
    }

    private var scopeFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            SnoozyGlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(LocalSearchScope.allCases) { scope in
                        let isSelected = (selectedScope == scope)
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
                                selectedScope = scope
                            }
                        } label: {
                            Text(scope.rawValue)
                                .font(SnoozyTypography.caption(12, bold: true))
                                .foregroundStyle(isSelected ? theme.accentInk : theme.ink)
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .liquidGlassSurface(
                                    cornerRadius: 17,
                                    glassMode: repository.preferences.glassMode,
                                    refractionIntensity: repository.preferences.refractionIntensity,
                                    tintColor: theme.accent,
                                    isProminent: isSelected,
                                    variant: .ultraClear
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .snoozyHorizontalScrollZone(id: "search-scope-pills")
    }

    @ViewBuilder
    private var searchResultsContent: some View {
        let byId = repository.tracksById

        if (selectedScope == .all || selectedScope == .songs) && !matchingSongs.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Songs (\(matchingSongs.count))")
                    .font(SnoozyTypography.title(19))
                    .foregroundStyle(theme.ink)

                SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(matchingSongs.enumerated()), id: \.element.id) { index, track in
                            SnoozyTrackRowView(
                                track: track,
                                subtitle: "\(track.artist) · \(track.album)",
                                isActive: playback.activeTrack?.id == track.id,
                                isFavorite: repository.isFavorite(track.id),
                                showTopSeparator: index > 0,
                                isGrouped: true,
                                theme: theme,
                                preferences: repository.preferences,
                                onTap: {
                                    repository.addRecentSearch(trimmedQuery)
                                    playback.playTrack(track, queue: matchingSongs)
                                },
                                onMenu: {
                                    onSelectTrackForMenu(track)
                                },
                                onPlayNext: {
                                    playback.playNext(track)
                                },
                                onAddToQueue: {
                                    playback.addToQueue(track)
                                },
                                onToggleFavorite: {
                                    repository.toggleFavorite(track.id)
                                }
                            )
                        }
                    }
                }
            }
        }

        if (selectedScope == .all || selectedScope == .artists) && !matchingArtists.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Artists (\(matchingArtists.count))")
                    .font(SnoozyTypography.title(19))
                    .foregroundStyle(theme.ink)

                SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(matchingArtists.enumerated()), id: \.element) { index, artist in
                            let artistTracks = repository.tracksForArtist(artist)
                            VStack(spacing: 0) {
                                if index > 0 {
                                    Rectangle()
                                        .fill(Color.white.opacity(theme.isDark ? 0.08 : 0.14))
                                        .frame(height: 0.5)
                                        .padding(.leading, 68)
                                }
                                Button {
                                    repository.addRecentSearch(trimmedQuery)
                                    onOpenArtist(artist)
                                } label: {
                                    HStack(spacing: 12) {
                                        SnoozyArtworkView(
                                            artworkPath: artistTracks.first?.artworkPath,
                                            size: 46,
                                            cornerRadius: 23,
                                            theme: theme
                                        )
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(artist)
                                                .font(SnoozyTypography.body(15, bold: true))
                                                .foregroundStyle(theme.ink)
                                                .lineLimit(1)
                                            Text("Artist · \(SnoozyFormat.countLabel(artistTracks.count, "song", "songs"))")
                                                .font(SnoozyTypography.footnote(12))
                                                .foregroundStyle(theme.inkMuted)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(theme.inkFaint)
                                    }
                                    .padding(.horizontal, 14)
                                    .frame(height: 60)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }

        if (selectedScope == .all || selectedScope == .albums) && !matchingAlbums.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Albums (\(matchingAlbums.count))")
                    .font(SnoozyTypography.title(19))
                    .foregroundStyle(theme.ink)

                SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(matchingAlbums.enumerated()), id: \.element.id) { index, album in
                            VStack(spacing: 0) {
                                if index > 0 {
                                    Rectangle()
                                        .fill(Color.white.opacity(theme.isDark ? 0.08 : 0.14))
                                        .frame(height: 0.5)
                                        .padding(.leading, 68)
                                }
                                Button {
                                    repository.addRecentSearch(trimmedQuery)
                                    onOpenAlbum(album.id)
                                } label: {
                                    HStack(spacing: 12) {
                                        SnoozyArtworkView(
                                            artworkPath: album.artworkPath,
                                            size: 46,
                                            cornerRadius: 8,
                                            theme: theme
                                        )
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(album.title)
                                                .font(SnoozyTypography.body(15, bold: true))
                                                .foregroundStyle(theme.ink)
                                                .lineLimit(1)
                                            Text("Album · \(album.artist)")
                                                .font(SnoozyTypography.footnote(12))
                                                .foregroundStyle(theme.inkMuted)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(theme.inkFaint)
                                    }
                                    .padding(.horizontal, 14)
                                    .frame(height: 60)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }

        if (selectedScope == .all || selectedScope == .playlists) && !matchingPlaylists.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Playlists (\(matchingPlaylists.count))")
                    .font(SnoozyTypography.title(19))
                    .foregroundStyle(theme.ink)

                SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(matchingPlaylists.enumerated()), id: \.element.id) { index, playlist in
                            let pTracks = playlist.trackIds.compactMap { byId[$0] }
                            VStack(spacing: 0) {
                                if index > 0 {
                                    Rectangle()
                                        .fill(Color.white.opacity(theme.isDark ? 0.08 : 0.14))
                                        .frame(height: 0.5)
                                        .padding(.leading, 68)
                                }
                                Button {
                                    repository.addRecentSearch(trimmedQuery)
                                    onOpenPlaylist(playlist.id)
                                } label: {
                                    HStack(spacing: 12) {
                                        if let art = playlist.artworkPath, !art.isEmpty {
                                            SnoozyArtworkView(
                                                artworkPath: art,
                                                size: 46,
                                                cornerRadius: 8,
                                                theme: theme
                                            )
                                        } else {
                                            SnoozyPlaylistCollageView(
                                                artworkPaths: pTracks.map(\.artworkPath),
                                                size: 46,
                                                cornerRadius: 8,
                                                theme: theme
                                            )
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(playlist.name)
                                                .font(SnoozyTypography.body(15, bold: true))
                                                .foregroundStyle(theme.ink)
                                                .lineLimit(1)
                                            Text("Playlist · \(SnoozyFormat.countLabel(pTracks.count, "song", "songs"))")
                                                .font(SnoozyTypography.footnote(12))
                                                .foregroundStyle(theme.inkMuted)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(theme.inkFaint)
                                    }
                                    .padding(.horizontal, 14)
                                    .frame(height: 60)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }

        if (selectedScope == .all || selectedScope == .genres) && !matchingGenres.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Genres (\(matchingGenres.count))")
                    .font(SnoozyTypography.title(19))
                    .foregroundStyle(theme.ink)

                SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(matchingGenres.enumerated()), id: \.element) { index, genre in
                            VStack(spacing: 0) {
                                if index > 0 {
                                    Rectangle()
                                        .fill(Color.white.opacity(theme.isDark ? 0.08 : 0.14))
                                        .frame(height: 0.5)
                                        .padding(.leading, 54)
                                }
                                Button {
                                    repository.addRecentSearch(trimmedQuery)
                                    onOpenGenre(genre)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "guitars.fill")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(theme.accent)
                                            .frame(width: 28)
                                        Text(genre)
                                            .font(SnoozyTypography.body(15, bold: true))
                                            .foregroundStyle(theme.ink)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(theme.inkFaint)
                                    }
                                    .padding(.horizontal, 14)
                                    .frame(height: 52)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private var emptySearchResultsView: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(theme.inkFaint)
            Text("No Local Matches for \"\(trimmedQuery)\"")
                .font(SnoozyTypography.headline(17))
                .foregroundStyle(theme.ink)
            Text("Check the spelling or try searching by song title, artist, album, playlist, or folder.")
                .font(SnoozyTypography.footnote(13))
                .foregroundStyle(theme.inkMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }

    @ViewBuilder
    private var recentSearchesView: some View {
        if !repository.recentSearches.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Recent Searches")
                        .font(SnoozyTypography.title(19))
                        .foregroundStyle(theme.ink)
                    Spacer()
                    Button("Clear") {
                        repository.clearRecentSearches()
                    }
                    .font(SnoozyTypography.caption(13, bold: true))
                    .foregroundStyle(theme.accent)
                }

                SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(repository.recentSearches.enumerated()), id: \.element) { index, term in
                            VStack(spacing: 0) {
                                if index > 0 {
                                    Rectangle()
                                        .fill(Color.white.opacity(theme.isDark ? 0.08 : 0.14))
                                        .frame(height: 0.5)
                                        .padding(.leading, 48)
                                }
                                Button {
                                    query = term
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "magnifyingglass")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(theme.accent)
                                            .frame(width: 22)
                                        Text(term)
                                            .font(SnoozyTypography.body(15))
                                            .foregroundStyle(theme.ink)
                                        Spacer()
                                        Image(systemName: "arrow.up.left")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(theme.inkFaint)
                                    }
                                    .padding(.horizontal, 14)
                                    .frame(height: 48)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private var browseLocalCategoriesSection: some View {
        return VStack(alignment: .leading, spacing: 12) {
            Text("Browse Local Library")
                .font(SnoozyTypography.title(19))
                .foregroundStyle(theme.ink)

            LazyVGrid(columns: layout.gridItems, spacing: 12) {
                localCategoryTile(
                    title: "Favorites",
                    subtitle: SnoozyFormat.countLabel(repository.favoriteTracks.count, "song", "songs"),
                    icon: "star.fill",
                    gradient: [Color(red: 0.12, green: 0.56, blue: 0.38), Color(red: 0.04, green: 0.28, blue: 0.19)],
                    artworkPath: repository.favoriteTracks.first?.artworkPath
                ) {
                    onOpenLibraryCategory(.favorites)
                }

                localCategoryTile(
                    title: "All Songs",
                    subtitle: SnoozyFormat.countLabel(repository.tracks.count, "song", "songs"),
                    icon: "music.note",
                    gradient: [Color(red: 0.14, green: 0.42, blue: 0.54), Color(red: 0.06, green: 0.20, blue: 0.30)],
                    artworkPath: repository.sortedSongs.first?.artworkPath
                ) {
                    onOpenLibraryCategory(.songs)
                }

                localCategoryTile(
                    title: "Albums",
                    subtitle: SnoozyFormat.countLabel(repository.albums.count, "album", "albums"),
                    icon: "square.stack.fill",
                    gradient: [Color(red: 0.26, green: 0.34, blue: 0.58), Color(red: 0.11, green: 0.15, blue: 0.32)],
                    artworkPath: repository.recentlyAddedAlbums.first?.artworkPath
                ) {
                    onOpenLibraryCategory(.albums)
                }

                localCategoryTile(
                    title: "Folders",
                    subtitle: SnoozyFormat.countLabel(repository.folderNames.count, "folder", "folders"),
                    icon: "folder.fill",
                    gradient: [Color(red: 0.22, green: 0.46, blue: 0.36), Color(red: 0.08, green: 0.22, blue: 0.17)],
                    artworkPath: repository.recentTracks.first?.artworkPath
                ) {
                    onOpenLibraryCategory(.folders)
                }

                ForEach(repository.genreNames.prefix(6), id: \.self) { genre in
                    let gTracks = repository.tracksForGenre(genre)
                    localCategoryTile(
                        title: genre,
                        subtitle: SnoozyFormat.countLabel(gTracks.count, "song", "songs"),
                        icon: "guitars.fill",
                        gradient: [Color(red: 0.18, green: 0.38, blue: 0.44), Color(red: 0.07, green: 0.18, blue: 0.22)],
                        artworkPath: gTracks.first?.artworkPath
                    ) {
                        onOpenGenre(genre)
                    }
                }
            }
        }
    }

    // MARK: - Online streaming

    private func runOnlineSearch() async {
        guard streaming.anyProviderEnabled else { return }
        if trimmedQuery.isEmpty {
            await streaming.loadTrendingIfNeeded()
            return
        }
        guard trimmedQuery.count >= 2 else {
            await streaming.search(query: "")
            return
        }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        await streaming.search(query: trimmedQuery)
    }

    @ViewBuilder
    private var trendingStreamingSection: some View {
        if repository.preferences.audiusEnabled,
           streaming.isTrendingLoading || !streaming.trendingTracks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("Trending on Audius")
                        .font(SnoozyTypography.title(19))
                        .foregroundStyle(theme.ink)
                    Spacer()
                    Text("FREE FULL TRACKS")
                        .font(SnoozyTypography.caption(10, bold: true))
                        .foregroundStyle(theme.accent)
                }

                if streaming.isTrendingLoading {
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(theme.accent)
                        Text("Loading free tracks…")
                            .font(SnoozyTypography.footnote(13))
                            .foregroundStyle(theme.inkMuted)
                    }
                    .frame(height: 48)
                    .padding(.horizontal, 4)
                } else {
                    SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(streaming.trendingTracks.enumerated()), id: \.element.id) { index, track in
                                onlineTrackRow(
                                    track,
                                    queue: streaming.trendingTracks,
                                    showTopSeparator: index > 0
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var onlineStreamingResultsSection: some View {
        if streaming.anyProviderEnabled,
           !streaming.sections.isEmpty || (streaming.isSearching && streaming.sections.isEmpty) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.accent)
                    Text("Online")
                        .font(SnoozyTypography.title(19))
                        .foregroundStyle(theme.ink)
                    if streaming.isSearching {
                        ProgressView()
                            .controlSize(.small)
                            .tint(theme.accent)
                    }
                    Spacer()
                }
                .padding(.horizontal, 4)

                if streaming.isSearching && streaming.sections.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(theme.accent)
                        Text("Searching free and connected catalogs…")
                            .font(SnoozyTypography.footnote(13))
                            .foregroundStyle(theme.inkMuted)
                    }
                    .frame(height: 48)
                    .padding(.horizontal, 4)
                }

                if (selectedScope == .all || selectedScope == .artists), !onlineArtistGroups.isEmpty {
                    onlineArtistsCard
                }

                ForEach(streaming.sections) { section in
                    onlineSectionCard(section: section)
                }

                Text("YouTube Music and Audius stream full tracks inside Snoozy. Every provider here is free and ad-free.")
                    .font(SnoozyTypography.caption(11))
                    .foregroundStyle(theme.inkMuted)
                    .padding(.horizontal, 4)
            }
        }
    }

    @ViewBuilder
    private var onlineArtistsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "person.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.accent)
                Text("Artists")
                    .font(SnoozyTypography.headline(15))
                    .foregroundStyle(theme.inkMuted)
                Spacer()
                Text("\(onlineArtistGroups.count)")
                    .font(SnoozyTypography.caption(11, bold: true))
                    .foregroundStyle(theme.inkFaint)
                    .monospacedDigit()
            }
            .padding(.horizontal, 4)

            SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(onlineArtistGroups.prefix(6).enumerated()), id: \.element.name) { index, group in
                        VStack(spacing: 0) {
                            if index > 0 {
                                Rectangle()
                                    .fill(Color.white.opacity(theme.isDark ? 0.08 : 0.14))
                                    .frame(height: 0.5)
                                    .padding(.leading, 78)
                            }
                            Button {
                                repository.addRecentSearch(trimmedQuery)
                                onOpenArtist(group.name)
                            } label: {
                                HStack(spacing: 12) {
                                    SnoozyArtworkView(
                                        artworkPath: nil,
                                        remoteArtworkURL: group.tracks.first?.artworkURL,
                                        size: 52,
                                        cornerRadius: 26,
                                        theme: theme
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(group.name)
                                            .font(SnoozyTypography.body(15, bold: true))
                                            .foregroundStyle(theme.ink)
                                            .lineLimit(1)
                                        Text("Artist · \(group.providers.map(\.displayName).joined(separator: " · "))")
                                            .font(SnoozyTypography.footnote(12))
                                            .foregroundStyle(theme.inkMuted)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(theme.inkFaint)
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 64)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(group.name), artist")
                        }
                    }
                }
            }
        }
    }

    private func onlineSectionCard(section: OnlineTrackSection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: section.provider.systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.accent)
                Text(section.title)
                    .font(SnoozyTypography.headline(15))
                    .foregroundStyle(theme.inkMuted)
                Spacer()
                Text("\(section.tracks.count)")
                    .font(SnoozyTypography.caption(11, bold: true))
                    .foregroundStyle(theme.inkFaint)
                    .monospacedDigit()
            }
            .padding(.horizontal, 4)

            SnoozyGroupedCard(theme: theme, preferences: repository.preferences) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(section.tracks.enumerated()), id: \.element.id) { index, track in
                        onlineTrackRow(
                            track,
                            queue: section.tracks,
                            showTopSeparator: index > 0
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var onlineProviderNotices: some View {
        if streaming.anyProviderEnabled && !streaming.isSearching {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(MusicProviderID.allCases, id: \.self) { provider in
                    if let message = onlineIssueMessage(for: provider) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: provider.systemImage)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(theme.inkFaint)
                            Text("\(provider.displayName): \(message)")
                                .font(SnoozyTypography.caption(11))
                                .foregroundStyle(theme.inkMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func onlineIssueMessage(for provider: MusicProviderID) -> String? {
        guard let state = streaming.providerStates[provider] else { return nil }
        switch state {
        case .unavailable(let reason):
            return reason
        case .failed(let message):
            return message
        case .idle, .loading, .ready:
            return nil
        }
    }

    private func onlineTrackRow(
        _ track: OnlineTrack,
        queue: [OnlineTrack],
        showTopSeparator: Bool
    ) -> some View {
        VStack(spacing: 0) {
            if showTopSeparator {
                Rectangle()
                    .fill(Color.white.opacity(theme.isDark ? 0.08 : 0.14))
                    .frame(height: 0.5)
                    .padding(.leading, 74)
            }

            Button {
                openOnlineTrack(track, queue: queue)
            } label: {
                HStack(spacing: 12) {
                    SnoozyArtworkView(
                        artworkPath: nil,
                        remoteArtworkURL: track.artworkURL,
                        size: 48,
                        cornerRadius: 10,
                        theme: theme
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(SnoozyTypography.body(15, bold: true))
                            .foregroundStyle(theme.ink)
                            .lineLimit(1)
                        Text("\(track.artist) · \(track.album)")
                            .font(SnoozyTypography.footnote(12))
                            .foregroundStyle(theme.inkMuted)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    VStack(alignment: .trailing, spacing: 3) {
                        HStack(spacing: 4) {
                            Image(systemName: track.provider.systemImage)
                                .font(.system(size: 9, weight: .bold))
                            Text(track.badgeLabel)
                                .font(.system(size: 9, weight: .heavy, design: .rounded))
                            if track.isExplicit {
                                Text("E")
                                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                                    .foregroundStyle(theme.inkFaint)
                                    .padding(.horizontal, 3)
                                    .padding(.vertical, 0.5)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                                            .stroke(theme.inkFaint.opacity(0.55), lineWidth: 0.6)
                                    )
                            }
                        }
                        .foregroundStyle(theme.accent)

                        if !track.durationLabel.isEmpty {
                            Text(track.durationLabel)
                                .font(SnoozyTypography.caption(10))
                                .foregroundStyle(theme.inkFaint)
                                .monospacedDigit()
                        }
                    }

                    Image(systemName: track.canPlayInApp ? "play.fill" : "arrow.up.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(theme.inkFaint)
                        .frame(width: 16)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 62)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                if track.canPlayInApp {
                    Button {
                        playback.playNext(track.asTrack)
                    } label: {
                        Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                    Button {
                        playback.addToQueue(track.asTrack)
                    } label: {
                        Label("Add to Queue", systemImage: "text.badge.plus")
                    }
                }
                if let externalURL = track.externalURL {
                    Button {
                        UIApplication.shared.open(externalURL)
                    } label: {
                        Label("Open in \(track.provider.displayName)", systemImage: "arrow.up.right.square")
                    }
                }
            }
        }
    }

    private func openOnlineTrack(_ track: OnlineTrack, queue: [OnlineTrack]) {
        if !trimmedQuery.isEmpty {
            repository.addRecentSearch(trimmedQuery)
        }
        if track.canPlayInApp {
            let playableQueue = queue.filter(\.canPlayInApp).map(\.asTrack)
            playback.playTrack(track.asTrack, queue: playableQueue)
        } else if let externalURL = track.externalURL {
            UIApplication.shared.open(externalURL)
        }
    }

    private func localCategoryTile(
        title: String,
        subtitle: String,
        icon: String,
        gradient: [Color],
        artworkPath: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(
                    colors: gradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                HStack {
                    Spacer()
                    VStack {
                        if let artworkPath {
                            SnoozyArtworkView(
                                artworkPath: artworkPath,
                                size: 54,
                                cornerRadius: 10,
                                theme: theme
                            )
                            .rotationEffect(.degrees(10))
                            .shadow(color: Color.black.opacity(0.35), radius: 6, x: 0, y: 3)
                            .offset(x: 6, y: 6)
                        } else {
                            Image(systemName: icon)
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(Color.white.opacity(0.24))
                                .padding(10)
                        }
                        Spacer()
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(SnoozyTypography.body(15, bold: true))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(SnoozyTypography.caption(11, bold: true))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .lineLimit(1)
                }
                .padding(12)
            }
            .frame(height: 92)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }
}
