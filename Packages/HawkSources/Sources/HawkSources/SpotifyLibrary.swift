import Foundation

/// Official endpoint shapes with injectable transport.
struct SpotifyLibrary: Sendable {
    struct Reply: Sendable {
        let status: Int
        let data: Data
        var retryAfter: Int? = nil
    }
    typealias Fetch = @Sendable (URL) async throws -> Reply
    enum Feed: Hashable, Sendable {
        case saved, albums, artists, playlists, playlist(String), recent, topArtists, topTracks
        var path: String {
            switch self {
            case .saved: "me/tracks"
            case .albums: "me/albums"
            case .artists: "me/following"
            case .playlists: "me/playlists"
            case .playlist(let id): "playlists/\(id)/items"
            case .recent: "me/player/recently-played"
            case .topArtists: "me/top/artists"
            case .topTracks: "me/top/tracks"
            }
        }
    }

    let fetch: Fetch
    var sleep: @Sendable (TimeInterval) async throws -> Void = { seconds in
        try await Task.sleep(for: .seconds(seconds))
    }

    private func request(_ url: URL) async throws -> Data {
        for attempt in 0...2 {
            try Task.checkCancellation()
            let response: Reply
            do { response = try await fetch(url) }
            catch URLError.notConnectedToInternet { throw SpotifyIssue.offline }
            catch URLError.networkConnectionLost { throw SpotifyIssue.offline }
            catch URLError.timedOut { throw SpotifyIssue.timeout }
            try Task.checkCancellation()
            switch response.status {
            case 200: return response.data
            case 401: throw SpotifyIssue.expired
            case 403: throw SpotifyIssue.permission
            case 404: throw SpotifyIssue.missing
            case 409: throw SpotifyIssue.conflict
            case 429:
                let body = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any]
                let error = body?["error"] as? [String: Any]
                if (error?["reason"] ?? body?["reason"]) as? String == "QUOTA_EXCEEDED" {
                    throw SpotifyIssue.quota(response.retryAfter)
                }
                guard attempt < 2, let delay = response.retryAfter, (0...30).contains(delay) else {
                    throw SpotifyIssue.limited(response.retryAfter)
                }
                try await sleep(Double(delay) + Double.random(in: 0.1...0.5))
            case 500...599 where attempt < 2:
                try await sleep(pow(2.0, Double(attempt)) + Double.random(in: 0...0.5))
            default: throw SpotifyIssue.unavailable
            }
        }
        throw SpotifyIssue.unavailable
    }

    func read(_ feed: Feed, account: ConnectedLibraryAccount, title: String, revision: String? = nil,
              progress: @Sendable (Int) -> Void = { _ in }) async throws -> ConnectedCollection {
        let path = "/v1/" + feed.path
        guard account.provider == .spotify, !account.stableAccountID.isEmpty,
              let first = URL(string: "https://api.spotify.com" + path + (feed == .artists ? "?type=artist&limit=50" : "?limit=50")) else {
            throw SpotifyIssue.configuration
        }
        if case .playlist(let id) = feed, SpotifyImporter.extractPlaylistId(from: "spotify:playlist:" + id) == nil {
            throw SpotifyIssue.malformed
        }
        var cursor: URL? = first
        var seen = Set<URL>()
        var rows: [ConnectedTrackOccurrence] = []
        var total: Int?
        while let url = cursor {
            guard url.scheme == "https", url.host == "api.spotify.com", url.user == nil, url.password == nil,
                  url.port == nil, url.path == path, url.fragment == nil,
                  seen.count < 1000, seen.insert(url).inserted else { throw SpotifyIssue.malformed }
            let data = try await request(url)
            guard var page = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw SpotifyIssue.malformed }
            if feed == .artists {
                guard let nested = page["artists"] as? [String: Any] else { throw SpotifyIssue.malformed }
                page = nested
            }
            guard let items = page["items"] as? [Any], let next = page["next"] else { throw SpotifyIssue.malformed }
            for key in ["offset", "total"] where page[key] != nil {
                guard let value = page[key] as? Int, value >= 0 else { throw SpotifyIssue.malformed }
            }
            if let offset = page["offset"] as? Int, offset != rows.count { throw SpotifyIssue.conflict }
            if let count = page["total"] as? Int {
                if let total, total != count { throw SpotifyIssue.conflict }
                total = count
            }
            for raw in items {
                try Task.checkCancellation()
                rows.append(try Self.decode(raw, feed: feed, index: rows.count))
            }
            progress(rows.count)
            if next is NSNull { cursor = nil }
            else {
                guard !items.isEmpty, let link = next as? String, let parsed = URL(string: link) else { throw SpotifyIssue.malformed }
                cursor = parsed
            }
        }
        try Task.checkCancellation()
        if feed == .playlists, Set(rows.compactMap(\.providerTrackID)).count != rows.count { throw SpotifyIssue.conflict }
        if let total, rows.count != total { throw SpotifyIssue.malformed }
        return ConnectedCollection(provider: .spotify, stableAccountID: account.stableAccountID,
            providerCollectionID: feed.path, title: title, revision: revision, occurrences: rows)
    }

    private static func decode(_ raw: Any, feed: Feed, index: Int) throws -> ConnectedTrackOccurrence {
        typealias Object = [String: Any]
        guard let wrapper = raw as? Object else { throw SpotifyIssue.malformed }
        let item: Any?
        switch feed {
        case .saved, .recent: item = wrapper["track"]
        case .albums: item = wrapper["album"]
        case .playlist: item = wrapper["item"] ?? wrapper["track"]
        default: item = wrapper
        }
        if case .playlist = feed, item is NSNull || wrapper["is_local"] as? Bool == true {
            return ConnectedTrackOccurrence(id: String(index), providerTrackID: nil, position: index,
                title: "Unavailable item", artist: "", duration: 0, isAvailable: false)
        }
        guard let object = item as? Object, let name = object["name"] as? String,
              let id = object["id"] as? String, !id.isEmpty, let type = object["type"] as? String,
              ["artist","album","playlist","track","episode"].contains(type) else { throw SpotifyIssue.malformed }
        switch feed {
        case .playlists: guard type == "playlist", SpotifyImporter.extractPlaylistId(from: "spotify:playlist:" + id) != nil else { throw SpotifyIssue.malformed }
        case .albums: guard type == "album" else { throw SpotifyIssue.malformed }
        case .artists, .topArtists: guard type == "artist" else { throw SpotifyIssue.malformed }
        case .playlist: guard type == "track" || type == "episode" else { throw SpotifyIssue.malformed }
        default: guard type == "track" else { throw SpotifyIssue.malformed }
        }
        let album = object["album"] as? Object
        let artists = object["artists"] as? [Object] ?? []
        let images = (object["images"] ?? album?["images"]) as? [Object]
        let restriction = (object["restrictions"] as? Object)?["reason"] as? String
        var row = ConnectedTrackOccurrence(id: "\(index):\(id)", providerTrackID: id, position: index,
            title: name, artist: artists.compactMap { $0["name"] as? String }.joined(separator: ", "),
            duration: (object["duration_ms"] as? Double ?? 0) / 1000,
            artworkURL: (images?.first?["url"] as? String).flatMap(URL.init(string:)),
            sourceURL: URL(string: "https://open.spotify.com/\(type)/\(id)"),
            isAvailable: restriction == nil && object["is_playable"] as? Bool != false)
        row.albumID = album?["id"] as? String
        row.artistIDs = artists.compactMap { $0["id"] as? String }
        row.explicit = object["explicit"] as? Bool
        row.restriction = restriction
        row.ownerID = (object["owner"] as? Object)?["id"] as? String
        row.collaborative = object["collaborative"] as? Bool
        row.snapshotID = object["snapshot_id"] as? String
        return row
    }
}

/// A coordinator owns exactly one account lifetime. Disconnect is terminal.
actor SpotifyRefresh {
    struct Status: Sendable {
        var attempted: Date
        var successful: Date?
        var issue: SpotifyIssue?
    }

    let account: ConnectedLibraryAccount
    private let store: ConnectedLibraryStore
    private let api: SpotifyLibrary
    private let extraFeeds: Bool
    private let committed: @Sendable (ConnectedCollection) async -> Void
    private var work: Task<Void, Error>?
    private var closed = false
    private(set) var statuses: [String: Status] = [:]

    init(accountID: String, store: ConnectedLibraryStore, api: SpotifyLibrary,
         extraFeeds: Bool = false, committed: @escaping @Sendable (ConnectedCollection) async -> Void = { _ in }) {
        self.extraFeeds = extraFeeds
        self.committed = committed
        account = ConnectedLibraryAccount(provider: .spotify, stableAccountID: accountID)
        self.store = store
        self.api = api
    }

    func refresh() async throws {
        try Task.checkCancellation()
        guard !closed else { throw SpotifyIssue.expired }
        if let work { return try await work.value }
        let task = Task { try await self.run() }
        work = task
        defer { work = nil }
        try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func run() async throws {
        var feeds: [(SpotifyLibrary.Feed, String)] = [(.saved, "Liked Songs"), (.albums, "Albums"),
                                                       (.artists, "Artists"), (.playlists, "Playlists")]
        if extraFeeds { feeds += [(.recent, "Recently played"), (.topTracks, "Top tracks"), (.topArtists, "Top artists")] }
        statuses = [:]
        for (feed, title) in feeds {
            guard let inventory = try await update(feed, title: title), feed == .playlists else { continue }
            let previous = await store.collections(for: account)
            let known = Dictionary(uniqueKeysWithValues: previous.map { ($0.providerCollectionID, $0) })
            var visible = Set<String>()
            for playlist in inventory.occurrences {
                try Task.checkCancellation()
                guard let id = playlist.providerTrackID else { throw SpotifyIssue.malformed }
                let items = SpotifyLibrary.Feed.playlist(id)
                visible.insert(items.path)
                if let revision = playlist.snapshotID, let existing = known[items.path],
                   revision == existing.revision, existing.title == playlist.title { continue }
                _ = try await update(items, title: playlist.title, revision: playlist.snapshotID)
            }
            try Task.checkCancellation()
            let current = await store.collections(for: account)
            let retained = current.filter { !$0.providerCollectionID.hasPrefix("playlists/") || visible.contains($0.providerCollectionID) }
            if retained.count != current.count {
                try Task.checkCancellation()
                try await store.replaceSnapshot(for: account, with: retained)
            }
        }
    }

    private func update(_ feed: SpotifyLibrary.Feed, title: String, revision: String? = nil) async throws -> ConnectedCollection? {
        try Task.checkCancellation()
        guard !closed else { throw CancellationError() }
        let previous = await store.collections(for: account).first { $0.providerCollectionID == feed.path }
        try Task.checkCancellation()
        statuses[feed.path] = Status(attempted: Date(), successful: previous?.fetchedAt)
        do {
            let result = try await api.read(feed, account: account, title: title, revision: revision)
            try Task.checkCancellation()
            guard !closed else { throw CancellationError() }
            try await store.commitCollection(result, for: account)
            try Task.checkCancellation()
            statuses[feed.path]?.successful = result.fetchedAt
            await committed(result)
            return result
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw CancellationError() }
            let issue = error as? SpotifyIssue ?? .unavailable
            statuses[feed.path]?.issue = issue
            switch issue {
            case .expired, .limited, .quota, .offline: throw issue
            default: return nil
            }
        }
    }

    func disconnect() async throws {
        closed = true
        work?.cancel()
        statuses = [:]
        try await store.purge(account: account)
    }
}
