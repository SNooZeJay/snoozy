import Foundation

/// Audius is the free tier: full tracks, no account, no ads, no API key.
/// Search responses include a signed CDN URL; that URL is cached by `StreamCache`
/// before playback, so the rest of the player sees a normal local file.
public enum AudiusProvider {
    public static let apiBase = "https://api.audius.co/v1"
    public static let appName = "Snoozy"

    public static func search(query: String, limit: Int = 25) async throws -> [OnlineTrack] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let url = try StreamingHTTP.url(
            "\(apiBase)/tracks/search",
            query: [
                URLQueryItem(name: "query", value: trimmed),
                URLQueryItem(name: "app_name", value: appName),
                URLQueryItem(name: "limit", value: "\(max(1, min(limit, 50)))")
            ]
        )
        let data: Data = try await rawGet(url)
        return try tracks(from: data)
    }

    public static func trending(limit: Int = 25) async throws -> [OnlineTrack] {
        let url = try StreamingHTTP.url(
            "\(apiBase)/tracks/trending",
            query: [
                URLQueryItem(name: "app_name", value: appName),
                URLQueryItem(name: "limit", value: "\(max(1, min(limit, 50)))"),
                URLQueryItem(name: "time", value: "week")
            ]
        )
        let data: Data = try await rawGet(url)
        return try tracks(from: data)
    }

    static func tracks(from data: Data) throws -> [OnlineTrack] {
        let response: AudiusResponse
        do {
            response = try JSONDecoder().decode(AudiusResponse.self, from: data)
        } catch {
            throw StreamingError.decodingFailed
        }

        return response.data.compactMap { item in
            guard item.isStreamable != false,
                  item.isDelete != true,
                  item.isAvailable != false,
                  let stream = item.stream?.url,
                  stream.hasPrefix("https://")
            else { return nil }

            let artwork = item.artwork?.size1000 ?? item.artwork?.size480 ?? item.artwork?.size150
            let artist = item.user?.name ?? item.user?.handle ?? "Audius Artist"
            let duration = item.duration.map(Double.init) ?? 0
            let external: String? = {
                guard let permalink = item.permalink else { return nil }
                return "https://audius.co\(permalink)"
            }()

            return OnlineTrack(
                id: item.id,
                provider: .audius,
                title: item.title,
                artist: artist,
                album: item.genre?.isEmpty == false ? item.genre! : "Audius",
                duration: duration,
                streamURLString: stream,
                artworkURLString: artwork,
                externalURLString: external,
                isPreview: false
            )
        }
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

    // MARK: - Wire types

    private struct AudiusResponse: Decodable {
        let data: [AudiusTrack]
    }

    private struct AudiusTrack: Decodable {
        let id: String
        let title: String
        let duration: Int?
        let genre: String?
        let permalink: String?
        let isStreamable: Bool?
        let isDelete: Bool?
        let isAvailable: Bool?
        let artwork: AudiusArtwork?
        let stream: AudiusStream?
        let user: AudiusUser?

        enum CodingKeys: String, CodingKey {
            case id, title, duration, genre, permalink, artwork, stream, user
            case isStreamable = "is_streamable"
            case isDelete = "is_delete"
            case isAvailable = "is_available"
        }
    }

    private struct AudiusArtwork: Decodable {
        let size150: String?
        let size480: String?
        let size1000: String?

        enum CodingKeys: String, CodingKey {
            case size150 = "150x150"
            case size480 = "480x480"
            case size1000 = "1000x1000"
        }
    }

    private struct AudiusStream: Decodable {
        let url: String?
    }

    private struct AudiusUser: Decodable {
        let name: String?
        let handle: String?
    }
}
