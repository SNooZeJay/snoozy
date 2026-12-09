import Foundation

/// Apple's public iTunes Search API needs no key. It returns 30-second previews
/// and a canonical Apple Music link; full playback stays in Apple Music.
public enum ApplePreviewProvider {
    public static let searchBase = "https://itunes.apple.com/search"

    public static func search(query: String, limit: Int = 25, country: String = "US") async throws -> [OnlineTrack] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let url = try StreamingHTTP.url(
            searchBase,
            query: [
                URLQueryItem(name: "term", value: trimmed),
                URLQueryItem(name: "media", value: "music"),
                URLQueryItem(name: "entity", value: "song"),
                URLQueryItem(name: "limit", value: "\(max(1, min(limit, 50)))"),
                URLQueryItem(name: "country", value: country)
            ]
        )
        let data: Data = try await rawGet(url)
        return try tracks(from: data)
    }

    static func tracks(from data: Data) throws -> [OnlineTrack] {
        let response: AppleResponse
        do {
            response = try JSONDecoder().decode(AppleResponse.self, from: data)
        } catch {
            throw StreamingError.decodingFailed
        }

        return response.results.compactMap { item in
            guard let preview = item.previewUrl,
                  preview.hasPrefix("https://"),
                  let trackID = item.trackId,
                  let title = item.trackName,
                  let artist = item.artistName
            else { return nil }

            let duration = item.trackTimeMillis.map { Double($0) / 1000.0 } ?? 30.0
            let artwork = item.artworkUrl100.map(upscaleArtworkURL)

            return OnlineTrack(
                id: "\(trackID)",
                provider: .applePreview,
                title: title,
                artist: artist,
                album: item.collectionName ?? "Apple Music",
                duration: min(duration, 30.0),
                streamURLString: preview,
                artworkURLString: artwork,
                externalURLString: item.trackViewUrl,
                isPreview: true
            )
        }
    }

    /// iTunes serves `.../100x100bb.jpg`; the same asset exists at 1000x1000.
    static func upscaleArtworkURL(_ raw: String) -> String {
        raw.replacingOccurrences(of: "100x100bb", with: "1000x1000bb")
    }

    private static func rawGet(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue("Snoozy/3.5 (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw StreamingError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw StreamingError.httpStatus(http.statusCode)
        }
        return data
    }

    private struct AppleResponse: Decodable {
        let results: [AppleTrack]
    }

    private struct AppleTrack: Decodable {
        let trackId: Int?
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let trackTimeMillis: Int?
        let previewUrl: String?
        let artworkUrl100: String?
        let trackViewUrl: String?
    }
}
