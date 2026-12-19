import Foundation
import HawkCore

public enum ConnectedLibraryProvider: String, Codable, CaseIterable, Sendable {
    case youtube
    case spotify
}

public enum ConnectedLibraryReleasePolicy {
    /// Spotify account sync requires an approved use case/quota mode and is intentionally unavailable in public builds.
    public static let spotifyAccountSyncEnabled = false
}

public enum ConnectedLibraryFailure: Error, Equatable, Sendable {
    case offline
    case authenticationExpired
    case accessRestricted
    case rateLimited(retryAfter: TimeInterval?)
    case malformedResponse
    case server(status: Int)

    public static func classify(status: Int, retryAfter: String? = nil) -> Self {
        switch status {
        case 401: return .authenticationExpired
        case 403: return .accessRestricted
        case 429: return .rateLimited(retryAfter: retryAfter.flatMap(TimeInterval.init))
        default: return .server(status: status)
        }
    }

    public static func classify(_ error: Error) -> Self {
        if let urlError = error as? URLError, [.notConnectedToInternet, .networkConnectionLost, .internationalRoamingOff].contains(urlError.code) {
            return .offline
        }
        return .malformedResponse
    }
}

public struct ConnectedLibraryAccount: Codable, Hashable, Sendable {
    public let provider: ConnectedLibraryProvider
    public let stableAccountID: String

    public init(provider: ConnectedLibraryProvider, stableAccountID: String) {
        self.provider = provider
        self.stableAccountID = stableAccountID
    }

    public var storageKey: String { "\(provider.rawValue):\(stableAccountID)" }
}

public struct ConnectedTrackOccurrence: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let providerTrackID: String?
    public let position: Int
    public let title: String
    public let artist: String
    public let duration: TimeInterval
    public let artworkURL: URL?
    public let sourceURL: URL?
    public let isAvailable: Bool
    public var explicit: Bool?
    public var albumID: String?
    public var artistIDs: [String]?
    public var restriction: String?
    public var ownerID: String?
    public var collaborative: Bool?
    public var snapshotID: String?

    public init(id: String, providerTrackID: String?, position: Int, title: String, artist: String, duration: TimeInterval, artworkURL: URL? = nil, sourceURL: URL? = nil, isAvailable: Bool = true) {
        self.id = id
        self.providerTrackID = providerTrackID
        self.position = position
        self.title = title
        self.artist = artist
        self.duration = duration
        self.artworkURL = artworkURL
        self.sourceURL = sourceURL
        self.isAvailable = isAvailable
    }
}

public struct ConnectedCollection: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let provider: ConnectedLibraryProvider
    public let stableAccountID: String
    public let providerCollectionID: String
    public let title: String
    public let sourceURL: URL?
    public let revision: String?
    public let occurrences: [ConnectedTrackOccurrence]
    public let fetchedAt: Date

    public init(provider: ConnectedLibraryProvider, stableAccountID: String, providerCollectionID: String, title: String, sourceURL: URL? = nil, revision: String? = nil, occurrences: [ConnectedTrackOccurrence], fetchedAt: Date = Date()) {
        self.id = "\(provider.rawValue):\(stableAccountID):\(providerCollectionID)"
        self.provider = provider
        self.stableAccountID = stableAccountID
        self.providerCollectionID = providerCollectionID
        self.title = title
        self.sourceURL = sourceURL
        self.revision = revision
        self.occurrences = occurrences.sorted { $0.position < $1.position }
        self.fetchedAt = fetchedAt
    }
}

public struct ConnectedLibraryPage: Sendable {
    public let collections: [ConnectedCollection]
    public let nextCursor: String?
    public let isAuthoritative: Bool

    public init(collections: [ConnectedCollection], nextCursor: String?, isAuthoritative: Bool = true) {
        self.collections = collections
        self.nextCursor = nextCursor
        self.isAuthoritative = isAuthoritative
    }
}

public protocol ConnectedLibraryAdapter: Sendable {
    var account: ConnectedLibraryAccount { get }
    func fetchPage(cursor: String?) async throws -> ConnectedLibraryPage
}

public enum ConnectedLibrarySyncError: Error, Equatable, Sendable {
    case nonAuthoritative
    case paginationLimit
    case cursorLoop
    case disconnected
}

private struct ConnectedLibraryEnvelope: Codable, Sendable {
    static let currentVersion = 1
    var schemaVersion = currentVersion
    var collectionsByAccount: [String: [ConnectedCollection]]
}

public actor ConnectedLibraryStore {
    public static let shared = ConnectedLibraryStore()
    private let storageURL: URL
    private let writable: Bool
    private var collectionsByAccount: [String: [ConnectedCollection]]

    public init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            self.storageURL = directory.appendingPathComponent("ConnectedLibraries.json")
        }
        if let data = try? Data(contentsOf: self.storageURL),
           let envelope = try? JSONDecoder().decode(ConnectedLibraryEnvelope.self, from: data),
           envelope.schemaVersion == ConnectedLibraryEnvelope.currentVersion {
            writable = true
            self.collectionsByAccount = envelope.collectionsByAccount
        } else {
            writable = !FileManager.default.fileExists(atPath: self.storageURL.path)
            self.collectionsByAccount = [:]
        }
    }

    public func collections(for account: ConnectedLibraryAccount) -> [ConnectedCollection] {
        collectionsByAccount[account.storageKey] ?? []
    }

    public func allCollections() -> [ConnectedCollection] {
        collectionsByAccount.values.flatMap { $0 }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    public func replaceSnapshot(for account: ConnectedLibraryAccount, with collections: [ConnectedCollection]) throws {
        guard collections.allSatisfy({ $0.provider == account.provider && $0.stableAccountID == account.stableAccountID }),
              Set(collections.map(\.providerCollectionID)).count == collections.count else {
            throw ConnectedLibrarySyncError.nonAuthoritative
        }
        try Task.checkCancellation()
        var candidate = collectionsByAccount
        candidate[account.storageKey] = collections
        try persist(candidate)
        collectionsByAccount = candidate
    }

    public func purge(account: ConnectedLibraryAccount) throws {
        var candidate = collectionsByAccount
        candidate.removeValue(forKey: account.storageKey)
        try persist(candidate)
        collectionsByAccount = candidate
    }

    func commitCollection(_ collection: ConnectedCollection, for account: ConnectedLibraryAccount) throws {
        var current = collections(for: account)
        current.removeAll { $0.providerCollectionID == collection.providerCollectionID }
        current.append(collection)
        try replaceSnapshot(for: account, with: current)
    }

    private func persist(_ candidate: [String: [ConnectedCollection]]) throws {
        guard writable else { throw ConnectedLibrarySyncError.nonAuthoritative }
        let data = try JSONEncoder().encode(ConnectedLibraryEnvelope(collectionsByAccount: candidate))
        try data.write(to: storageURL, options: .atomic)
    }
}

public actor ConnectedLibrarySyncEngine {
    private let store: ConnectedLibraryStore
    private var generations: [String: UInt64] = [:]
    private var inFlight: [String: Task<[ConnectedCollection], Error>] = [:]
    public let maximumPages: Int

    public init(store: ConnectedLibraryStore = .shared, maximumPages: Int = 100) {
        self.store = store
        self.maximumPages = maximumPages
    }

    public func sync(adapter: any ConnectedLibraryAdapter) async throws -> [ConnectedCollection] {
        let key = adapter.account.storageKey
        if let task = inFlight[key] { return try await task.value }
        let generation = generations[key, default: 0]
        let pageLimit = maximumPages
        try Task.checkCancellation()
        let task = Task<[ConnectedCollection], Error> {
            var cursor: String?
            var visited = Set<String>()
            var staged: [ConnectedCollection] = []
            for _ in 0..<pageLimit {
                try Task.checkCancellation()
                let page = try await adapter.fetchPage(cursor: cursor)
                guard page.isAuthoritative else { throw ConnectedLibrarySyncError.nonAuthoritative }
                staged.append(contentsOf: page.collections)
                guard let next = page.nextCursor else {
                    try Task.checkCancellation()
                    guard generations[key, default: 0] == generation else { throw ConnectedLibrarySyncError.disconnected }
                    try await store.replaceSnapshot(for: adapter.account, with: staged)
                    return staged
                }
                guard visited.insert(next).inserted else { throw ConnectedLibrarySyncError.cursorLoop }
                cursor = next
            }
            throw ConnectedLibrarySyncError.paginationLimit
        }
        inFlight[key] = task
        defer {
            if generations[key, default: 0] == generation { inFlight[key] = nil }
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
    }

    public func disconnect(account: ConnectedLibraryAccount, purge: Bool) async throws {
        let key = account.storageKey
        generations[key, default: 0] &+= 1
        inFlight[key]?.cancel()
        inFlight[key] = nil
        if purge { try await store.purge(account: account) }
    }
}

public struct HawkRecommendationSignal: Sendable {
    public let song: Song
    public let playCount: Int
    public let lastPlayed: Date?
    public let isHidden: Bool

    public init(song: Song, playCount: Int, lastPlayed: Date? = nil, isHidden: Bool = false) {
        self.song = song
        self.playCount = playCount
        self.lastPlayed = lastPlayed
        self.isHidden = isHidden
    }
}

public enum HawkRecommendationEngine {
    public static func isLocal(_ song: Song) -> Bool {
        song.sourceId == "local" || (song.sourceId == nil && song.localFileURL?.isFileURL == true)
    }
    public static func rank(_ signals: [HawkRecommendationSignal], limit: Int = 20, now: Date = Date()) -> [Song] {
        let eligible = signals.filter { !$0.isHidden && isLocal($0.song) }
        var scored: [(Song, Double)] = eligible.map { signal -> (Song, Double) in
            let ageDays = signal.lastPlayed.map { max(0, now.timeIntervalSince($0) / 86_400) } ?? 30
            let recency = max(0, 30 - ageDays) / 30
            return (signal.song, log1p(Double(max(0, signal.playCount))) + recency)
        }
        scored.sort { lhs, rhs in
            if lhs.1 == rhs.1 { return lhs.0.id < rhs.0.id }
            return lhs.1 > rhs.1
        }
        var seen = Set<String>()
        var artistCounts: [String: Int] = [:]
        var result: [Song] = []
        for (song, _) in scored where result.count < max(0, limit) {
            guard seen.insert(song.canonicalKey).inserted else { continue }
            let key = song.artist.lowercased()
            guard artistCounts[key, default: 0] < 2 else { continue }
            artistCounts[key, default: 0] += 1
            result.append(song)
        }
        return result
    }
}
