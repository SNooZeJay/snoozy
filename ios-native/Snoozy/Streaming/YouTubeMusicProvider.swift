import Foundation
import YouTubeKit

/// Keyless YouTube Music search through the public `WEB_REMIX` InnerTube
/// endpoint, with audio resolved on demand by YouTubeKit. No account, no API
/// key, no OAuth. Search returns metadata only; `streamURL(for:)` is called the
/// moment a track starts, because YouTube stream URLs expire.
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
        let metadata = parseSubtitle(subtitle)

        let thumbnailRenderer = (row["thumbnail"] as? [String: Any])?["musicThumbnailRenderer"] as? [String: Any]
        let thumbnails = (thumbnailRenderer?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let artworkRaw = thumbnails?.last?["url"] as? String
        let artwork = artworkRaw.map(upscaleArtwork)

        let badges = row["badges"] as? [[String: Any]] ?? []
        let explicit = badges.contains { badge in
            let inline = badge["musicInlineBadgeRenderer"] as? [String: Any]
            let icon = inline?["icon"] as? [String: Any]
            return icon?["iconType"] as? String == "MUSIC_EXPLICIT_BADGE"
        }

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
            isExplicit: explicit
        )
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

    // MARK: - Playback resolution

    /// Resolves a fresh, direct audio URL for a queue track. Called lazily so a
    /// cached download never pays the extraction cost twice.
    public static func streamURL(for track: Track) async throws -> URL {
        guard track.onlineProvider == .youTube else {
            throw StreamingError.notConfigured("That track is not a YouTube Music stream.")
        }
        guard let videoID = track.onlineID, !videoID.isEmpty else {
            throw StreamingError.notConfigured("This YouTube Music track has no video identifier.")
        }
        return try await streamURL(videoID: videoID)
    }

    public static func streamURL(videoID: String) async throws -> URL {
        let video = YouTube(videoID: videoID)
        let streams = try await video.streams
        let audio = streams.filterAudioOnly()
        let preferred = audio
            .filter { $0.fileExtension == .m4a }
            .highestAudioBitrateStream()
            ?? audio.highestAudioBitrateStream()

        guard let stream = preferred else {
            throw StreamingError.unsupportedContent
        }
        // Videos with preroll ads only serve the stream after a short wait;
        // downloading earlier returns HTTP 403 (YouTubeKit README example 1).
        try await stream.waitUntilAvailable()
        return stream.url
    }
}
