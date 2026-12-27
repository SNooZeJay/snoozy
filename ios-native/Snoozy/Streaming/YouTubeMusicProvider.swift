import Foundation

/// Keyless YouTube Music search through the public `WEB_REMIX` InnerTube
/// endpoint, with audio resolved on demand by a direct player request. No
/// account, no API key, no OAuth. Search returns metadata only;
/// `streamURL(for:)` is called the moment a track starts, because YouTube
/// stream URLs expire.
public enum YouTubeMusicProvider {
    public static let searchEndpoint = "https://music.youtube.com/youtubei/v1/search?prettyPrint=false"
    public static let watchBase = "https://music.youtube.com/watch?v="

    static let clientName = "WEB_REMIX"
    static let clientVersion = "1.20241127.01.00"
    /// InnerTube "Songs" filter. Base64 of the canonical songs-only param blob.
    static let songsFilter = "EgWKAQIIAWoKEAkQBRAKEAMQBA=="

    // MARK: - Search

    public static func search(
        query: String,
        limit: Int = 25,
        languageCode: String = "en",
        countryCode: String = "US"
    ) async throws -> [OnlineTrack] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var request = try makeSearchRequest(
            query: trimmed,
            languageCode: languageCode,
            countryCode: countryCode
        )
        request.timeoutInterval = 25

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

        let parsed = try tracks(from: data)
        return Array(parsed.prefix(max(1, min(limit, 50))))
    }

    static func makeSearchRequest(
        query: String,
        languageCode: String,
        countryCode: String
    ) throws -> URLRequest {
        guard let url = URL(string: searchEndpoint) else {
            throw StreamingError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue(languageCode, forHTTPHeaderField: "Accept-Language")

        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": clientName,
                    "clientVersion": clientVersion,
                    "hl": languageCode,
                    "gl": countryCode
                ]
            ],
            "query": query,
            "params": songsFilter
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    // MARK: - Response parsing

    /// Walks the InnerTube response defensively. The tree changes shape between
    /// rollouts, so a missing branch costs results, never the whole response.
    static func tracks(from data: Data) throws -> [OnlineTrack] {
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw StreamingError.decodingFailed
        }
        guard let root = root as? [String: Any],
              let contents = root["contents"] as? [String: Any],
              let tabbed = contents["tabbedSearchResultsRenderer"] as? [String: Any],
              let tabs = tabbed["tabs"] as? [[String: Any]],
              let tab = tabs.first,
              let tabRenderer = tab["tabRenderer"] as? [String: Any],
              let content = tabRenderer["content"] as? [String: Any],
              let sectionList = content["sectionListRenderer"] as? [String: Any],
              let sections = sectionList["contents"] as? [[String: Any]]
        else { return [] }

        var seen = Set<String>()
        var results: [OnlineTrack] = []

        for section in sections {
            guard let shelf = section["musicShelfRenderer"] as? [String: Any],
                  let items = shelf["contents"] as? [[String: Any]]
            else { continue }

            for item in items {
                guard let row = item["musicResponsiveListItemRenderer"] as? [String: Any],
                      let track = track(from: row),
                      seen.insert(track.id).inserted
                else { continue }
                results.append(track)
            }
        }
        return results
    }

    static func track(from row: [String: Any]) -> OnlineTrack? {
        guard let playlist = row["playlistItemData"] as? [String: Any],
              let videoID = playlist["videoId"] as? String,
              !videoID.isEmpty
        else { return nil }

        let flexColumns = row["flexColumns"] as? [[String: Any]] ?? []

        guard let title = flexColumnText(flexColumns.first), !title.isEmpty else {
            return nil
        }
        let subtitle = flexColumnText(flexColumns.dropFirst().first) ?? ""
        var metadata = parseSubtitle(subtitle)

        // Top-songs and album rows carry extra columns: plays, then a
        // duration or the album name. Fold those in when present.
        if flexColumns.count == 3, metadata.duration == nil,
           let clock = parseClockDuration(flexColumnText(flexColumns[2]) ?? "") {
            // Playlist rows: title, artist, duration.
            metadata.duration = clock
        }
        if flexColumns.count >= 4 {
            let playsText = flexColumnText(flexColumns[2]) ?? ""
            let fourthText = flexColumnText(flexColumns[3]) ?? ""
            if metadata.duration == nil, let clock = parseClockDuration(fourthText) {
                metadata.duration = clock
            } else if playsText.contains("plays"), metadata.album.isEmpty, !fourthText.isEmpty {
                metadata.album = fourthText
            }
        }

        let thumbnailRenderer = (row["thumbnail"] as? [String: Any])?["musicThumbnailRenderer"] as? [String: Any]
        let thumbnails = (thumbnailRenderer?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let artworkRaw = thumbnails?.last?["url"] as? String
        let artwork = artworkRaw.map(upscaleArtwork)

        return OnlineTrack(
            id: videoID,
            provider: .youTube,
            title: title,
            artist: metadata.artist.isEmpty ? "YouTube Music" : metadata.artist,
            album: metadata.album.isEmpty ? "YouTube Music" : metadata.album,
            duration: metadata.duration ?? 0,
            streamURLString: nil,
            artworkURLString: artwork,
            externalURLString: "\(watchBase)\(videoID)",
            isPreview: false,
            isExplicit: isExplicitBadge(in: row)
        )
    }

    /// Explicit tracks carry a music inline badge on list and radio rows.
    private static func isExplicitBadge(in row: [String: Any]) -> Bool {
        let badges = row["badges"] as? [[String: Any]] ?? []
        return badges.contains { badge in
            let inline = badge["musicInlineBadgeRenderer"] as? [String: Any]
            let icon = inline?["icon"] as? [String: Any]
            return icon?["iconType"] as? String == "MUSIC_EXPLICIT_BADGE"
        }
    }

    struct SubtitleMetadata: Equatable {
        var artist: String
        var album: String
        var duration: Double?
    }

    /// Subtitle runs arrive as `Artist • Album • 4:05`. Some rows omit the
    /// album, some carry a year; the duration is always the trailing clock.
    static func parseSubtitle(_ raw: String) -> SubtitleMetadata {
        let parts = raw
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .components(separatedBy: "•")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !parts.isEmpty else {
            return SubtitleMetadata(artist: "", album: "", duration: nil)
        }

        var duration: Double?
        var remaining = parts
        if let last = remaining.last, let seconds = parseClockDuration(last) {
            duration = seconds
            remaining.removeLast()
        }

        let artist = remaining.first ?? ""
        let album = remaining.dropFirst().joined(separator: " • ")
        return SubtitleMetadata(artist: artist, album: album, duration: duration)
    }

    /// Parses `4:05`, `1:02:03`, or a plain second count.
    static func parseClockDuration(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }

        var total: Double = 0
        for part in parts {
            guard !part.isEmpty, let value = Double(part), value >= 0 else { return nil }
            total = total * 60 + value
        }
        return total > 0 ? total : nil
    }

    /// The shelf serves 60/120 px thumbnails. Google's image proxy honours any
    /// `w-h` pair, so swap in 544 px instead of shipping a blurry row.
    static func upscaleArtwork(_ raw: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "=w\\d+-h\\d+") else {
            return raw
        }
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        return regex.stringByReplacingMatches(
            in: raw,
            options: [],
            range: range,
            withTemplate: "=w544-h544"
        )
    }

    private static func flexColumnText(_ column: [String: Any]?) -> String? {
        guard let renderer = column?["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
              let text = renderer["text"] as? [String: Any],
              let runs = text["runs"] as? [[String: Any]]
        else { return nil }

        let joined = runs.compactMap { $0["text"] as? String }.joined()
        let trimmed = joined.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Artist and album pages

    struct ArtistCardRef {
        var name: String
        var imageURLString: String?
        var monthlyListeners: String?
        var browseID: String
    }

    private static var innerTubeContext: [String: Any] {
        [
            "client": [
                "clientName": clientName,
                "clientVersion": clientVersion,
                "hl": "en",
                "gl": "US"
            ]
        ]
    }

    private static func postInnerTube(path: String, body: [String: Any], androidMusic: Bool = false) async throws -> Data {
        guard let url = URL(string: "https://music.youtube.com/youtubei/v1/\(path)?prettyPrint=false") else {
            throw StreamingError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if androidMusic {
            request.setValue("com.google.android.apps.youtube.music/8.25.52 (Linux; U; Android 14) gzip", forHTTPHeaderField: "User-Agent")
            request.setValue("AIzaSyC9NKVM85MalLyB_g5zP3xVZFCa0bip2x8", forHTTPHeaderField: "X-Goog-Api-Key")
        } else {
            request.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                forHTTPHeaderField: "User-Agent"
            )
            request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
            request.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 25

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw StreamingError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw StreamingError.httpStatus(http.statusCode)
        }
        guard !data.isEmpty else { throw StreamingError.emptyResponse }
        return data
    }

    /// Resolves an artist name to their channel page: official image,
    /// monthly audience, top songs, albums, and singles.
    public static func artistPage(artistName: String) async throws -> YouTubeArtistPage? {
        let name = artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        let searchData = try await postInnerTube(
            path: "search",
            body: ["context": innerTubeContext, "query": name]
        )
        guard let card = artistCard(from: searchData) else { return nil }

        let browseData = try await postInnerTube(
            path: "browse",
            body: ["context": innerTubeContext, "browseId": card.browseID]
        )
        let page = artistPage(
            from: browseData,
            browseID: card.browseID,
            cardName: card.name,
            cardImageURLString: card.imageURLString,
            cardMonthlyListeners: card.monthlyListeners
        )

        // The channel shelves carry only the first releases. The Albums and
        // Singles & EPs headers link to full discography pages, so follow
        // them and merge without duplicating shelf entries.
        let endpoints = discographyEndpoints(from: browseData)
        var fullAlbums: [OnlineAlbum] = []
        if let endpoint = endpoints.albums {
            fullAlbums = (try? await discographyAlbums(
                endpoint: endpoint,
                artistName: page.name,
                sectionTitle: "Albums"
            )) ?? []
        }
        var fullSingles: [OnlineAlbum] = []
        if let endpoint = endpoints.singles {
            fullSingles = (try? await discographyAlbums(
                endpoint: endpoint,
                artistName: page.name,
                sectionTitle: "Singles & EPs"
            )) ?? []
        }
        return mergedDiscography(page, fullAlbums: fullAlbums, fullSingles: fullSingles)
    }

    /// A "view all" discography page linked from an artist shelf header.
    struct DiscographyEndpoint: Equatable, Sendable {
        let browseID: String
        let params: String?
    }

    /// Shelf header endpoints for the full Albums and Singles & EPs pages.
    static func discographyEndpoints(
        from data: Data
    ) -> (albums: DiscographyEndpoint?, singles: DiscographyEndpoint?) {
        guard let root = jsonObject(from: data) else { return (nil, nil) }
        var albums: DiscographyEndpoint?
        var singles: DiscographyEndpoint?
        for section in sectionList(in: root) {
            guard let carousel = section["musicCarouselShelfRenderer"] as? [String: Any],
                  let header = carousel["header"] as? [String: Any]
            else { continue }
            let title = runsText(firstValue(in: header, key: "title"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard let endpoint = firstValue(in: header, key: "browseEndpoint") as? [String: Any],
                  let browseID = endpoint["browseId"] as? String,
                  !browseID.isEmpty
            else { continue }
            let value = DiscographyEndpoint(
                browseID: browseID,
                params: endpoint["params"] as? String
            )
            if title == "albums" {
                albums = value
            } else if title.contains("single") {
                singles = value
            }
        }
        return (albums, singles)
    }

    /// Parses one full discography page (grid of two-row release cards).
    static func discographyAlbums(
        from data: Data,
        artistName: String,
        sectionTitle: String
    ) -> [OnlineAlbum] {
        guard let root = jsonObject(from: data) else { return [] }
        var grids: [[String: Any]] = []
        collectDicts(key: "gridRenderer", in: root, into: &grids)

        var albums: [OnlineAlbum] = []
        var seen = Set<String>()
        for grid in grids {
            for item in grid["items"] as? [[String: Any]] ?? [] {
                guard let row = item["musicTwoRowItemRenderer"] as? [String: Any],
                      let album = onlineAlbum(from: row, artistName: artistName, sectionTitle: sectionTitle),
                      seen.insert(album.id).inserted
                else { continue }
                albums.append(album)
            }
        }
        return albums
    }

    /// Continuation token for the next discography or playlist page.
    /// Modern responses nest the token under continuationCommand.
    static func continuationToken(from data: Data) -> String? {
        guard let root = jsonObject(from: data),
              let item = firstValue(in: root, key: "continuationItemRenderer") as? [String: Any],
              let endpoint = firstValue(in: item, key: "continuationEndpoint") as? [String: Any]
        else { return nil }
        if let token = endpoint["token"] as? String, !token.isEmpty {
            return token
        }
        if let command = endpoint["continuationCommand"] as? [String: Any],
           let token = command["token"] as? String, !token.isEmpty {
            return token
        }
        return nil
    }

    /// Loads every page of a full discography endpoint, following
    /// continuation tokens until the release list is exhausted.
    static func discographyAlbums(
        endpoint: DiscographyEndpoint,
        artistName: String,
        sectionTitle: String
    ) async throws -> [OnlineAlbum] {
        var results: [OnlineAlbum] = []
        var seen = Set<String>()
        var continuation: String?
        for _ in 0..<10 {
            var body: [String: Any] = ["context": innerTubeContext, "browseId": endpoint.browseID]
            if let params = endpoint.params, !params.isEmpty {
                body["params"] = params
            }
            if let continuation {
                body["continuation"] = continuation
            }
            let data = try await postInnerTube(path: "browse", body: body)
            for album in discographyAlbums(from: data, artistName: artistName, sectionTitle: sectionTitle)
            where seen.insert(album.id).inserted {
                results.append(album)
            }
            continuation = continuationToken(from: data)
            guard let continuation, !continuation.isEmpty else { break }
        }
        return results
    }

    /// Finds an artist's album, single, or EP by title through the channel
    /// discography. Used when navigation arrives with only an album key,
    /// such as "Go to Album" from an online track's menu.
    public static func resolveOnlineAlbum(artistName: String, title: String) async -> OnlineAlbum? {
        guard let page = try? await artistPage(artistName: artistName) else { return nil }
        return discographyMatch(albums: page.albums, singles: page.singles, title: title)
    }

    static func discographyMatch(
        albums: [OnlineAlbum],
        singles: [OnlineAlbum],
        title: String
    ) -> OnlineAlbum? {
        let wanted = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return nil }
        let candidates = albums + singles
        if let exact = candidates.first(where: {
            $0.title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == wanted
        }) {
            return exact
        }
        return candidates.first {
            let candidate = $0.title.lowercased()
            return candidate.contains(wanted) || wanted.contains(candidate)
        }
    }

    /// Loads a YouTube Music playlist page, following continuation tokens
    /// so long playlists return every track in order.
    public static func playlistPage(
        browseID: String,
        fallbackTitle: String,
        fallbackAuthor: String? = nil,
        fallbackArtworkURLString: String? = nil
    ) async throws -> YouTubePlaylistPage {
        var ref: OnlinePlaylistRef?
        var songs: [OnlineTrack] = []
        var seen = Set<String>()
        var continuation: String?
        for _ in 0..<20 {
            var body: [String: Any] = ["context": innerTubeContext, "browseId": browseID]
            if let continuation {
                body["continuation"] = continuation
            }
            let data = try await postInnerTube(path: "browse", body: body)
            if ref == nil {
                ref = playlistRef(
                    from: data,
                    browseID: browseID,
                    fallbackTitle: fallbackTitle,
                    fallbackAuthor: fallbackAuthor,
                    fallbackArtworkURLString: fallbackArtworkURLString
                )
            }
            for song in playlistSongs(from: data) where seen.insert(song.id).inserted {
                songs.append(song)
            }
            continuation = continuationToken(from: data)
            guard let continuation, !continuation.isEmpty else { break }
        }
        let resolvedRef = ref ?? OnlinePlaylistRef(
            id: browseID,
            title: fallbackTitle,
            author: fallbackAuthor,
            artworkURLString: fallbackArtworkURLString
        )
        let finished = songs.map {
            trackWithAlbum($0, albumTitle: resolvedRef.title, artistName: resolvedRef.author ?? "", artworkURLString: resolvedRef.artworkURLString)
        }
        return YouTubePlaylistPage(playlist: resolvedRef, songs: finished)
    }

    static func playlistRef(
        from data: Data,
        browseID: String,
        fallbackTitle: String,
        fallbackAuthor: String?,
        fallbackArtworkURLString: String?
    ) -> OnlinePlaylistRef {
        let fallback = OnlinePlaylistRef(
            id: browseID,
            title: fallbackTitle,
            author: fallbackAuthor,
            artworkURLString: fallbackArtworkURLString
        )
        guard let root = jsonObject(from: data), let header = headerRenderer(in: root) else {
            return fallback
        }
        let title = runsText(header["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return fallback }

        let subtitle = runsText(header["subtitle"])
        let parts = subtitle
            .components(separatedBy: "•")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let authorCandidate = parts.dropFirst().first {
            !($0.count == 4 && $0.allSatisfy { $0.isNumber })
        }
        let artwork = thumbnailURL(in: header["thumbnail"] as? [String: Any])
            ?? thumbnailURL(in: header["foregroundThumbnail"] as? [String: Any])
            ?? fallbackArtworkURLString
        return OnlinePlaylistRef(
            id: browseID,
            title: title,
            author: authorCandidate ?? fallbackAuthor,
            artworkURLString: artwork.map(upscaleArtwork)
        )
    }

    /// Track rows from one playlist page response, in document order.
    /// Handles shelf contents and append-continuation payloads alike.
    static func playlistSongs(from data: Data) -> [OnlineTrack] {
        guard let root = jsonObject(from: data) else { return [] }
        var rows: [[String: Any]] = []
        func collectItems(_ items: [[String: Any]]) {
            for item in items {
                if let row = item["musicResponsiveListItemRenderer"] as? [String: Any] {
                    rows.append(row)
                }
            }
        }
        for section in sectionList(in: root) {
            for value in section.values {
                guard let shelf = value as? [String: Any] else { continue }
                if let items = shelf["contents"] as? [[String: Any]] {
                    collectItems(items)
                }
                if let items = shelf["continuationItems"] as? [[String: Any]] {
                    collectItems(items)
                }
            }
        }
        if let action = firstValue(in: root, key: "appendContinuationItemsAction") as? [String: Any],
           let items = action["continuationItems"] as? [[String: Any]] {
            collectItems(items)
        }

        var songs: [OnlineTrack] = []
        var seen = Set<String>()
        for row in rows {
            guard let track = track(from: row), seen.insert(track.id).inserted else { continue }
            songs.append(track)
        }
        return songs
    }

    /// Appends full-discography releases to the shelf page without duplicates.
    static func mergedDiscography(
        _ page: YouTubeArtistPage,
        fullAlbums: [OnlineAlbum],
        fullSingles: [OnlineAlbum]
    ) -> YouTubeArtistPage {
        var seen = Set(page.albums.map(\.id) + page.singles.map(\.id))
        var albums = page.albums
        var singles = page.singles
        for album in fullAlbums where seen.insert(album.id).inserted {
            albums.append(album)
        }
        for album in fullSingles where seen.insert(album.id).inserted {
            singles.append(album)
        }
        return YouTubeArtistPage(
            browseID: page.browseID,
            name: page.name,
            imageURLString: page.imageURLString,
            monthlyListeners: page.monthlyListeners,
            subscriberText: page.subscriberText,
            songs: page.songs,
            albums: albums,
            singles: singles,
            videos: page.videos,
            relatedArtists: page.relatedArtists,
            playlists: page.playlists
        )
    }

    private static func collectDicts(key: String, in object: Any?, into output: inout [[String: Any]]) {
        if let dict = object as? [String: Any] {
            if let value = dict[key] as? [String: Any] {
                output.append(value)
            }
            for value in dict.values {
                collectDicts(key: key, in: value, into: &output)
            }
        } else if let array = object as? [Any] {
            for value in array {
                collectDicts(key: key, in: value, into: &output)
            }
        }
    }

    public static func albumPage(
        browseID: String,
        artistName: String,
        fallbackTitle: String,
        fallbackArtworkURLString: String?
    ) async throws -> YouTubeAlbumPage {
        let data = try await postInnerTube(
            path: "browse",
            body: ["context": innerTubeContext, "browseId": browseID]
        )
        return albumPage(
            from: data,
            browseID: browseID,
            artistName: artistName,
            fallbackTitle: fallbackTitle,
            fallbackArtworkURLString: fallbackArtworkURLString
        )
    }

    static func artistCard(from data: Data) -> ArtistCardRef? {
        guard let root = jsonObject(from: data),
              let shelf = firstSection(in: root, rendererKey: "musicCardShelfRenderer"),
              let browseID = browseEndpointID(in: shelf["onTap"]) ?? browseEndpointID(in: shelf),
              !browseID.isEmpty
        else { return nil }

        let name = runsText(shelf["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        let subtitle = runsText(shelf["subtitle"])
        let monthly = subtitle
            .components(separatedBy: "•")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .last
            .flatMap { $0.contains("monthly") ? $0 : nil }

        return ArtistCardRef(
            name: name,
            imageURLString: thumbnailURL(in: shelf["thumbnail"] as? [String: Any]).map(upscaleArtwork),
            monthlyListeners: monthly,
            browseID: browseID
        )
    }

    static func artistPage(
        from data: Data,
        browseID: String,
        cardName: String,
        cardImageURLString: String?,
        cardMonthlyListeners: String?
    ) -> YouTubeArtistPage {
        guard let root = jsonObject(from: data) else {
            return YouTubeArtistPage(
                browseID: browseID,
                name: cardName,
                imageURLString: cardImageURLString,
                monthlyListeners: cardMonthlyListeners,
                subscriberText: nil,
                songs: [],
                albums: [],
                singles: [],
                videos: [],
                relatedArtists: [],
                playlists: []
            )
        }

        let header = headerRenderer(in: root)
        let headerName = header.map { runsText($0["title"]).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let name = headerName.isEmpty ? cardName : headerName
        let image = header.flatMap { thumbnailURL(in: $0["foregroundThumbnail"] as? [String: Any]) }
            ?? header.flatMap { thumbnailURL(in: $0["thumbnail"] as? [String: Any]) }
            ?? cardImageURLString
        let monthly = header.flatMap { monthlyListenerText(in: $0) } ?? cardMonthlyListeners
        let subscribers = header.flatMap { subscriberText(in: $0) }

        var songs: [OnlineTrack] = []
        var seenSongIDs = Set<String>()
        var albums: [OnlineAlbum] = []
        var singles: [OnlineAlbum] = []
        var seenAlbumIDs = Set<String>()
        var videos: [OnlineTrack] = []
        var seenVideoIDs = Set<String>()
        var relatedArtists: [OnlineArtistRef] = []
        var seenArtistIDs = Set<String>()
        var playlists: [OnlinePlaylistRef] = []
        var seenPlaylistIDs = Set<String>()

        for section in sectionList(in: root) {
            if let shelf = section["musicShelfRenderer"] as? [String: Any] {
                for item in shelf["contents"] as? [[String: Any]] ?? [] {
                    guard let row = item["musicResponsiveListItemRenderer"] as? [String: Any],
                          let track = track(from: row),
                          seenSongIDs.insert(track.id).inserted
                    else { continue }
                    songs.append(track)
                }
            }
            if let carousel = section["musicCarouselShelfRenderer"] as? [String: Any] {
                let headerTitle = runsText(firstValue(in: carousel["header"], key: "title"))
                for item in carousel["contents"] as? [[String: Any]] ?? [] {
                    guard let row = item["musicTwoRowItemRenderer"] as? [String: Any] else { continue }
                    if let album = onlineAlbum(from: row, artistName: name, sectionTitle: headerTitle),
                       seenAlbumIDs.insert(album.id).inserted {
                        if album.kindLabel != nil {
                            singles.append(album)
                        } else {
                            albums.append(album)
                        }
                        continue
                    }
                    if let playlist = onlinePlaylist(from: row),
                       seenPlaylistIDs.insert(playlist.id).inserted {
                        playlists.append(playlist)
                        continue
                    }
                    if let videoID = watchEndpointVideoID(in: row),
                       musicPageType(in: row) == "MUSIC_PAGE_TYPE_ARTIST",
                       seenVideoIDs.insert(videoID).inserted,
                       let video = videoTrack(from: row, videoID: videoID, fallbackArtist: name) {
                        videos.append(video)
                        continue
                    }
                    if let artist = relatedArtist(from: row, excluding: browseID),
                       seenArtistIDs.insert(artist.id).inserted {
                        relatedArtists.append(artist)
                    }
                }
            }
        }

        return YouTubeArtistPage(
            browseID: browseID,
            name: name,
            imageURLString: image.map(upscaleArtwork),
            monthlyListeners: monthly,
            subscriberText: subscribers,
            songs: songs,
            albums: albums,
            singles: singles,
            videos: videos,
            relatedArtists: relatedArtists,
            playlists: playlists
        )
    }

    static func albumPage(
        from data: Data,
        browseID: String,
        artistName: String,
        fallbackTitle: String,
        fallbackArtworkURLString: String?
    ) -> YouTubeAlbumPage {
        let fallbackAlbum = OnlineAlbum(
            id: browseID,
            title: fallbackTitle,
            artistName: artistName,
            artworkURLString: fallbackArtworkURLString
        )
        guard let root = jsonObject(from: data) else {
            return YouTubeAlbumPage(album: fallbackAlbum, songs: [])
        }

        let header = headerRenderer(in: root)
        let title = header.map { runsText($0["title"]).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let subtitle = header.map { runsText($0["subtitle"]) } ?? ""
        let parts = subtitle
            .components(separatedBy: "•")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let year = parts.last { $0.count == 4 && $0.allSatisfy { $0.isNumber } }
        let kind = parts.first { ["Album", "Single", "EP"].contains($0) }
        let headerArtwork = header.flatMap { thumbnailURL(in: $0["thumbnail"] as? [String: Any]) }
            ?? header.flatMap { thumbnailURL(in: $0["foregroundThumbnail"] as? [String: Any]) }
        let album = OnlineAlbum(
            id: browseID,
            title: title.isEmpty ? fallbackTitle : title,
            artistName: artistName,
            year: year,
            kindLabel: kind,
            artworkURLString: (headerArtwork ?? fallbackArtworkURLString).map(upscaleArtwork)
        )

        var songs: [OnlineTrack] = []
        var seen = Set<String>()
        for section in sectionList(in: root) {
            for (key, value) in section {
                guard key.hasSuffix("Renderer"), let shelf = value as? [String: Any],
                      let items = shelf["contents"] as? [[String: Any]]
                else { continue }
                for item in items {
                    guard let row = item["musicResponsiveListItemRenderer"] as? [String: Any],
                          let track = track(from: row),
                          seen.insert(track.id).inserted
                    else { continue }
                    songs.append(trackWithAlbum(track, albumTitle: album.title, artistName: artistName, artworkURLString: album.artworkURLString))
                }
            }
        }
        return YouTubeAlbumPage(album: album, songs: songs)
    }

    private static func trackWithAlbum(_ track: OnlineTrack, albumTitle: String, artistName: String, artworkURLString: String?) -> OnlineTrack {
        OnlineTrack(
            id: track.id,
            provider: track.provider,
            title: track.title,
            artist: track.artist.isEmpty ? artistName : track.artist,
            album: albumTitle,
            duration: track.duration,
            streamURLString: track.streamURLString,
            artworkURLString: track.artworkURLString ?? artworkURLString,
            externalURLString: track.externalURLString,
            isPreview: track.isPreview,
            isExplicit: track.isExplicit
        )
    }

    private static func onlineAlbum(from row: [String: Any], artistName: String, sectionTitle: String) -> OnlineAlbum? {
        guard let browseID = browseEndpointID(in: row), browseID.hasPrefix("MPRE") else { return nil }
        let title = runsText(row["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let subtitle = runsText(row["subtitle"])
        let parts = subtitle
            .components(separatedBy: "•")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let year = parts.last { $0.count == 4 && $0.allSatisfy { $0.isNumber } }
        var kind: String?
        if parts.contains("Single") || sectionTitle.lowercased().contains("single") {
            kind = "Single"
        } else if parts.contains("EP") {
            kind = "EP"
        }

        return OnlineAlbum(
            id: browseID,
            title: title,
            artistName: artistName,
            year: year,
            kindLabel: kind,
            artworkURLString: thumbnailURL(in: (row["thumbnail"] as? [String: Any]) ?? (row["thumbnailRenderer"] as? [String: Any])).map(upscaleArtwork)
        )
    }

    /// Playlist cards on artist pages: playlist page type with a VL browse ID.
    private static func onlinePlaylist(from row: [String: Any]) -> OnlinePlaylistRef? {
        guard musicPageType(in: row) == "MUSIC_PAGE_TYPE_PLAYLIST",
              let browseID = browseEndpointID(in: row),
              browseID.hasPrefix("VL")
        else { return nil }
        let title = runsText(row["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let subtitle = runsText(row["subtitle"])
        let parts = subtitle
            .components(separatedBy: "•")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let author = parts.count > 1 ? parts[1] : nil
        return OnlinePlaylistRef(
            id: browseID,
            title: title,
            author: author,
            artworkURLString: thumbnailURL(in: (row["thumbnail"] as? [String: Any]) ?? (row["thumbnailRenderer"] as? [String: Any])).map(upscaleArtwork)
        )
    }

    /// Two-row video cards carry a watch endpoint and an artist page type.
    /// Playlist cards also expose a watch endpoint, so the page type keeps
    /// them out of the video shelf.
    private static func videoTrack(
        from row: [String: Any],
        videoID: String,
        fallbackArtist: String
    ) -> OnlineTrack? {
        let title = runsText(row["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let subtitle = runsText(row["subtitle"])
        let parts = subtitle
            .components(separatedBy: "•")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let artist = parts.first ?? fallbackArtist
        return OnlineTrack(
            id: videoID,
            provider: .youTube,
            title: title,
            artist: artist.isEmpty ? fallbackArtist : artist,
            album: "YouTube Music",
            duration: 0,
            streamURLString: nil,
            artworkURLString: thumbnailURL(in: (row["thumbnail"] as? [String: Any]) ?? (row["thumbnailRenderer"] as? [String: Any])).map(upscaleArtwork),
            externalURLString: "\(watchBase)\(videoID)",
            isPreview: false,
            isExplicit: false
        )
    }

    private static func relatedArtist(from row: [String: Any], excluding browseID: String) -> OnlineArtistRef? {
        guard musicPageType(in: row) == "MUSIC_PAGE_TYPE_ARTIST",
              watchEndpointVideoID(in: row) == nil,
              let id = browseEndpointID(in: row),
              id.hasPrefix("UC"),
              id != browseID
        else { return nil }
        let name = runsText(row["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let monthly = runsText(row["subtitle"])
            .components(separatedBy: "•")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { $0.lowercased().contains("monthly") }
        return OnlineArtistRef(
            id: id,
            name: name,
            monthlyListeners: monthly,
            artworkURLString: thumbnailURL(in: (row["thumbnail"] as? [String: Any]) ?? (row["thumbnailRenderer"] as? [String: Any])).map(upscaleArtwork)
        )
    }

    private static func watchEndpointVideoID(in object: Any?) -> String? {
        if let dict = object as? [String: Any] {
            if let endpoint = dict["watchEndpoint"] as? [String: Any],
               let id = endpoint["videoId"] as? String,
               !id.isEmpty {
                return id
            }
            for value in dict.values {
                if let id = watchEndpointVideoID(in: value) { return id }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let id = watchEndpointVideoID(in: value) { return id }
            }
        }
        return nil
    }

    private static func musicPageType(in object: Any?) -> String? {
        if let dict = object as? [String: Any] {
            if let pageType = dict["pageType"] as? String, !pageType.isEmpty {
                return pageType
            }
            for value in dict.values {
                if let pageType = musicPageType(in: value) { return pageType }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let pageType = musicPageType(in: value) { return pageType }
            }
        }
        return nil
    }

    private static func jsonObject(from data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func sectionList(in root: [String: Any]) -> [[String: Any]] {
        var sections: [[String: Any]] = []
        // Single-column pages (artists, older albums) put shelves in the
        // first tab's content.
        if let tabs = firstValue(in: root, key: "tabs") as? [[String: Any]],
           let tab = tabs.first,
           let content = (tab["tabRenderer"] as? [String: Any])?["content"] as? [String: Any],
           let list = (content["sectionListRenderer"] as? [String: Any])?["contents"] as? [[String: Any]] {
            sections.append(contentsOf: list)
        }
        // Two-column album pages put the track shelf under
        // secondaryContents; the tab content holds only a teaser section.
        // Parsers dedupe by ID, so merging both sources is safe.
        if let secondary = firstValue(in: root, key: "secondaryContents") as? [String: Any],
           let list = (secondary["sectionListRenderer"] as? [String: Any])?["contents"] as? [[String: Any]] {
            sections.append(contentsOf: list)
        }
        return sections
    }

    private static func firstSection(in root: [String: Any], rendererKey: String) -> [String: Any]? {
        for section in sectionList(in: root) {
            if let shelf = section[rendererKey] as? [String: Any] {
                return shelf
            }
        }
        return nil
    }

    private static func headerRenderer(in root: [String: Any]) -> [String: Any]? {
        let keys = [
            "musicImmersiveHeaderRenderer",
            "musicVisualHeaderRenderer",
            "musicResponsiveHeaderRenderer",
            "musicDetailHeaderRenderer",
            "musicHeaderRenderer"
        ]
        if let header = root["header"] as? [String: Any] {
            for key in keys {
                if let value = header[key] as? [String: Any] {
                    return value
                }
            }
        }
        for key in keys {
            if let value = firstValue(in: root["contents"], key: key) as? [String: Any] {
                return value
            }
        }
        return nil
    }

    private static func monthlyListenerText(in header: [String: Any]) -> String? {
        let text = runsText(header["monthlyListenerCount"]).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func subscriberText(in header: [String: Any]) -> String? {
        guard let button = (header["subscriptionButton"] as? [String: Any])?["subscribeButtonRenderer"] as? [String: Any] else {
            return nil
        }
        let short = runsText(button["subscriberCountText"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !short.isEmpty { return short }
        let long = runsText(button["longSubscriberCountText"]).trimmingCharacters(in: .whitespacesAndNewlines)
        return long.isEmpty ? nil : long
    }

    private static func runsText(_ object: Any?) -> String {
        guard let dict = object as? [String: Any] else { return "" }
        if let runs = dict["runs"] as? [[String: Any]] {
            return runs.compactMap { $0["text"] as? String }.joined()
        }
        return dict["simpleText"] as? String ?? ""
    }

    /// Thumbnail URLs arrive under several wrappers (`thumbnail` with a
    /// musicThumbnailRenderer, two-row `thumbnailRenderer`, or a bare
    /// thumbnails array). Collect every thumbnails entry under the given
    /// object and return the widest one.
    private static func thumbnailURL(in thumbnailObject: [String: Any]?) -> String? {
        guard let thumbnailObject else { return nil }
        var found: [(url: String, width: Int)] = []
        collectThumbnails(in: thumbnailObject, into: &found)
        guard !found.isEmpty else { return nil }
        if let widest = found.max(by: { $0.width < $1.width }), widest.width > 0 {
            return widest.url
        }
        return found.last?.url
    }

    private static func collectThumbnails(
        in object: Any?,
        into output: inout [(url: String, width: Int)]
    ) {
        if let dict = object as? [String: Any] {
            if let thumbnails = dict["thumbnails"] as? [[String: Any]] {
                for entry in thumbnails {
                    if let url = entry["url"] as? String, !url.isEmpty {
                        output.append((url, entry["width"] as? Int ?? 0))
                    }
                }
            }
            for value in dict.values {
                collectThumbnails(in: value, into: &output)
            }
        } else if let array = object as? [Any] {
            for value in array {
                collectThumbnails(in: value, into: &output)
            }
        }
    }

    private static func browseEndpointID(in object: Any?) -> String? {
        if let dict = object as? [String: Any] {
            if let endpoint = dict["browseEndpoint"] as? [String: Any],
               let id = endpoint["browseId"] as? String, !id.isEmpty {
                return id
            }
            for value in dict.values {
                if let id = browseEndpointID(in: value) {
                    return id
                }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let id = browseEndpointID(in: value) {
                    return id
                }
            }
        }
        return nil
    }

    private static func firstValue(in object: Any?, key: String) -> Any? {
        if let dict = object as? [String: Any] {
            if let value = dict[key] {
                return value
            }
            for value in dict.values {
                if let found = firstValue(in: value, key: key) {
                    return found
                }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let found = firstValue(in: value, key: key) {
                    return found
                }
            }
        }
        return nil
    }

    // MARK: - Lyrics

    private static var androidMusicContext: [String: Any] {
        [
            "client": [
                "clientName": "ANDROID_MUSIC",
                "clientVersion": "8.25.52",
                "androidSdkVersion": 34,
                "hl": "en",
                "gl": "US",
                "osVersion": "14",
                "deviceMake": "Google",
                "deviceModel": "Pixel 8",
                "userAgent": "com.google.android.apps.youtube.music/8.25.52 (Linux; U; Android 14) gzip"
            ]
        ]
    }

    /// Timed lyrics through the watch-next lyrics tab, following the same
    /// flow Metrolist uses: next endpoint for the lyrics browse ID, then
    /// browse with the Android Music client for timed lines, falling back
    /// to the plain description shelf.
    public static func lyrics(videoID: String) async throws -> ParsedLyrics? {
        guard !videoID.isEmpty else { return nil }

        let nextData = try await postInnerTube(
            path: "next",
            body: ["context": innerTubeContext, "videoId": videoID]
        )
        guard let root = jsonObject(from: nextData),
              let lyricsID = lyricsBrowseID(in: root)
        else { return nil }

        let androidData = try? await postInnerTube(
            path: "browse",
            body: ["context": androidMusicContext, "browseId": lyricsID],
            androidMusic: true
        )
        if let androidData, let timed = timedLyrics(from: androidData) {
            return timed
        }

        let webData = try await postInnerTube(
            path: "browse",
            body: ["context": innerTubeContext, "browseId": lyricsID]
        )
        if let timed = timedLyrics(from: webData) {
            return timed
        }
        return plainLyrics(from: webData)
    }

    static func timedLyrics(from data: Data) -> ParsedLyrics? {
        guard let root = jsonObject(from: data),
              let array = firstValue(in: root, key: "timedLyricsData") as? [[String: Any]],
              !array.isEmpty
        else { return nil }

        var entries: [(Double, String)] = []
        for element in array {
            guard let rawText = element["lyricLine"] as? String else { continue }
            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let cue = element["cueRange"] as? [String: Any]
            let startMs = intValue(cue?["startTimeMilliseconds"]) ?? 0
            entries.append((Double(startMs) / 1000.0, text))
        }
        guard !entries.isEmpty else { return nil }
        entries.sort { $0.0 < $1.0 }
        let lines = entries.enumerated().map { idx, entry in
            LyricLine(id: idx, timeSeconds: entry.0, text: entry.1)
        }
        return ParsedLyrics(lines: lines, isSynced: true, sourceLabel: "YouTube Music")
    }

    static func plainLyrics(from data: Data) -> ParsedLyrics? {
        guard let root = jsonObject(from: data),
              let shelf = firstValue(in: root, key: "musicDescriptionShelfRenderer") as? [String: Any],
              let description = shelf["description"] as? [String: Any]
        else { return nil }

        let text = runsText(description)
        let rawLines = text
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !rawLines.isEmpty else { return nil }

        let lines = rawLines.enumerated().map { LyricLine(id: $0.offset, timeSeconds: nil, text: $0.element) }
        return ParsedLyrics(lines: lines, isSynced: false, sourceLabel: "YouTube Music")
    }

    private static func intValue(_ object: Any?) -> Int? {
        if let int = object as? Int { return int }
        if let string = object as? String { return Int(string) }
        return nil
    }

    private static func lyricsBrowseID(in object: Any?) -> String? {
        if let dict = object as? [String: Any] {
            if let id = dict["browseId"] as? String, id.hasPrefix("MPLYt") {
                return id
            }
            for value in dict.values {
                if let found = lyricsBrowseID(in: value) {
                    return found
                }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let found = lyricsBrowseID(in: value) {
                    return found
                }
            }
        }
        return nil
    }

    // MARK: - Radio

    /// Builds a radio queue from the same automix station YouTube Music uses
    /// for the up-next panel. The first request returns the station handle;
    /// the second expands it into tracks.
    public static func radioTracks(videoID: String, limit: Int = 50) async throws -> [OnlineTrack] {
        guard !videoID.isEmpty else { return [] }
        let nextData = try await postInnerTube(
            path: "next",
            body: ["context": innerTubeContext, "videoId": videoID, "isAudioOnly": true]
        )
        guard let request = automixRequest(in: nextData) else { return [] }

        var body: [String: Any] = ["context": innerTubeContext, "playlistId": request.playlistID]
        if let params = request.params {
            body["params"] = params
        }
        let radioData = try await postInnerTube(path: "next", body: body)
        return radioTracks(from: radioData, limit: limit)
    }

    static func radioTracks(from data: Data, limit: Int = 50) -> [OnlineTrack] {
        guard let root = jsonObject(from: data),
              let panel = firstValue(in: root, key: "playlistPanelRenderer") as? [String: Any]
        else { return [] }

        var tracks: [OnlineTrack] = []
        var seen = Set<String>()
        for item in panel["contents"] as? [[String: Any]] ?? [] {
            guard let row = item["playlistPanelVideoRenderer"] as? [String: Any],
                  let videoID = row["videoId"] as? String,
                  !videoID.isEmpty,
                  seen.insert(videoID).inserted
            else { continue }
            let title = runsText(row["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }

            let byline = runsText(row["longBylineText"])
            let parts = byline
                .components(separatedBy: "•")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let artist = parts.first ?? "YouTube Music"
            let album = parts.dropFirst().first ?? "YouTube Music"
            let duration = parseClockDuration(runsText(row["lengthText"])) ?? 0
            let artwork = thumbnailURL(in: row["thumbnail"] as? [String: Any]).map(upscaleArtwork)

            tracks.append(
                OnlineTrack(
                    id: videoID,
                    provider: .youTube,
                    title: title,
                    artist: artist,
                    album: album,
                    duration: duration,
                    streamURLString: nil,
                    artworkURLString: artwork,
                    externalURLString: "\(watchBase)\(videoID)",
                    isPreview: false,
                    isExplicit: isExplicitBadge(in: row)
                )
            )
            if tracks.count >= limit { break }
        }
        return tracks
    }

    private static func automixRequest(in data: Data) -> (playlistID: String, params: String?)? {
        guard let root = jsonObject(from: data),
              let panel = firstValue(in: root, key: "playlistPanelRenderer") as? [String: Any]
        else { return nil }
        for item in panel["contents"] as? [[String: Any]] ?? [] {
            guard let preview = item["automixPreviewVideoRenderer"] as? [String: Any],
                  let endpoint = firstValue(in: preview, key: "watchPlaylistEndpoint") as? [String: Any],
                  let playlistID = endpoint["playlistId"] as? String,
                  !playlistID.isEmpty
            else { continue }
            return (playlistID, endpoint["params"] as? String)
        }
        return nil
    }

    // MARK: - Playback resolution

    /// Resolves a fresh, direct audio URL for a queue track. Called lazily so a
    /// cached download never pays the extraction cost twice.
    public static func streamURL(for track: Track, quality: StreamQualityPreference = .high) async throws -> URL {
        guard track.onlineProvider == .youTube else {
            throw StreamingError.notConfigured("That track is not a YouTube Music stream.")
        }
        guard let videoID = track.onlineID, !videoID.isEmpty else {
            throw StreamingError.notConfigured("This YouTube Music track has no video identifier.")
        }
        return try await streamURL(videoID: videoID, quality: quality)
    }

    public static func streamURL(videoID: String, quality: StreamQualityPreference = .high) async throws -> URL {
        try Task.checkCancellation()
        var credentials = await VisitorSession.shared.credentials()
        try Task.checkCancellation()
        var failureReason = "No direct audio formats were returned."
        var sawSABRCandidate = false
        for attempt in 0..<2 {
            try Task.checkCancellation()
            var sawStreamingDataWithoutURL = false
            // WEB is reserved for the SABR fallback below: it answers with
            // ciphered formats, never usable direct URLs.
            for client in [PlaybackClient.visionOS, .iOS, .android, .androidVR] {
                // Cancelling playback must stop the remaining client
                // attempts instead of treating cancellation as a failure
                // and continuing through the list.
                try Task.checkCancellation()
                do {
                    let response = try await playerResponse(
                        videoID: videoID,
                        client: client,
                        credentials: credentials
                    )
                    if let reason = playabilityFailure(in: response) {
                        failureReason = reason
                        continue
                    }
                    if let url = audioURL(from: response, quality: quality) {
                        return url
                    }
                    if response["streamingData"] != nil {
                        sawStreamingDataWithoutURL = true
                        sawSABRCandidate = true
                    }
                } catch {
                    failureReason = error.localizedDescription
                }
            }
            // Bot-gate answers (reload/sign-in/403) often mean the cached
            // visitor session went stale. Refresh it once and retry.
            if attempt == 0, isBotGateFailure(failureReason) {
                await VisitorSession.shared.invalidate()
                try Task.checkCancellation()
                credentials = await VisitorSession.shared.credentials()
                try Task.checkCancellation()
                continue
            }
            break
        }
        // SABR-only tracks carry no direct URL on any client. Assemble the
        // track through the SABR fallback (PoToken + segment download);
        // the result is a local temp file the player can stream from.
        if sawSABRCandidate {
            try Task.checkCancellation()
            do {
                return try await sabrFallbackURL(
                    videoID: videoID,
                    quality: quality,
                    credentials: credentials
                )
            } catch {
                failureReason = error.localizedDescription
            }
        }
        throw StreamingError.provider("YouTube Music could not start this track. \(failureReason)")
    }

    /// Internal for tests: bot-gate answers that justify one fresh-visitor retry.
    static func isBotGateFailure(_ message: String) -> Bool {
        let lowered = message.lowercased()
        return ["reload", "sign in", "login required", "bot", "403", "429"].contains {
            lowered.contains($0)
        }
    }

    /// The visionOS player still returns unsigned direct audio URLs. The web
    /// clients now answer with signature ciphers that need a JavaScript
    /// solver, the TV client is bot-gated, and the Android Music client is
    /// rejected, so iOS, Android, and Android VR are the fallbacks. Tracks
    /// that only offer SABR streams fall back to the WEB client plus a
    /// BotGuard PoToken (see PoTokenEngine) and the SABR downloader.
    private enum PlaybackClient: CaseIterable {
        case visionOS
        case iOS
        case android
        case androidVR
        case web

        var name: String {
            switch self {
            case .visionOS: return "VISIONOS"
            case .iOS: return "IOS"
            case .android: return "ANDROID"
            case .androidVR: return "ANDROID_VR"
            case .web: return "WEB"
            }
        }

        var version: String {
            switch self {
            case .visionOS: return "1.02"
            case .iOS: return "20.10.4"
            case .android: return "20.10.38"
            case .androidVR: return "1.65.10"
            case .web: return "2.20260817.01.00"
            }
        }

        var internalID: Int {
            switch self {
            case .visionOS: return 101
            case .iOS: return 5
            case .android: return 3
            case .androidVR: return 28
            case .web: return 1
            }
        }

        var userAgent: String {
            switch self {
            case .visionOS:
                return "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
            case .iOS:
                return "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
            case .android:
                return "com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip"
            case .androidVR:
                return "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; en_US; Quest 3) gzip"
            case .web:
                return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
            }
        }

        var context: [String: Any] {
            var client: [String: Any] = ["clientName": name, "clientVersion": version, "hl": "en", "gl": "US"]
            switch self {
            case .visionOS:
                client["deviceMake"] = "Apple"
                client["deviceModel"] = "RealityDevice17,1"
                client["osName"] = "visionOS"
                client["osVersion"] = "26.5.23O471"
            case .iOS:
                client["deviceMake"] = "Apple"
                client["deviceModel"] = "iPhone16,2"
                client["osName"] = "iPhone"
                client["osVersion"] = "18.3.2.22D82"
            case .android:
                client["androidSdkVersion"] = 30
            case .androidVR:
                client["deviceMake"] = "Oculus"
                client["deviceModel"] = "Quest 3"
                client["osName"] = "Android"
                client["osVersion"] = "12L"
                client["androidSdkVersion"] = 31
            case .web:
                client["platform"] = "DESKTOP"
                client["osName"] = "Macintosh"
                client["osVersion"] = "10.15.7"
            }
            return client
        }
    }

    /// Player requests from a cold cookie jar are bot-gated. One home-page
    /// fetch supplies the visitor id and the cookies that make the player
    /// answer, and the pair survives for half an hour.
    private actor VisitorSession {
        static let shared = VisitorSession()
        private var cached: (visitor: String, cookie: String, fetchedAt: Date)?
        private let lifetime: TimeInterval = 30 * 60

        func credentials() async -> (visitor: String, cookie: String) {
            if let cached, Date().timeIntervalSince(cached.fetchedAt) < lifetime {
                return (cached.visitor, cached.cookie)
            }
            let fresh = await YouTubeMusicProvider.fetchCredentials()
            // A failed bootstrap must not be cached for the full lifetime,
            // or a transient network error blocks streaming for 30 minutes.
            if !fresh.visitor.isEmpty || !fresh.cookie.isEmpty {
                cached = (fresh.visitor, fresh.cookie, Date())
            }
            return fresh
        }

        func invalidate() {
            cached = nil
        }
    }

    private static func fetchCredentials() async -> (visitor: String, cookie: String) {
        guard let url = URL(string: "https://www.youtube.com/") else { return ("", "") }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(PlaybackClient.visionOS.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let html = String(data: data, encoding: .utf8)
        else { return ("", "") }

        let visitor: String
        if let start = html.range(of: "\"visitorData\":\"")?.upperBound,
           let end = html[start...].firstIndex(of: "\"") {
            visitor = String(html[start..<end])
        } else {
            visitor = ""
        }
        // URLSession stores the home-page cookies; pass that snapshot
        // explicitly so the player request never depends on cookie policy.
        let cookies = HTTPCookieStorage.shared.cookies(for: url) ?? []
        let cookie = HTTPCookie.requestHeaderFields(with: cookies)["Cookie"] ?? ""
        return (visitor, cookie)
    }

    private static func playerResponse(
        videoID: String,
        client: PlaybackClient,
        credentials: (visitor: String, cookie: String)
    ) async throws -> [String: Any] {
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else {
            throw StreamingError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(String(client.internalID), forHTTPHeaderField: "X-Youtube-Client-Name")
        request.setValue(client.version, forHTTPHeaderField: "X-Youtube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/watch?v=\(videoID)", forHTTPHeaderField: "Referer")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        if !credentials.visitor.isEmpty {
            request.setValue(credentials.visitor, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        if !credentials.cookie.isEmpty {
            request.setValue(credentials.cookie, forHTTPHeaderField: "Cookie")
        }

        var contextClient = client.context
        if !credentials.visitor.isEmpty {
            contextClient["visitorData"] = credentials.visitor
        }
        let body: [String: Any] = [
            "context": ["client": contextClient],
            "videoId": videoID,
            "contentCheckOk": true,
            "racyCheckOk": true
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw StreamingError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw StreamingError.httpStatus(http.statusCode)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw StreamingError.decodingFailed
        }
        return json
    }

    private static func playabilityFailure(in response: [String: Any]) -> String? {
        guard let status = response["playabilityStatus"] as? [String: Any],
              let state = status["status"] as? String,
              state != "OK"
        else { return nil }
        let reason = (status["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return reason?.isEmpty == false ? reason : "Playback status \(state)."
    }

    /// Internal for tests: picks a direct audio URL AVPlayer can decode.
    /// WebM/Opus formats are skipped because AVPlayer cannot play them.
    static func audioURL(from response: [String: Any], quality: StreamQualityPreference) -> URL? {
        guard let streaming = response["streamingData"] as? [String: Any] else { return nil }
        let adaptive = streaming["adaptiveFormats"] as? [[String: Any]] ?? []
        let progressive = streaming["formats"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        var formats: [(url: URL, bitrate: Int)] = []
        for format in adaptive + progressive {
            guard let mime = format["mimeType"] as? String,
                  mime.hasPrefix("audio/mp4"),
                  let raw = format["url"] as? String,
                  !raw.isEmpty,
                  seen.insert(raw).inserted,
                  let url = URL(string: raw)
            else { continue }
            formats.append((url, format["bitrate"] as? Int ?? 0))
        }
        guard !formats.isEmpty else { return nil }
        let sorted = formats.sorted { $0.bitrate < $1.bitrate }
        switch quality {
        case .dataSaver:
            return sorted.first?.url
        case .balanced:
            return sorted.min { abs($0.bitrate - 96_000) < abs($1.bitrate - 96_000) }?.url
        case .high:
            return sorted.last?.url
        }
    }

    /// Last-resort SABR path for tracks with no direct audio URL: fetch the
    /// WEB response (streaming URL, ustreamer config, SABR formats), mint a
    /// PoToken bound to the video, download the segments, and return the
    /// assembled local file.
    private static func sabrFallbackURL(
        videoID: String,
        quality: StreamQualityPreference,
        credentials: (visitor: String, cookie: String)
    ) async throws -> URL {
        try Task.checkCancellation()
        let response = try await playerResponse(
            videoID: videoID,
            client: .web,
            credentials: credentials
        )
        if let reason = playabilityFailure(in: response) {
            throw StreamingError.provider(reason)
        }
        guard let fields = sabrFields(in: response, quality: quality) else {
            throw StreamingError.provider("YouTube Music could not start this track. This video only offers SABR/PoToken-protected streams, which could not be resolved.")
        }
        let (streamingURL, config, format) = fields
        return try await SabrDownloader.download(
            streamingURL: streamingURL,
            ustreamerConfig: config,
            format: format,
            videoID: videoID,
            clientVersion: PlaybackClient.web.version,
            tokenProvider: {
                await PoTokenEngine.shared.mintTokenData(videoID: videoID)
            },
            reload: {
                let fresh = await VisitorSession.shared.credentials()
                let reloaded = try await playerResponse(
                    videoID: videoID,
                    client: .web,
                    credentials: fresh
                )
                guard let reloadedFields = sabrFields(in: reloaded, quality: quality) else {
                    throw StreamingError.provider("SABR reload did not return a streaming URL.")
                }
                return (reloadedFields.streamingURL, reloadedFields.config)
            }
        )
    }

    private static func sabrFields(
        in response: [String: Any],
        quality: StreamQualityPreference
    ) -> (streamingURL: URL, config: String, format: SabrFormat)? {
        guard let streaming = response["streamingData"] as? [String: Any],
              let rawURL = streaming["serverAbrStreamingUrl"] as? String,
              !rawURL.isEmpty,
              let streamingURL = URL(string: rawURL),
              let format = sabrAudioFormat(in: response, quality: quality)
        else { return nil }
        var config = ""
        if let playerConfig = response["playerConfig"] as? [String: Any],
           let common = playerConfig["mediaCommonConfig"] as? [String: Any],
           let requestConfig = common["mediaUstreamerRequestConfig"] as? [String: Any],
           let ustreamer = requestConfig["videoPlaybackUstreamerConfig"] as? String {
            config = ustreamer
        }
        return (streamingURL, config, format)
    }

    private static func sabrAudioFormat(
        in response: [String: Any],
        quality: StreamQualityPreference
    ) -> SabrFormat? {
        guard let streaming = response["streamingData"] as? [String: Any] else { return nil }
        let adaptive = streaming["adaptiveFormats"] as? [[String: Any]] ?? []
        var candidates: [(bitrate: Int, format: SabrFormat)] = []
        for raw in adaptive {
            guard let mime = raw["mimeType"] as? String,
                  mime.hasPrefix("audio/mp4"),
                  let itag = (raw["itag"] as? NSNumber)?.intValue
            else { continue }
            let lastModified: UInt64
            if let string = raw["lastModified"] as? String {
                lastModified = UInt64(string) ?? 0
            } else if let number = raw["lastModified"] as? NSNumber {
                lastModified = number.uint64Value
            } else {
                lastModified = 0
            }
            func boolValue(_ key: String) -> Bool {
                (raw[key] as? NSNumber)?.boolValue ?? false
            }
            let audioTrack = raw["audioTrack"] as? [String: Any]
            let format = SabrFormat(
                itag: itag,
                lastModified: lastModified,
                xtags: raw["xtags"] as? String,
                audioSampleRate: (raw["audioSampleRate"] as? NSNumber)?.intValue,
                audioChannels: (raw["audioChannels"] as? NSNumber)?.intValue,
                isDrc: boolValue("isDrc"),
                hasVoiceBoost: boolValue("hasVb"),
                audioTrackID: audioTrack?["id"] as? String,
                codecEnum: 1
            )
            candidates.append(((raw["bitrate"] as? NSNumber)?.intValue ?? 0, format))
        }
        let nonDrc = candidates.filter { !$0.format.isDrc }
        let pool = nonDrc.isEmpty ? candidates : nonDrc
        guard !pool.isEmpty else { return nil }
        let sorted = pool.sorted { $0.bitrate < $1.bitrate }
        switch quality {
        case .dataSaver:
            return sorted.first?.format
        case .balanced:
            return sorted.min { abs($0.bitrate - 96_000) < abs($1.bitrate - 96_000) }?.format
        case .high:
            return sorted.last?.format
        }
    }
}
