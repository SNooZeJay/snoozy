import Foundation

/// One word inside an enhanced-LRC line, with its own playback timestamp.
/// Only populated when the source carries `<mm:ss.xx>` word tags; line-level
/// sources leave this empty and no timing is fabricated.
public struct LyricWord: Equatable, Sendable {
    public let timeSeconds: Double
    public let text: String

    public init(timeSeconds: Double, text: String) {
        self.timeSeconds = timeSeconds
        self.text = text
    }
}

public struct LyricLine: Identifiable, Equatable, Sendable {
    public let id: Int
    public let timeSeconds: Double?
    public let text: String
    public let words: [LyricWord]

    public init(id: Int, timeSeconds: Double?, text: String, words: [LyricWord] = []) {
        self.id = id
        self.timeSeconds = timeSeconds
        self.text = text
        self.words = words
    }
}

public struct ParsedLyrics: Equatable, Sendable {
    public let lines: [LyricLine]
    public let isSynced: Bool
    public let sourceLabel: String

    public init(lines: [LyricLine], isSynced: Bool, sourceLabel: String) {
        self.lines = lines
        self.isSynced = isSynced
        self.sourceLabel = sourceLabel
    }
}

public enum LyricsEngine {
    private static let timestampPattern = try! NSRegularExpression(
        pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#
    )
    private static let wordTagPattern = try! NSRegularExpression(
        pattern: #"<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>"#
    )
    private static let offsetPattern = try! NSRegularExpression(
        pattern: #"\[offset:\s*([+-]?\d+)\s*\]"#
    )

    public static func parseLrc(_ raw: String, sourceLabel: String = "LRC") -> ParsedLyrics {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let offsetSeconds = declaredOffsetSeconds(in: normalized)
        var timedEntries: [(Double, String, [LyricWord])] = []
        var plainLines: [String] = []

        for rawLine in normalized.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if isMetadataHeader(trimmed) { continue }

            let nsLine = trimmed as NSString
            let matches = timestampPattern.matches(
                in: trimmed,
                range: NSRange(location: 0, length: nsLine.length)
            )
            if matches.isEmpty {
                plainLines.append(trimmed)
                continue
            }

            let lastMatchEnd = matches.last!.range.location + matches.last!.range.length
            let rawText = nsLine.substring(from: lastMatchEnd)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let parsed = parseWordTags(in: rawText, offsetSeconds: offsetSeconds)
            let lyricText = parsed.text.isEmpty ? "•••" : parsed.text

            for match in matches {
                let totalSeconds = timestampSeconds(in: nsLine, match: match) + offsetSeconds
                timedEntries.append((max(0.0, totalSeconds), lyricText, parsed.words))
            }
        }

        if !timedEntries.isEmpty {
            timedEntries.sort { $0.0 < $1.0 }
            let lines = timedEntries.enumerated().map { idx, entry in
                LyricLine(id: idx, timeSeconds: entry.0, text: entry.1, words: entry.2)
            }
            return ParsedLyrics(lines: lines, isSynced: true, sourceLabel: sourceLabel)
        }

        let unsynced = plainLines.enumerated().map { idx, text in
            LyricLine(id: idx, timeSeconds: nil, text: text)
        }
        return ParsedLyrics(lines: unsynced, isSynced: false, sourceLabel: sourceLabel)
    }

    /// `[offset:+250]` header in milliseconds, applied to every timestamp.
    private static func declaredOffsetSeconds(in raw: String) -> Double {
        let nsRaw = raw as NSString
        guard let match = offsetPattern.firstMatch(
            in: raw,
            range: NSRange(location: 0, length: nsRaw.length)
        ) else { return 0 }
        let value = nsRaw.substring(with: match.range(at: 1))
        return (Double(value) ?? 0) / 1000.0
    }

    private static func timestampSeconds(in nsLine: NSString, match: NSTextCheckingResult) -> Double {
        let minutes = Double(nsLine.substring(with: match.range(at: 1))) ?? 0
        let seconds = Double(nsLine.substring(with: match.range(at: 2))) ?? 0
        let fracRange = match.range(at: 3)
        let fracStr = fracRange.location != NSNotFound
            ? nsLine.substring(with: fracRange)
            : "0"
        let fraction: Double
        switch fracStr.count {
        case 1: fraction = (Double(fracStr) ?? 0) / 10.0
        case 2: fraction = (Double(fracStr) ?? 0) / 100.0
        default: fraction = (Double(fracStr) ?? 0) / 1000.0
        }
        return minutes * 60.0 + seconds + fraction
    }

    /// Splits enhanced-LRC word tags out of a line. Returns the plain text
    /// (tags removed, words joined by single spaces) plus per-word timings.
    private static func parseWordTags(
        in rawText: String,
        offsetSeconds: Double
    ) -> (text: String, words: [LyricWord]) {
        let nsText = rawText as NSString
        let matches = wordTagPattern.matches(
            in: rawText,
            range: NSRange(location: 0, length: nsText.length)
        )
        guard !matches.isEmpty else {
            return (rawText, [])
        }

        var words: [LyricWord] = []
        for (index, match) in matches.enumerated() {
            let tagEnd = match.range.location + match.range.length
            let segmentEnd = index + 1 < matches.count
                ? matches[index + 1].range.location
                : nsText.length
            let word = nsText.substring(with: NSRange(location: tagEnd, length: segmentEnd - tagEnd))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty else { continue }
            let start = timestampSeconds(in: nsText, match: match) + offsetSeconds
            words.append(LyricWord(timeSeconds: max(0.0, start), text: word))
        }
        guard !words.isEmpty else {
            return (rawText, [])
        }
        return (words.map(\.text).joined(separator: " "), words)
    }

    public static func activeLineIndex(
        lyrics: ParsedLyrics,
        positionSeconds: Double,
        offsetSeconds: Double = 0.0
    ) -> Int? {
        guard lyrics.isSynced, !lyrics.lines.isEmpty else { return nil }
        let effectiveTime = max(0.0, positionSeconds - offsetSeconds) + 0.08
        // Lines are sorted by time; binary-search the last line that has
        // started so lookup stays cheap on every playback tick.
        var low = 0
        var high = lyrics.lines.count
        while low < high {
            let mid = (low + high) / 2
            if let lineTime = lyrics.lines[mid].timeSeconds, lineTime <= effectiveTime {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let candidate = low - 1
        guard candidate >= 0, lyrics.lines[candidate].timeSeconds != nil else { return nil }
        return candidate
    }

    /// Index of the word being sung at `positionSeconds` (already adjusted
    /// for any user offset). Nil before the first word or without timings.
    public static func activeWordIndex(words: [LyricWord], positionSeconds: Double) -> Int? {
        guard !words.isEmpty else { return nil }
        var current: Int? = nil
        for (idx, word) in words.enumerated() {
            if positionSeconds >= word.timeSeconds {
                current = idx
            } else {
                break
            }
        }
        return current
    }

    private static func isMetadataHeader(_ line: String) -> Bool {
        let lower = line.lowercased()
        let prefixes = ["[ar:", "[ti:", "[al:", "[by:", "[offset:", "[length:", "[re:", "[ve:"]
        return prefixes.contains { lower.hasPrefix($0) }
    }
}
