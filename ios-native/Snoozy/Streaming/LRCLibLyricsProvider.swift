import Foundation

/// External lyrics fallback for tracks whose provider has no timed lyrics.
/// LRCLIB is a free, keyless catalog of community LRC files.
public enum LRCLibLyricsProvider {
    public static func lyrics(for track: Track) async -> ParsedLyrics? {
        let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !artist.isEmpty else { return nil }

        var exact: [URLQueryItem] = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist)
        ]
        let album = track.album.trimmingCharacters(in: .whitespacesAndNewlines)
        if !album.isEmpty, album != "YouTube Music" {
            exact.append(URLQueryItem(name: "album_name", value: album))
        }
        if track.duration > 0 {
            exact.append(URLQueryItem(name: "duration", value: String(Int(track.duration.rounded()))))
        }
        if let data = await fetch(path: "api/get", query: exact),
           let parsed = parse(data) {
            return parsed
        }

        let search = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist)
        ]
        guard let data = await fetch(path: "api/search", query: search),
              let results = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return nil }
        for result in results {
            if let parsed = parse(result) {
                return parsed
            }
        }
        return nil
    }

    /// Internal for tests: turns one LRCLIB record into parsed lyrics.
    static func parse(_ object: [String: Any]) -> ParsedLyrics? {
        if let synced = object["syncedLyrics"] as? String, !synced.isEmpty {
            let parsed = LyricsEngine.parseLrc(synced, sourceLabel: "LRCLIB")
            if !parsed.lines.isEmpty { return parsed }
        }
        guard let plain = object["plainLyrics"] as? String, !plain.isEmpty else { return nil }
        let lines = plain
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .enumerated()
            .map { LyricLine(id: $0.offset, timeSeconds: nil, text: $0.element) }
        guard !lines.isEmpty else { return nil }
        return ParsedLyrics(lines: lines, isSynced: false, sourceLabel: "LRCLIB")
    }

    private static func parse(_ data: Data) -> ParsedLyrics? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return parse(object)
    }

    private static func fetch(path: String, query: [URLQueryItem]) async -> Data? {
        var components = URLComponents(string: "https://lrclib.net/\(path)")
        components?.queryItems = query
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("Snoozy/3.5 (iOS)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode)
        else { return nil }
        return data
    }
}
