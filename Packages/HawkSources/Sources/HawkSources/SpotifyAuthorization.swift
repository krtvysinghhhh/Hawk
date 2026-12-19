import Foundation
import HawkSecurity

enum SpotifyIssue: Error, Equatable, Sendable {
    case configuration, invalidCallback, cancelled, expired, permission, missing, conflict
    case limited(Int?), quota(Int?), offline, timeout, unavailable, malformed
}

/// One object per consent attempt. The verifier is consumed even on rejection.
@MainActor
final class SpotifyAuthorization {
    nonisolated static let scopes = ["user-library-read", "playlist-read-private", "playlist-read-collaborative", "user-follow-read"]
    nonisolated static let optionalScopes = ["user-top-read", "user-read-recently-played"]
    let url: URL
    private let redirect: String
    private let clientID: String
    private var pending: (state: String, verifier: String)?

    init(clientID: String, redirect: String, includeHistory: Bool = false) throws {
        guard !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let callback = URLComponents(string: redirect),
              let scheme = callback.scheme, [SpotifyConfiguration.scheme, "hawk-test"].contains(scheme),
              redirect == scheme + "://callback" else { throw SpotifyIssue.configuration }
        self.redirect = redirect
        self.clientID = clientID
        let state = try GoogleMusicSyncManager.generateStateToken()
        let verifier = try GoogleMusicSyncManager.generateCodeVerifier()
        pending = (state, verifier)
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "accounts.spotify.com"
        parts.path = "/authorize"
        parts.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "scope", value: (Self.scopes + (includeHistory ? Self.optionalScopes : [])).joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: GoogleMusicSyncManager.generateCodeChallenge(from: verifier))
        ]
        guard let url = parts.url else { throw SpotifyIssue.configuration }
        self.url = url
    }

    func cancel() { pending = nil }

    func consume(_ callback: URL) throws -> URLRequest {
        defer { cancel() }
        guard let pending, callback.absoluteString.hasPrefix(redirect + "?"),
              callback.fragment == nil,
              let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems,
              Set(items.map(\.name)).count == items.count,
              items.first(where: { $0.name == "state" })?.value == pending.state else {
            throw SpotifyIssue.invalidCallback
        }
        if items.contains(where: { $0.name == "error" }) { throw SpotifyIssue.cancelled }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw SpotifyIssue.invalidCallback
        }
        return try Self.tokenRequest(["client_id": clientID, "grant_type": "authorization_code",
                                      "code": code, "redirect_uri": redirect, "code_verifier": pending.verifier])
    }

    nonisolated static func tokenRequest(_ fields: [String: String]) throws -> URLRequest {
        guard let endpoint = URL(string: "https://accounts.spotify.com/api/token") else { throw SpotifyIssue.configuration }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        return request
    }
}

struct SpotifyGrant: Codable, Sendable {
    let access: String
    let refresh: String
    let expiry: Date
}

/// Per-account credential boundary. No shared mutable token between accounts.
actor SpotifySession {
    private let vault: KeychainStore
    private let key: String
    private var renewal: Task<SpotifyGrant, Error>?
    private var closed = false

    init(accountID: String, vault: KeychainStore) {
        self.key = "spotify.v1." + accountID
        self.vault = vault
    }

    func save(_ grant: SpotifyGrant) async throws {
        guard !closed else { throw SpotifyIssue.expired }
        try await vault.save(key: key, data: JSONEncoder().encode(grant))
        guard !closed else { throw SpotifyIssue.expired }
    }

    func access(renew: @escaping @Sendable (String) async throws -> SpotifyGrant) async throws -> String {
        guard !closed else { throw SpotifyIssue.expired }
        if let renewal {
            let value = try await renewal.value
            guard !closed else { throw SpotifyIssue.expired }
            return value.access
        }
        let task = Task<SpotifyGrant, Error> {
            guard let bytes = try await vault.read(key: key), !closed else { throw SpotifyIssue.expired }
            let grant = try JSONDecoder().decode(SpotifyGrant.self, from: bytes)
            if grant.expiry.timeIntervalSinceNow > 60 { return grant }
            let next = try await renew(grant.refresh)
            try Task.checkCancellation()
            try await save(next)
            return next
        }
        renewal = task
        defer { renewal = nil }
        let value = try await task.value
        guard !closed else { throw SpotifyIssue.expired }
        return value.access
    }

    func disconnect() async throws {
        closed = true
        renewal?.cancel()
        try await vault.delete(key: key)
    }
}

/// A shipping capability cannot be unlocked by changing defaults or entering a client ID.
public enum SpotifyConfiguration {
    static let scheme = "com.hawk.music.spotify"
    static let redirect = scheme + "://callback"
    static var client: String? {
        guard ConnectedLibraryReleasePolicy.spotifyAccountSyncEnabled,
              let id = Bundle.main.object(forInfoDictionaryKey: "SpotifyClientID") as? String,
              id.count == 32, id.allSatisfy({ $0.isHexDigit }),
              let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]],
              types.contains(where: { ($0["CFBundleURLSchemes"] as? [String])?.contains(scheme) == true })
        else { return nil }
        return id
    }
    public static var diagnostic: String {
        guard ConnectedLibraryReleasePolicy.spotifyAccountSyncEnabled else {
            return "Disabled in this build. Mixed-service use requires independent approval."
        }
        return client == nil ? "Missing OAuth client or callback." : "Read-only access."
    }
}

extension SpotifyGrant {
    static func decode(_ data: Data, priorRefresh: String? = nil, now: Date = Date()) throws -> SpotifyGrant {
        guard let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = body["access_token"] as? String, !access.isEmpty,
              let refresh = (body["refresh_token"] as? String) ?? priorRefresh, !refresh.isEmpty,
              let seconds = body["expires_in"] as? Int, seconds > 0,
              (body["token_type"] as? String)?.lowercased() == "bearer" else { throw SpotifyIssue.expired }
        return SpotifyGrant(access: access, refresh: refresh, expiry: now.addingTimeInterval(Double(seconds)))
    }
}
