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
           let record = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           !durationMismatch(record, track: track),
           let parsed = parse(record) {
            return parsed
        }

        let search = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist)
        ]
        guard let data = await fetch(path: "api/search", query: search),
              let results = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let best = bestMatch(in: results, for: track)
        else { return nil }
        return parse(best)
    }

    /// Picks the strongest search candidate for this exact track version:
    /// normalized title and artist must match, a known duration must be
    /// within five seconds (live/remix lengths are rejected), and synced
    /// lyrics win ties. Returns nil instead of guessing across versions.
    static func bestMatch(in results: [[String: Any]], for track: Track) -> [String: Any]? {
        let wantedTitle = normalized(track.title)
        let wantedArtist = normalized(track.artist)
        guard !wantedTitle.isEmpty else { return nil }

        var bestScore = -1
        var bestRecord: [String: Any]?
        for record in results {
            guard parse(record) != nil else { continue }
            let name = normalized(record["trackName"] as? String ?? "")
            guard !name.isEmpty, name == wantedTitle || name.contains(wantedTitle) || wantedTitle.contains(name)
            else { continue }

            let artist = normalized(record["artistName"] as? String ?? "")
            var score = 10
            if artist == wantedArtist {
                score += 10
            } else if artist.isEmpty || wantedArtist.isEmpty {
                score += 0
            } else if artist.contains(wantedArtist) || wantedArtist.contains(artist) {
                score += 6
            } else {
                continue
            }

            if track.duration > 0, let duration = numericDuration(record) {
                let diff = abs(duration - track.duration)
                if diff <= 2 {
                    score += 10
                } else if diff <= 5 {
                    score += 5
                } else {
                    continue
                }
            }

            if let synced = record["syncedLyrics"] as? String, !synced.isEmpty {
                score += 3
            }

            if score > bestScore {
                bestScore = score
                bestRecord = record
            }
        }
        return bestRecord
    }

    /// True when the record's known duration cannot be this track version.
    private static func durationMismatch(_ record: [String: Any], track: Track) -> Bool {
        guard track.duration > 0, let duration = numericDuration(record) else { return false }
        return abs(duration - track.duration) > 5
    }

    private static func numericDuration(_ record: [String: Any]) -> Double? {
        if let number = record["duration"] as? NSNumber {
            return number.doubleValue
        }
        if let string = record["duration"] as? String {
            return Double(string)
        }
        return nil
    }

    /// Lowercases, drops bracketed/parenthesized qualifiers and featured
    /// artist tails, and strips punctuation so "Song (feat. X)" records
    /// still match the plain track title.
    static func normalized(_ raw: String) -> String {
        var text = raw.lowercased()
        text = text.replacingOccurrences(
            of: #"\([^)]*\)|\[[^\]]*\]"#,
            with: " ",
            options: .regularExpression
        )
        for marker in [" feat.", " ft.", " featuring "] {
            if let range = text.range(of: marker) {
                text = String(text[..<range.lowerBound])
                break
            }
        }
        let allowed = CharacterSet.alphanumerics.union(.whitespaces)
        text = text.components(separatedBy: allowed.inverted).joined(separator: " ")
        return text.split(separator: " ").joined(separator: " ")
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
