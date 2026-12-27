import CryptoKit
import Foundation

/// Disk cache for remote audio. Playback still goes through `AVAudioFile`, so a
/// remote track is downloaded once and then behaves exactly like a local file:
/// EQ, crossfade, speed, meters, and progress all keep working.
public final class StreamCache: @unchecked Sendable {
    public static let defaultMaxBytes: Int64 = 512 * 1024 * 1024
    private static let maxSingleFileBytes: Int64 = 256 * 1024 * 1024

    private let directory: URL
    private let session: URLSession
    private let fileManager: FileManager
    private let lock = NSLock()
    private var inFlight: [String: Task<URL, Error>] = [:]
    private var limitBytes: Int64
    private var pinnedKeys: Set<String> = []

    public init(
        directory: URL,
        session: URLSession = .shared,
        fileManager: FileManager = .default,
        maxBytes: Int64 = StreamCache.defaultMaxBytes
    ) {
        self.directory = directory
        self.session = session
        self.fileManager = fileManager
        self.limitBytes = max(64 * 1024 * 1024, maxBytes)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public var maxCacheBytes: Int64 {
        get {
            lock.lock()
            defer { lock.unlock() }
            return limitBytes
        }
        set {
            lock.lock()
            limitBytes = max(64 * 1024 * 1024, newValue)
            let limit = limitBytes
            lock.unlock()
            prune(to: limit, keeping: nil)
        }
    }

    /// Cache keys (file base names without extension) that pruning must never
    /// delete: files the user explicitly downloaded for offline playback.
    /// Replaced wholesale; pinned files may push the total over the limit.
    public var pinnedCacheKeys: Set<String> {
        get {
            lock.lock()
            defer { lock.unlock() }
            return pinnedKeys
        }
        set {
            lock.lock()
            pinnedKeys = newValue
            lock.unlock()
        }
    }

    /// Deterministic cache key for a direct media URL. The query string is part
    /// of the key because signed CDN URLs live there.
    public static func cacheKey(for remoteURL: URL) -> String {
        digest("url:\(remoteURL.absoluteString)")
    }

    /// Stable key for providers whose stream URL rotates every few hours.
    /// YouTube Music downloads are stored under `youTube:<videoID>` so a fresh
    /// URL still finds the file that was already downloaded.
    public static func cacheKey(forIdentifier identifier: String) -> String {
        digest("id:\(identifier)")
    }

    private static func digest(_ value: String) -> String {
        let hash = SHA256.hash(data: Data(value.utf8))
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    /// Synchronous lookup used by the playback layer on the main actor. Pass an
    /// identifier for rotating URLs; pass the URL for one-shot CDN links. A hit
    /// means the track can start immediately with no buffering state.
    public func cachedFileURL(for remoteURL: URL?, identifier: String? = nil) -> URL? {
        let key: String
        if let identifier, !identifier.isEmpty {
            key = Self.cacheKey(forIdentifier: identifier)
        } else if let remoteURL {
            key = Self.cacheKey(for: remoteURL)
        } else {
            return nil
        }
        return cachedFileURL(cacheKey: key)
    }

    private func cachedFileURL(cacheKey key: String) -> URL? {
        let entries: [URL]
        do {
            entries = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        } catch {
            return nil
        }
        guard let match = entries.first(where: { $0.lastPathComponent.hasPrefix("\(key).") }) else {
            return nil
        }
        return fileManager.fileExists(atPath: match.path) ? match : nil
    }

    /// Downloads once per identity, deduplicating concurrent callers. When an
    /// identifier is supplied it wins over the URL, so expiring links still hit
    /// the cache.
    public func localFile(for remoteURL: URL, identifier: String? = nil) async throws -> URL {
        guard remoteURL.scheme?.lowercased() == "https" else {
            throw StreamingError.invalidURL
        }

        let key: String
        if let identifier, !identifier.isEmpty {
            key = Self.cacheKey(forIdentifier: identifier)
        } else {
            key = Self.cacheKey(for: remoteURL)
        }

        if let cached = cachedFileURL(cacheKey: key) {
            return cached
        }
        let task: Task<URL, Error> = {
            lock.lock()
            if let existing = inFlight[key] {
                lock.unlock()
                return existing
            }
            let created = Task<URL, Error> { [weak self] in
                guard let self else { throw StreamingError.cacheMiss }
                return try await self.download(remoteURL, key: key)
            }
            inFlight[key] = created
            lock.unlock()
            return created
        }()

        defer {
            finishInFlight(key)
        }
        return try await task.value
    }

    /// NSLock is unavailable from async contexts, so the cleanup lives in a
    /// synchronous helper.
    private func finishInFlight(_ key: String) {
        lock.lock()
        inFlight.removeValue(forKey: key)
        lock.unlock()
    }

    /// Deletes the cached file for a provider identifier, if present.
    public func removeDownload(identifier: String) {
        guard let url = cachedFileURL(cacheKey: Self.cacheKey(forIdentifier: identifier)) else { return }
        try? fileManager.removeItem(at: url)
    }

    public func totalSizeBytes() -> Int64 {
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        return entries.reduce(into: Int64(0)) { total, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(size)
        }
    }

    public func clear() throws {
        lock.lock()
        let running = inFlight
        inFlight.removeAll()
        lock.unlock()

        for (_, task) in running {
            task.cancel()
        }

        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }
        for entry in entries {
            try? fileManager.removeItem(at: entry)
        }
    }

    // MARK: - Download

    private func download(_ remoteURL: URL, key: String) async throws -> URL {
        // SABR resolution returns a local assembled file; copy it in
        // instead of asking URLSession to download a file URL.
        if remoteURL.isFileURL {
            let ext = Self.sniffedExtension(of: remoteURL)
                ?? (remoteURL.pathExtension.isEmpty ? "m4a" : remoteURL.pathExtension)
            let destination = directory.appendingPathComponent("\(key).\(ext)")
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: remoteURL, to: destination)
            prune(to: maxCacheBytes, keeping: destination)
            return destination
        }
        var request = URLRequest(url: remoteURL)
        request.timeoutInterval = 120
        request.setValue("Snoozy/3.5 (iOS)", forHTTPHeaderField: "User-Agent")

        let (tempURL, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw StreamingError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw StreamingError.httpStatus(http.statusCode)
        }

        let expected = http.expectedContentLength
        if expected > Self.maxSingleFileBytes {
            throw StreamingError.downloadTooLarge
        }

        let mime = http.mimeType?.lowercased() ?? ""
        if mime.contains("text/") || mime.contains("html") || mime.contains("json") {
            throw StreamingError.unsupportedContent
        }

        var ext = Self.fileExtension(mimeType: mime, fallbackURL: remoteURL.pathExtension)
        if ext == "audio" {
            ext = Self.sniffedExtension(of: tempURL) ?? ext
        }
        let destination = directory.appendingPathComponent("\(key).\(ext)")

        let size = (try? tempURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0 else {
            throw StreamingError.unsupportedContent
        }
        guard Int64(size) <= Self.maxSingleFileBytes else {
            throw StreamingError.downloadTooLarge
        }

        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        do {
            try fileManager.moveItem(at: tempURL, to: destination)
        } catch {
            // The temporary download can disappear under a cancelled session.
            throw StreamingError.cacheMiss
        }

        let limit = maxCacheBytes
        prune(to: limit, keeping: destination)
        return destination
    }

    private func prune(to limit: Int64, keeping keepURL: URL?) {
        lock.lock()
        let pinned = pinnedKeys
        lock.unlock()

        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        // Pinned files and the just-downloaded keepURL are never candidates,
        // but their bytes still count toward the total, so the plan below
        // deletes only unpinned files and stops when none remain.
        var urlsByKey: [String: [URL]] = [:]
        var rows: [StreamCachePrune.Entry] = []
        for url in entries {
            guard let values = try? url.resourceValues(
                forKeys: [.fileSizeKey, .contentModificationDateKey]
            ) else { continue }
            let key = url.deletingPathExtension().lastPathComponent
            urlsByKey[key, default: []].append(url)
            rows.append(
                StreamCachePrune.Entry(
                    key: key,
                    size: Int64(values.fileSize ?? 0),
                    modified: values.contentModificationDate ?? .distantPast
                )
            )
        }

        let doomed = StreamCachePrune.keysToDelete(
            entries: rows,
            limit: limit,
            keeping: keepURL?.deletingPathExtension().lastPathComponent,
            pinned: pinned
        )
        for key in doomed {
            for url in urlsByKey[key] ?? [] {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    /// Container sniff for downloads that arrive without a usable MIME type
    /// or URL extension (remote-extracted streams), so the cached file gets
    /// an extension the audio engine recognizes.
    private static func sniffedExtension(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 12), header.count >= 12 else { return nil }

        let box = String(bytes: header[4..<8], encoding: .ascii)
        if box == "ftyp" { return "m4a" }
        if header.starts(with: [0x4F, 0x67, 0x67, 0x53]) { return "ogg" }
        if header.starts(with: [0x52, 0x49, 0x46, 0x46]) { return "wav" }
        return nil
    }

    private static func fileExtension(mimeType: String, fallbackURL: String) -> String {
        switch mimeType {
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/mp4", "video/mp4", "audio/x-m4a", "audio/aac": return "m4a"
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/wav", "audio/x-wav", "audio/wave": return "wav"
        case "audio/ogg", "application/ogg": return "ogg"
        default:
            let ext = fallbackURL.lowercased()
            let known: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "caf", "ogg"]
            return known.contains(ext) ? ext : "audio"
        }
    }
}

/// Pure pruning rule, separated from the file system so the ordering and the
/// pin guarantee can be tested without writing hundreds of megabytes.
enum StreamCachePrune {
    struct Entry: Equatable {
        let key: String
        let size: Int64
        let modified: Date
    }

    /// Oldest first, never the pinned keys, never the file just written.
    static func keysToDelete(
        entries: [Entry],
        limit: Int64,
        keeping: String?,
        pinned: Set<String>
    ) -> [String] {
        let total = entries.reduce(Int64(0)) { $0 + $1.size }
        guard total > limit else { return [] }

        let candidates = entries
            .filter { $0.key != keeping && !pinned.contains($0.key) }
            .sorted { $0.modified < $1.modified }

        var running = total
        var doomed: [String] = []
        for candidate in candidates {
            guard running > limit else { break }
            running -= candidate.size
            doomed.append(candidate.key)
        }
        return doomed
    }
}
