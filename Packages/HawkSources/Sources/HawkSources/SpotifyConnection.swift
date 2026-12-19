import Foundation
import AuthenticationServices
import Observation
import HawkSecurity

/// Never forward OAuth credentials or provider queries to redirect targets.
final class ProviderTransport: NSObject, URLSessionTaskDelegate, Sendable {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        return URLSession(configuration: config, delegate: ProviderTransport(), delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              ["accounts.spotify.com", "api.spotify.com", "www.googleapis.com", "oauth2.googleapis.com"].contains(url.host ?? "")
        else { throw URLError(.badURL) }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse, response.url == url, data.count <= 8_388_608 else {
            throw URLError(.badServerResponse)
        }
        return (data, response)
    }
}

enum SpotifyHTTP {
    static func exchange(_ request: URLRequest, prior: String? = nil, history: Bool = false) async throws -> SpotifyGrant {
        guard SpotifyConfiguration.client != nil else { throw SpotifyIssue.configuration }
        let (data, response) = try await ProviderTransport.send(request)
        guard response.statusCode == 200 else {
            if response.statusCode == 400 || response.statusCode == 401 { throw SpotifyIssue.expired }
            throw SpotifyIssue.unavailable
        }
        return try validatedGrant(data, prior: prior, history: history)
    }

    static func validatedGrant(_ data: Data, prior: String?, history: Bool) throws -> SpotifyGrant {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let wanted = SpotifyAuthorization.scopes + (history ? SpotifyAuthorization.optionalScopes : [])
        if let scopes = object?["scope"] as? String {
            guard Set(wanted).isSubset(of: Set(scopes.split(separator: " ").map(String.init))) else { throw SpotifyIssue.permission }
        } else if prior == nil { throw SpotifyIssue.permission }
        return try SpotifyGrant.decode(data, priorRefresh: prior)
    }

    static func get(_ url: URL, bearer: String) async throws -> SpotifyLibrary.Reply {
        guard SpotifyConfiguration.client != nil, url.host == "api.spotify.com", url.path.hasPrefix("/v1/") else {
            throw SpotifyIssue.configuration
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
        let (data, response) = try await ProviderTransport.send(request)
        return .init(status: response.statusCode, data: data,
                     retryAfter: response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init))
    }
}

@MainActor @Observable
public final class SpotifyConnection {
    public static let shared = SpotifyConnection()
    public var available: Bool { SpotifyConfiguration.client != nil }
    public private(set) var account: ConnectedLibraryAccount?
    public private(set) var collections: [ConnectedCollection] = []
    public private(set) var message: String?
    public private(set) var busy = false
    public private(set) var authorizing = false
    public private(set) var lastSuccess: Date?
    public var automatic: Bool {
        get { UserDefaults.standard.object(forKey: "hawk_spotify_auto_sync") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "hawk_spotify_auto_sync") }
    }
    private struct Selection: Codable { let id: String; let history: Bool }
    private let pointer = "spotify.current.v1"
    private var worker: SpotifyRefresh?
    private var credentials: SpotifySession?
    private var browser: ASWebAuthenticationSession?
    private var generation = UUID()
    private var retryAt: Date?
    private var pending: CheckedContinuation<URL, Error>?
    private init() {}

    private func authorize(_ flow: SpotifyAuthorization) async throws -> URL {
        let ticket = generation
        defer { browser = nil; authorizing = false; pending = nil }
        authorizing = true
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                pending = continuation
                let session = ASWebAuthenticationSession(url: flow.url, callbackURLScheme: SpotifyConfiguration.scheme) { [weak self] url, _ in
                    Task { @MainActor in
                        guard let self, ticket == self.generation else { return }
                        let waiter = self.pending
                        self.pending = nil
                        if let url { waiter?.resume(returning: url) }
                        else { waiter?.resume(throwing: SpotifyIssue.cancelled) }
                    }
                }
                browser = session
                session.presentationContextProvider = GoogleMusicSyncManager.shared
                session.prefersEphemeralWebBrowserSession = true
                if !session.start() { pending = nil; continuation.resume(throwing: SpotifyIssue.configuration) }
            }
        } onCancel: { Task { @MainActor in if self.generation == ticket { self.cancelConsent() } } }
    }

    public func cancelConsent() {
        let waiter = pending
        pending = nil
        browser?.cancel()
        waiter?.resume(throwing: SpotifyIssue.cancelled)
    }

    public func connect(history: Bool) async {
        guard !busy, let client = SpotifyConfiguration.client else { return }
        busy = true
        generation = UUID()
        defer { busy = false }
        do {
            let flow = try SpotifyAuthorization(clientID: client, redirect: SpotifyConfiguration.redirect, includeHistory: history)
            let url = try await authorize(flow)
            let grant = try await SpotifyHTTP.exchange(flow.consume(url), history: history)
            guard let profile = URL(string: "https://api.spotify.com/v1/me") else { throw SpotifyIssue.configuration }
            let response = try await SpotifyHTTP.get(profile, bearer: grant.access)
            guard response.status == 200, let object = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
                  let id = object["id"] as? String, !id.isEmpty else { throw SpotifyIssue.permission }
            try Task.checkCancellation()
            // No destructive switch until the user has explicitly disconnected the previous account.
            if let account, account.stableAccountID != id {
                message = "Disconnect your current Spotify account before switching."
                return
            }
            let selection = Selection(id: id, history: history)
            let session = SpotifySession(accountID: id, vault: .shared)
            try await session.save(grant)
            do { try await KeychainStore.shared.save(key: pointer, data: JSONEncoder().encode(selection)) }
            catch { try? await session.disconnect(); throw error }
            try await attach(selection, session: session, client: client)
            await update()
        } catch { report(error) }
    }

    private func attach(_ selection: Selection, session: SpotifySession, client: String) async throws {
        let identity = ConnectedLibraryAccount(provider: .spotify, stableAccountID: selection.id)
        let cache = await ConnectedLibraryStore.shared.collections(for: identity)
        let active = cache.filter { selection.history || !["me/top/tracks", "me/top/artists", "me/player/recently-played"].contains($0.providerCollectionID) }
        if active.count != cache.count { try await ConnectedLibraryStore.shared.replaceSnapshot(for: identity, with: active) }
        credentials = session
        account = identity
        collections = active
        let api = SpotifyLibrary(fetch: { url in
            let token = try await session.access { refresh in
                let request = try SpotifyAuthorization.tokenRequest(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": client])
                return try await SpotifyHTTP.exchange(request, prior: refresh, history: selection.history)
            }
            try Task.checkCancellation()
            return try await SpotifyHTTP.get(url, bearer: token)
        })
        worker = SpotifyRefresh(accountID: selection.id, store: .shared, api: api, extraFeeds: selection.history) { [weak self] item in
            await self?.display(item)
        }
    }

    private func display(_ item: ConnectedCollection) {
        guard item.stableAccountID == account?.stableAccountID else { return }
        collections.removeAll { $0.id == item.id }
        collections.append(item)
        message = "Updated \(item.title) · \(item.occurrences.count) items"
    }

    @discardableResult public func refresh(automaticTrigger: Bool = true) async -> Bool {
        guard let client = SpotifyConfiguration.client else { return true }
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            if account == nil {
                guard let bytes = try await KeychainStore.shared.read(key: pointer) else { return true }
                let selection = try JSONDecoder().decode(Selection.self, from: bytes)
                try await attach(selection, session: SpotifySession(accountID: selection.id, vault: .shared), client: client)
            }
            if automaticTrigger && (!automatic || (lastSuccess?.timeIntervalSinceNow ?? -.infinity) > -21600) { return true }
            if let retryAt, retryAt > Date() { return false }
            let previous = lastSuccess
            await update()
            return previous != lastSuccess
        } catch { report(error); return false }
    }

    private func update() async {
        guard let worker, let account else { return }
        let ticket = generation
        message = "Syncing Spotify…"
        do {
            try await worker.refresh()
            let statuses = await worker.statuses
            let current = await ConnectedLibraryStore.shared.collections(for: account)
            guard ticket == generation else { return }
            collections = current
            if let failure = statuses.values.compactMap(\.issue).first { report(failure); return }
            lastSuccess = Date()
            retryAt = nil
            message = "Sync complete"
        } catch { if ticket == generation { report(error) } }
    }

    private func report(_ error: Error) {
        switch error as? SpotifyIssue {
        case .limited(let seconds), .quota(let seconds):
            retryAt = Date().addingTimeInterval(Double(max(1, seconds ?? 60)))
            message = "Rate limited. Retry after " + (retryAt?.formatted() ?? "a short wait")
        case .cancelled: message = "Sign-in cancelled"
        case .expired: message = "Authorization expired. Reconnect Spotify."
        case .offline: message = "Offline. Showing saved collections."
        case .permission: message = "Access restricted. Review Spotify permissions."
        case .timeout: message = "Spotify timed out. Try again."
        default: message = "Incomplete sync. Last valid collections retained."
        }
    }

    public func disconnect() async {
        guard !authorizing, let worker, let credentials else { return }
        generation = UUID()
        busy = true
        defer { busy = false }
        collections = []
        account = nil
        lastSuccess = nil
        retryAt = nil
        do {
            try await worker.disconnect()
            try await credentials.disconnect()
            try await KeychainStore.shared.delete(key: pointer)
            self.worker = nil
            self.credentials = nil
            message = "Disconnected. Manage app access in Spotify to revoke authorization."
        } catch { message = "Cleanup incomplete. Retry disconnect before connecting again." }
    }
}
