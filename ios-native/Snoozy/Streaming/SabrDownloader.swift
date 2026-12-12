import Foundation

/// Minimal audio-only SABR client: builds VideoPlaybackAbrRequests,
/// parses the UMP response stream, and assembles the format's init
/// segment plus media segments, in order, into one fragmented MP4 file
/// AVPlayer can play. Used only when a track offers no direct audio URL.
struct SabrFormat {
    var itag: Int
    var lastModified: UInt64
    var xtags: String?
    var audioSampleRate: Int?
    var audioChannels: Int?
    var isDrc: Bool
    var hasVoiceBoost: Bool
    var audioTrackID: String?
    var codecEnum: UInt64
}

enum SabrDownloadError: LocalizedError {
    case httpStatus(Int)
    case invalidResponse(String)
    case stalled
    case protectionRejected

    var errorDescription: String? {
        switch self {
        case .httpStatus(let code):
            return "SABR request failed with HTTP \(code)."
        case .invalidResponse(let message):
            return message
        case .stalled:
            return "SABR streaming stalled."
        case .protectionRejected:
            return "YouTube rejected the PoToken for this stream."
        }
    }
}

enum SabrProto {
    static func varint(_ value: UInt64) -> Data {
        var remaining = value
        var out = Data()
        repeat {
            var byte = UInt8(remaining & 0x7F)
            remaining >>= 7
            if remaining > 0 { byte |= 0x80 }
            out.append(byte)
        } while remaining > 0
        return out
    }

    static func key(field: Int, wire: Int) -> Data {
        varint(UInt64(field << 3 | wire))
    }

    static func varintField(_ field: Int, _ value: UInt64) -> Data {
        key(field: field, wire: 0) + varint(value)
    }

    static func bytesField(_ field: Int, _ data: Data) -> Data {
        key(field: field, wire: 2) + varint(UInt64(data.count)) + data
    }

    static func stringField(_ field: Int, _ value: String) -> Data {
        bytesField(field, Data(value.utf8))
    }
}

enum SabrProtoReader {
    enum Value {
        case varint(UInt64)
        case bytes(Data)
    }

    static func parse(_ data: Data) -> [(field: Int, value: Value)] {
        let bytes = [UInt8](data)
        var result: [(Int, Value)] = []
        var pos = 0
        func readVarint() -> UInt64? {
            var value: UInt64 = 0
            var shift: UInt64 = 0
            while pos < bytes.count {
                let byte = bytes[pos]
                pos += 1
                value |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return value }
                shift += 7
                if shift >= 64 { return nil }
            }
            return nil
        }
        while pos < bytes.count {
            guard let key = readVarint() else { break }
            let field = Int(key >> 3)
            switch key & 7 {
            case 0:
                guard let value = readVarint() else { return result }
                result.append((field, .varint(value)))
            case 2:
                guard let length = readVarint(), pos + Int(length) <= bytes.count else { return result }
                result.append((field, .bytes(Data(bytes[pos..<(pos + Int(length))]))))
                pos += Int(length)
            case 1:
                pos += 8
            case 5:
                pos += 4
            default:
                return result
            }
        }
        return result
    }

    static func firstVarint(_ fields: [(field: Int, value: Value)], _ number: Int) -> UInt64? {
        for entry in fields where entry.field == number {
            if case .varint(let value) = entry.value { return value }
        }
        return nil
    }

    static func firstBytes(_ fields: [(field: Int, value: Value)], _ number: Int) -> Data? {
        for entry in fields where entry.field == number {
            if case .bytes(let value) = entry.value { return value }
        }
        return nil
    }

    static func allVarints(_ fields: [(field: Int, value: Value)], _ number: Int) -> [UInt64] {
        fields.compactMap { entry in
            guard entry.field == number, case .varint(let value) = entry.value else { return nil }
            return value
        }
    }
}

/// Incremental UMP part parser. Part framing uses a custom varint whose
/// length is encoded in the leading byte's high bits.
struct UMPParser {
    private var buffer: [UInt8] = []

    mutating func feed(_ chunk: Data) -> [(id: UInt64, data: Data)] {
        buffer.append(contentsOf: chunk)
        var parts: [(UInt64, Data)] = []
        while let (type, typeLength) = Self.decode(buffer, at: 0),
              let (size, sizeLength) = Self.decode(buffer, at: typeLength) {
            let headerLength = typeLength + sizeLength
            guard buffer.count >= headerLength + Int(size) else { break }
            let payload = Data(buffer[headerLength..<(headerLength + Int(size))])
            parts.append((type, payload))
            buffer.removeFirst(headerLength + Int(size))
        }
        return parts
    }

    static func decode(_ bytes: [UInt8], at offset: Int) -> (value: UInt64, length: Int)? {
        guard offset < bytes.count else { return nil }
        let first = bytes[offset]
        func byte(_ index: Int) -> UInt64? {
            let position = offset + index
            guard position < bytes.count else { return nil }
            return UInt64(bytes[position])
        }
        switch first {
        case 0..<128:
            return (UInt64(first), 1)
        case 128..<192:
            guard let b2 = byte(1) else { return nil }
            return ((UInt64(first & 0x3F) | (b2 << 6)), 2)
        case 192..<224:
            guard let b2 = byte(1), let b3 = byte(2) else { return nil }
            return ((UInt64(first & 0x1F) | (b2 << 5) | (b3 << 13)), 3)
        case 224..<240:
            guard let b2 = byte(1), let b3 = byte(2), let b4 = byte(3) else { return nil }
            return ((UInt64(first & 0x0F) | (b2 << 4) | (b3 << 12) | (b4 << 20)), 4)
        default:
            guard let b2 = byte(1), let b3 = byte(2), let b4 = byte(3), let b5 = byte(4) else { return nil }
            var value: UInt64 = 0
            for (index, part) in [b2, b3, b4, b5].enumerated() {
                value |= part << UInt64(index * 8)
            }
            return (value, 5)
        }
    }
}

final class SabrDownloader {
    typealias Reload = () async throws -> (streamingURL: URL, config: String)
    typealias TokenProvider = () async -> Data?

    private struct Context {
        var type: UInt64
        var scope: UInt64
        var value: Data
        var sendByDefault: Bool
        var writePolicy: UInt64
    }

    private struct SegmentHeader {
        var headerID: UInt8
        var isInit: Bool
        var segmentNumber: Int
        var startMs: Int64
        var durationMs: Int64
        var segmentLength: UInt64
        var bytes = Data()
    }

    static func download(
        streamingURL: URL,
        ustreamerConfig: String,
        format: SabrFormat,
        videoID: String,
        clientVersion: String,
        tokenProvider: @escaping TokenProvider,
        reload: @escaping Reload
    ) async throws -> URL {
        let session = try Session(
            streamingURL: streamingURL,
            ustreamerConfig: ustreamerConfig,
            format: format,
            videoID: videoID,
            clientVersion: clientVersion,
            tokenProvider: tokenProvider,
            reload: reload
        )
        return try await session.run()
    }

    private final class Session {
        private var streamingURL: URL
        private var configData: Data?
        private let format: SabrFormat
        private let videoID: String
        private let clientVersion: String
        private let tokenProvider: TokenProvider
        private let reload: Reload

        private var tokenData: Data?
        private var requestNumber = 0
        private var playbackCookie: Data?
        private var contexts: [UInt64: Context] = [:]
        private var policyStarted: Set<UInt64> = []
        private var policyStopped: Set<UInt64> = []
        private var initFormatIDs: [SabrFormat] = []
        private var endSegmentNumber: Int?

        private var pending: [UInt8: SegmentHeader] = [:]
        private var completed: [Int: SegmentHeader] = [:]
        private var segmentMeta: [Int: (startMs: Int64, durationMs: Int64)] = [:]
        private var receivedSegments: Set<Int> = []
        private var nextSegmentToWrite = 1
        private var prefixStartMs: Int64 = 0
        private var prefixEndMs: Int64 = 0
        private var initData: Data?

        private var bandwidthBytesPerSec: UInt64 = 0
        private var backoffMs: UInt64 = 0
        private var protectionRejections = 0
        private var madeProgress = false

        private let startedAt = Date()
        private let outputURL: URL
        private let fileHandle: FileHandle

        init(
            streamingURL: URL,
            ustreamerConfig: String,
            format: SabrFormat,
            videoID: String,
            clientVersion: String,
            tokenProvider: @escaping TokenProvider,
            reload: @escaping Reload
        ) throws {
            self.streamingURL = streamingURL
            self.configData = ustreamerConfig.isEmpty ? nil : Data(base64Encoded: ustreamerConfig)
            self.format = format
            self.videoID = videoID
            self.clientVersion = clientVersion
            self.tokenProvider = tokenProvider
            self.reload = reload
            outputURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("sabr-\(videoID)-\(UUID().uuidString).m4a")
            guard FileManager.default.createFile(atPath: outputURL.path, contents: nil) else {
                throw SabrDownloadError.invalidResponse("Could not create SABR temp file.")
            }
            fileHandle = try FileHandle(forWritingTo: outputURL)
        }

        func run() async throws -> URL {
            defer { try? fileHandle.close() }
            tokenData = await tokenProvider()
            var noProgressResponses = 0
            while true {
                try Task.checkCancellation()
                let body = buildRequestBody()
                var components = URLComponents(url: streamingURL, resolvingAgainstBaseURL: false)
                let existingItems = components?.queryItems ?? []
                components?.queryItems = existingItems + [URLQueryItem(name: "rn", value: String(requestNumber))]
                guard let requestURL = components?.url else {
                    throw SabrDownloadError.invalidResponse("Invalid SABR streaming URL.")
                }
                requestNumber += 1
                var request = URLRequest(url: requestURL)
                request.httpMethod = "POST"
                request.timeoutInterval = 30
                request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
                request.setValue("application/vnd.yt-ump", forHTTPHeaderField: "Accept")
                request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                request.httpBody = body

                let receivedBefore = receivedSegments.count
                madeProgress = false
                let responseStartedAt = Date()
                var responseBytes = 0
                let (byteStream, response) = try await URLSession.shared.bytes(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw SabrDownloadError.invalidResponse("SABR response was not HTTP.")
                }
                if http.statusCode == 403, isExpired(streamingURL) {
                    try await reloadPlayerResponse()
                    continue
                }
                guard http.statusCode == 200 else {
                    throw SabrDownloadError.httpStatus(http.statusCode)
                }
                let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
                guard contentType.contains("application/vnd.yt-ump") else {
                    noProgressResponses += 1
                    if noProgressResponses >= 3 { throw SabrDownloadError.stalled }
                    continue
                }

                var parser = UMPParser()
                var chunk = Data()
                for try await byte in byteStream {
                    chunk.append(byte)
                    responseBytes += 1
                    if chunk.count >= 65_536 {
                        for part in parser.feed(chunk) {
                            try await handlePart(id: part.id, data: part.data)
                        }
                        chunk.removeAll(keepingCapacity: true)
                    }
                }
                if !chunk.isEmpty {
                    for part in parser.feed(chunk) {
                        try await handlePart(id: part.id, data: part.data)
                    }
                }
                let elapsed = Date().timeIntervalSince(responseStartedAt)
                if elapsed > 0.1, responseBytes > 0 {
                    bandwidthBytesPerSec = UInt64(Double(responseBytes) / elapsed)
                }

                if let end = endSegmentNumber, receivedSegments.contains(end) {
                    break
                }
                if receivedSegments.count == receivedBefore, !madeProgress {
                    noProgressResponses += 1
                    if noProgressResponses >= 3 {
                        throw SabrDownloadError.stalled
                    }
                } else {
                    noProgressResponses = 0
                }
                if backoffMs > 0 {
                    try? await Task.sleep(for: .milliseconds(Int(backoffMs)))
                    backoffMs = 0
                }
            }
            return outputURL
        }

        private func isExpired(_ url: URL) -> Bool {
            guard let expire = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "expire" })?.value,
                  let seconds = Double(expire)
            else { return false }
            return Date().timeIntervalSince1970 > seconds
        }

        private func reloadPlayerResponse() async throws {
            let reloaded = try await reload()
            streamingURL = reloaded.streamingURL
            configData = reloaded.config.isEmpty ? nil : Data(base64Encoded: reloaded.config)
            contexts.removeAll()
            policyStarted.removeAll()
            policyStopped.removeAll()
            playbackCookie = nil
            madeProgress = true
        }

        private func handlePart(id: UInt64, data: Data) async throws {
            switch id {
            case 20: // MEDIA_HEADER
                let fields = SabrProtoReader.parse(data)
                guard let headerID = SabrProtoReader.firstVarint(fields, 1),
                      headerID <= 255
                else { return }
                if let videoBytes = SabrProtoReader.firstBytes(fields, 2),
                   let partVideoID = String(data: videoBytes, encoding: .utf8),
                   partVideoID != videoID {
                    return
                }
                pending[UInt8(headerID)] = SegmentHeader(
                    headerID: UInt8(headerID),
                    isInit: SabrProtoReader.firstVarint(fields, 8) == 1,
                    segmentNumber: Int(SabrProtoReader.firstVarint(fields, 9) ?? 0),
                    startMs: Int64(SabrProtoReader.firstVarint(fields, 11) ?? 0),
                    durationMs: Int64(SabrProtoReader.firstVarint(fields, 12) ?? 0),
                    segmentLength: SabrProtoReader.firstVarint(fields, 14) ?? 0
                )
            case 21: // MEDIA
                guard !data.isEmpty, var segment = pending[data[0]] else { return }
                segment.bytes.append(data.dropFirst())
                pending[data[0]] = segment
            case 22: // MEDIA_END
                guard !data.isEmpty, let segment = pending.removeValue(forKey: data[0]) else { return }
                guard segment.segmentLength == 0 || UInt64(segment.bytes.count) == segment.segmentLength else { return }
                if segment.isInit {
                    if initData == nil {
                        initData = segment.bytes
                        try fileHandle.write(contentsOf: segment.bytes)
                        madeProgress = true
                    }
                } else if segment.segmentNumber > 0 {
                    completed[segment.segmentNumber] = segment
                    segmentMeta[segment.segmentNumber] = (segment.startMs, segment.durationMs)
                    receivedSegments.insert(segment.segmentNumber)
                    try flushContiguous()
                }
            case 35: // NEXT_REQUEST_POLICY
                let fields = SabrProtoReader.parse(data)
                if let cookie = SabrProtoReader.firstBytes(fields, 7) {
                    playbackCookie = cookie
                }
                backoffMs = SabrProtoReader.firstVarint(fields, 4) ?? 0
            case 42: // FORMAT_INITIALIZATION_METADATA
                let fields = SabrProtoReader.parse(data)
                if let formatBytes = SabrProtoReader.firstBytes(fields, 2),
                   let parsed = Self.parseFormatID(formatBytes) {
                    initFormatIDs = [parsed]
                }
                if let end = SabrProtoReader.firstVarint(fields, 4) {
                    endSegmentNumber = Int(end)
                }
                madeProgress = true
            case 43: // SABR_REDIRECT
                let fields = SabrProtoReader.parse(data)
                if let urlBytes = SabrProtoReader.firstBytes(fields, 1),
                   let urlString = String(data: urlBytes, encoding: .utf8),
                   let newURL = URL(string: urlString) {
                    streamingURL = newURL
                    madeProgress = true
                }
            case 44: // SABR_ERROR
                throw SabrDownloadError.invalidResponse("YouTube SABR returned an error for this track.")
            case 45: // SABR_SEEK: restart assembly from the init segment.
                guard let initSegment = initData else { return }
                completed.removeAll()
                segmentMeta.removeAll()
                receivedSegments.removeAll()
                nextSegmentToWrite = 1
                prefixStartMs = 0
                prefixEndMs = 0
                try fileHandle.truncate(atOffset: 0)
                try fileHandle.seek(toOffset: 0)
                try fileHandle.write(contentsOf: initSegment)
                madeProgress = true
            case 46: // RELOAD_PLAYER_RESPONSE
                try await reloadPlayerResponse()
            case 57: // SABR_CONTEXT_UPDATE
                let fields = SabrProtoReader.parse(data)
                guard let type = SabrProtoReader.firstVarint(fields, 1) else { return }
                contexts[type] = Context(
                    type: type,
                    scope: SabrProtoReader.firstVarint(fields, 2) ?? 0,
                    value: SabrProtoReader.firstBytes(fields, 3) ?? Data(),
                    sendByDefault: SabrProtoReader.firstVarint(fields, 4) == 1,
                    writePolicy: SabrProtoReader.firstVarint(fields, 5) ?? 0
                )
                madeProgress = true
            case 58: // STREAM_PROTECTION_STATUS
                let fields = SabrProtoReader.parse(data)
                let status = SabrProtoReader.firstVarint(fields, 1) ?? 1
                if status >= 2 {
                    protectionRejections += 1
                    guard protectionRejections <= 5 else {
                        throw SabrDownloadError.protectionRejected
                    }
                    tokenData = await tokenProvider()
                    madeProgress = true
                }
            case 59: // SABR_CONTEXT_SENDING_POLICY
                let fields = SabrProtoReader.parse(data)
                for type in SabrProtoReader.allVarints(fields, 1) {
                    policyStarted.insert(type)
                    policyStopped.remove(type)
                }
                for type in SabrProtoReader.allVarints(fields, 2) {
                    policyStopped.insert(type)
                    policyStarted.remove(type)
                }
                for type in SabrProtoReader.allVarints(fields, 3) {
                    contexts.removeValue(forKey: type)
                    policyStarted.remove(type)
                    policyStopped.remove(type)
                }
                madeProgress = true
            default:
                break
            }
        }

        private func flushContiguous() throws {
            while let segment = completed.removeValue(forKey: nextSegmentToWrite) {
                try fileHandle.write(contentsOf: segment.bytes)
                if nextSegmentToWrite == 1 {
                    prefixStartMs = segment.startMs
                }
                prefixEndMs = segment.startMs + segment.durationMs
                nextSegmentToWrite += 1
                madeProgress = true
            }
        }

        // MARK: - Request encoding

        private func buildRequestBody() -> Data {
            var body = Data()
            body += SabrProto.bytesField(1, buildClientAbrState())
            for formatID in initFormatIDs {
                body += SabrProto.bytesField(2, Self.encodeFormatID(formatID))
            }
            if nextSegmentToWrite > 1 {
                body += SabrProto.bytesField(3, buildBufferedRange())
            }
            if let configData {
                body += SabrProto.bytesField(5, configData)
            }
            body += SabrProto.bytesField(16, Self.encodeFormatID(format))
            body += SabrProto.bytesField(19, buildStreamerContext())
            return body
        }

        private func buildClientAbrState() -> Data {
            let elapsedMs = UInt64(max(0, Date().timeIntervalSince(startedAt) * 1000))
            var state = Data()
            state += SabrProto.varintField(28, UInt64(max(0, prefixEndMs)))
            state += SabrProto.varintField(40, 1)
            state += SabrProto.varintField(34, 2)
            state += SabrProto.varintField(36, elapsedMs)
            state += SabrProto.varintField(39, elapsedMs)
            state += SabrProto.varintField(29, elapsedMs)
            if bandwidthBytesPerSec > 0 {
                state += SabrProto.varintField(23, bandwidthBytesPerSec)
            }
            if format.isDrc {
                state += SabrProto.varintField(46, 1)
            }
            if format.hasVoiceBoost {
                state += SabrProto.varintField(76, 1)
            }
            if let trackID = format.audioTrackID, !trackID.isEmpty {
                state += SabrProto.stringField(69, trackID)
            }
            var capability = Data()
            capability += SabrProto.varintField(1, format.codecEnum)
            capability += SabrProto.varintField(2, UInt64(format.audioChannels ?? 2))
            var mediaCapabilities = Data()
            mediaCapabilities += SabrProto.bytesField(2, capability)
            mediaCapabilities += SabrProto.varintField(5, 3)
            state += SabrProto.bytesField(38, mediaCapabilities)
            return state
        }

        private func buildBufferedRange() -> Data {
            let durationMs = max(0, prefixEndMs - prefixStartMs)
            var timeRange = Data()
            timeRange += SabrProto.varintField(1, UInt64(max(0, prefixStartMs)))
            timeRange += SabrProto.varintField(2, UInt64(durationMs))
            timeRange += SabrProto.varintField(3, 1000)
            var range = Data()
            range += SabrProto.bytesField(1, Self.encodeFormatID(format))
            range += SabrProto.varintField(2, UInt64(max(0, prefixStartMs)))
            range += SabrProto.varintField(3, UInt64(durationMs))
            range += SabrProto.varintField(4, 1)
            range += SabrProto.varintField(5, UInt64(max(0, nextSegmentToWrite - 1)))
            range += SabrProto.bytesField(6, timeRange)
            return range
        }

        private func buildStreamerContext() -> Data {
            var clientInfo = Data()
            clientInfo += SabrProto.varintField(16, 1)
            clientInfo += SabrProto.stringField(17, clientVersion)
            var context = Data()
            context += SabrProto.bytesField(1, clientInfo)
            if let tokenData, !tokenData.isEmpty {
                context += SabrProto.bytesField(2, tokenData)
            }
            if let playbackCookie {
                context += SabrProto.bytesField(3, playbackCookie)
            }
            let activeTypes = activeContextTypes()
            for type in activeTypes.sorted() {
                guard let stored = contexts[type] else { continue }
                var entry = Data()
                entry += SabrProto.varintField(1, stored.type)
                entry += SabrProto.varintField(2, stored.scope)
                entry += SabrProto.bytesField(3, stored.value)
                entry += SabrProto.varintField(4, stored.sendByDefault ? 1 : 0)
                entry += SabrProto.varintField(5, stored.writePolicy)
                context += SabrProto.bytesField(5, entry)
            }
            for type in contexts.keys.sorted() where !activeTypes.contains(type) {
                context += SabrProto.varintField(6, type)
            }
            return context
        }

        private func activeContextTypes() -> Set<UInt64> {
            var active = Set<UInt64>()
            for (type, stored) in contexts where stored.sendByDefault {
                active.insert(type)
            }
            active.formUnion(policyStarted)
            active.subtract(policyStopped)
            return active.intersection(Set(contexts.keys))
        }

        private static func encodeFormatID(_ format: SabrFormat) -> Data {
            var data = Data()
            data += SabrProto.varintField(1, UInt64(format.itag))
            data += SabrProto.varintField(2, format.lastModified)
            if let xtags = format.xtags, !xtags.isEmpty {
                data += SabrProto.stringField(3, xtags)
            }
            return data
        }

        private static func parseFormatID(_ data: Data) -> SabrFormat? {
            let fields = SabrProtoReader.parse(data)
            guard let itag = SabrProtoReader.firstVarint(fields, 1) else { return nil }
            let xtags = SabrProtoReader.firstBytes(fields, 3).flatMap { String(data: $0, encoding: .utf8) }
            return SabrFormat(
                itag: Int(itag),
                lastModified: SabrProtoReader.firstVarint(fields, 2) ?? 0,
                xtags: xtags,
                audioSampleRate: nil,
                audioChannels: nil,
                isDrc: false,
                hasVoiceBoost: false,
                audioTrackID: nil,
                codecEnum: 1
            )
        }
    }
}
