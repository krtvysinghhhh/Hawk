import Foundation
import HawkCore
import HawkSecurity

/// Intelligent track matching engine with confidence scoring.
public enum TrackMatcher {

    /// Minimum confidence threshold required to consider two tracks a verified match.
    public static let confidenceThreshold: Double = 0.70

    /// Computes match confidence between 0.0 and 1.0 taking into account ISRC, title, artist, duration, and version.
    public static func matchScore(
        titleA: String,
        artistA: String,
        durationA: TimeInterval?,
        isrcA: String? = nil,
        versionA: String? = nil,
        titleB: String,
        artistB: String,
        durationB: TimeInterval?,
        isrcB: String? = nil,
        versionB: String? = nil
    ) -> Double {
        guard !normalize(titleA).isEmpty, !normalize(titleB).isEmpty,
              !normalize(artistA).isEmpty, !normalize(artistB).isEmpty else { return 0 }
        // 1. Direct ISRC Match
        if let iA = isrcA, let iB = isrcB, !iA.isEmpty && !iB.isEmpty {
            if iA.uppercased() == iB.uppercased() {
                return 1.0
            }
        }

        // 2. Version Discrepancy Check (e.g. Live vs Remix vs Original)
        let vA = versionA ?? Song.extractVersion(from: titleA)
        let vB = versionB ?? Song.extractVersion(from: titleB)
        if vA != vB {
            // Different recordings must not be cross-matched as the same track
            return 0.20
        }

        let normTitleA = normalize(titleA)
        let normTitleB = normalize(titleB)
        let normArtistA = normalize(artistA)
        let normArtistB = normalize(artistB)

        var score: Double = 0.0

        // Title match (0.5 max)
        if normTitleA == normTitleB {
            score += 0.50
        } else if normTitleA.contains(normTitleB) || normTitleB.contains(normTitleA) {
            score += 0.35
        } else {
            let sim = stringSimilarity(normTitleA, normTitleB)
            score += sim * 0.40
        }

        // Artist match (0.3 max)
        if normArtistA == normArtistB {
            score += 0.30
        } else if normArtistA.contains(normArtistB) || normArtistB.contains(normArtistA) {
            score += 0.20
        } else {
            let sim = stringSimilarity(normArtistA, normArtistB)
            score += sim * 0.25
        }

        // Duration tolerance match (0.2 max)
        if let dA = durationA, let dB = durationB, dA > 0 && dB > 0 {
            let diff = abs(dA - dB)
            if diff <= 3.0 {
                score += 0.20
            } else if diff <= 8.0 {
                score += 0.10
            } else if diff > 30.0 {
                score -= 0.35 // Large discrepancy penalizes heavily
            }
        } else {
            score += 0.10
        }

        return max(0.0, min(1.0, score))
    }

    /// Convenience overload matching by title, artist, and duration.
    public static func matchScore(
        titleA: String,
        artistA: String,
        durationA: TimeInterval?,
        titleB: String,
        artistB: String,
        durationB: TimeInterval?
    ) -> Double {
        matchScore(
            titleA: titleA,
            artistA: artistA,
            durationA: durationA,
            isrcA: nil,
            versionA: nil,
            titleB: titleB,
            artistB: artistB,
            durationB: durationB,
            isrcB: nil,
            versionB: nil
        )
    }

    private static func normalize(_ str: String) -> String {
        str.lowercased()
            .replacingOccurrences(of: "(feat.", with: "")
            .replacingOccurrences(of: "(with", with: "")
            .replacingOccurrences(of: "[official video]", with: "")
            .replacingOccurrences(of: "[official audio]", with: "")
            .trimmingCharacters(in: .punctuationCharacters)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stringSimilarity(_ s1: String, _ s2: String) -> Double {
        guard !s1.isEmpty && !s2.isEmpty else { return 0 }
        let set1 = Set(s1)
        let set2 = Set(s2)
        let intersection = set1.intersection(set2).count
        let union = set1.union(set2).count
        return Double(intersection) / Double(union)
    }
}

/// Dynamic source resolver prioritizing providers according to connection quality, stream expiration, and availability.
public actor SourceResolver {
    public static let shared = SourceResolver()

    private var providers: [MusicSourceProvider] = []
    private struct CacheEntry: Sendable {
        let songId: String
        let stream: SourceStream
        let expiresAt: Date
        var lastAccess: Date
    }
    private var streamCache: [String: CacheEntry] = [:]
    private var inFlightTasks: [String: Task<SourceStream, Error>] = [:]
    private var requestTokens: [String: UUID] = [:]
    private var subscribers: [String: Set<UUID>] = [:]
    private let defaultTTL: TimeInterval = 3600 // 1 hour
    private let maximumCacheEntries = 128
    private let maximumInFlightRequests = 24

    public init(providers: [MusicSourceProvider] = [JioSaavnSource(), YouTubeSource(), LocalLibrarySource()]) {
        self.providers = providers
    }

    public func setProviders(_ providers: [MusicSourceProvider]) {
        self.providers = providers
        clearCache()
    }

    public func invalidate(song: Song) {
        streamCache = streamCache.filter { $0.value.songId != song.id }
    }

    public func clearCache() {
        streamCache.removeAll()
        inFlightTasks.values.forEach { $0.cancel() }
        inFlightTasks.removeAll()
        requestTokens.removeAll()
        subscribers.removeAll()
    }

    /// Resolves an openable audio stream, attempting fallback across providers if needed.
    public func resolve(song: Song, qualityCeiling: AudioQuality = .high) async throws -> SourceStream {
        try Task.checkCancellation()
        let cacheKey = Self.cacheKey(song: song, quality: qualityCeiling)

        // 1. Memory cache hit with expiration verification
        if var cached = streamCache[cacheKey], cached.expiresAt > Date(), Self.isStillUsable(cached.stream) {
            cached.lastAccess = Date()
            streamCache[cacheKey] = cached
            return cached.stream
        }
        streamCache.removeValue(forKey: cacheKey)

        // 2. In-flight request deduplication
        if let existingTask = inFlightTasks[cacheKey] {
            return try await waitFor(existingTask, key: cacheKey)
        }
        guard inFlightTasks.count < maximumInFlightRequests else {
            throw HawkError.networkError("Too many simultaneous stream requests")
        }

        let token = UUID()
        requestTokens[cacheKey] = token
        let task = Task<SourceStream, Error> { [weak self] in
            guard let self = self else { throw HawkError.streamNotFound(song.title) }
            do {
                let stream = try await self.executeResolve(song: song, qualityCeiling: qualityCeiling)
                try Task.checkCancellation()
                await self.completeRequest(key: cacheKey, token: token, songId: song.id, stream: stream)
                return stream
            } catch {
                await self.completeRequest(key: cacheKey, token: token, songId: song.id, stream: nil)
                throw error
            }
        }

        inFlightTasks[cacheKey] = task

        return try await waitFor(task, key: cacheKey)
    }

    private func waitFor(_ task: Task<SourceStream, Error>, key: String) async throws -> SourceStream {
        let subscriber = UUID()
        subscribers[key, default: []].insert(subscriber)
        defer { releaseSubscriber(subscriber, key: key) }
        return try await withTaskCancellationHandler {
            let stream = try await task.value
            try Task.checkCancellation()
            return stream
        } onCancel: {
            Task { await self.releaseSubscriber(subscriber, key: key) }
        }
    }

    private func releaseSubscriber(_ id: UUID, key: String) {
        guard subscribers[key]?.remove(id) != nil, subscribers[key]?.isEmpty == true else { return }
        subscribers.removeValue(forKey: key)
        requestTokens.removeValue(forKey: key)
        inFlightTasks.removeValue(forKey: key)?.cancel()
    }

    private func completeRequest(key: String, token: UUID, songId: String, stream: SourceStream?) {
        guard requestTokens[key] == token else { return }
        requestTokens.removeValue(forKey: key)
        inFlightTasks.removeValue(forKey: key)
        subscribers.removeValue(forKey: key)
        guard let stream else { return }
        let expiration = Self.extractExpiration(from: stream.url) ?? Date().addingTimeInterval(defaultTTL)
        streamCache[key] = CacheEntry(songId: songId, stream: stream, expiresAt: expiration, lastAccess: Date())
        evictCacheIfNeeded()
    }

    private func executeResolve(song: Song, qualityCeiling: AudioQuality) async throws -> SourceStream {
        // A. Local file path
        if song.localFileURL != nil || song.id.hasPrefix("file://") {
            if let localProvider = providers.first(where: { $0.sourceId == "local" }) {
                if let local = try? await localProvider.resolveStream(song: song, qualityCeiling: qualityCeiling) { return local }
            }
        }

        // B. Fast-path: Designated provider if specified
        if let targetId = song.sourceId, let targetProv = providers.first(where: { $0.sourceId == targetId }) {
            if let stream = try? await targetProv.resolveStream(song: song, qualityCeiling: qualityCeiling) {
                return stream
            }
        }

        // C. Fast-path: Direct encrypted media URI (JioSaavn)
        if song.providerIdentifiers["encrypted_media_url"] != nil || song.sourceId == "jiosaavn" {
            if let jio = providers.first(where: { $0.sourceId == "jiosaavn" }) {
                if let stream = try? await jio.resolveStream(song: song, qualityCeiling: qualityCeiling) {
                    return stream
                }
            }
        }

        // D. Try all registered providers in sequence
        var attempted = Set<String>()
        for provider in providers where attempted.insert(provider.sourceId).inserted {
            do {
                return try await provider.resolveStream(song: song, qualityCeiling: qualityCeiling)
            } catch {
                continue
            }
        }

        throw HawkError.streamNotFound(song.title)
    }

    private static func cacheKey(song: Song, quality: AudioQuality) -> String {
        struct Identity: Encodable {
            let id: String
            let source: String?
            let local: String?
            let media: String?
            let identifiers: [String: String]
            let quality: String
        }
        let identity = Identity(id: song.id, source: song.sourceId, local: song.localFileURL?.standardizedFileURL.path,
                                media: song.mediaUri, identifiers: song.providerIdentifiers, quality: quality.rawValue)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        // All fields are strings; this schema has no non-encodable values.
        let encoded = (try? encoder.encode(identity)) ?? Data(song.queueEntryId.uuidString.utf8)
        return CryptoUtils.sha256(data: encoded).base64EncodedString()
    }

    private static func isStillUsable(_ stream: SourceStream) -> Bool {
        !stream.url.isFileURL || FileManager.default.fileExists(atPath: stream.url.path)
    }

    private func evictCacheIfNeeded() {
        guard streamCache.count > maximumCacheEntries else { return }
        let excess = streamCache.count - maximumCacheEntries
        for key in streamCache.sorted(by: { $0.value.lastAccess < $1.value.lastAccess }).prefix(excess).map(\.key) {
            streamCache.removeValue(forKey: key)
        }
    }

    private static func extractExpiration(from url: URL) -> Date? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if let expireItem = components.queryItems?.first(where: { $0.name == "expire" || $0.name == "expires" }),
           let val = expireItem.value,
           let sec = TimeInterval(val), sec.isFinite, sec > 0 {
            return Date(timeIntervalSince1970: sec)
        }
        return nil
    }
}
