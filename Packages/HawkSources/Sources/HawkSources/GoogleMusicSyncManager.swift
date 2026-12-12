import Foundation
import SwiftUI
import AuthenticationServices
import HawkCore
import HawkSecurity
import HawkNetworking

/// Manages Google OAuth 2.0 authentication with PKCE & state verification,
/// YouTube Music library synchronization, Keychain credential security, and incremental sync state.
@MainActor
@Observable
public final class GoogleMusicSyncManager: NSObject, ASWebAuthenticationPresentationContextProviding {
    public static let shared = GoogleMusicSyncManager()

    public private(set) var isConnected: Bool = false
    public private(set) var accountEmail: String?
    public private(set) var lastSyncDate: Date?
    public private(set) var isSyncing: Bool = false
    public private(set) var syncStatusMessage: String?
    public private(set) var syncedPlaylistsCount: Int = 0
    public private(set) var syncedSongsCount: Int = 0

    public var isAutoSyncEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "hawk_google_auto_sync") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "hawk_google_auto_sync") }
    }

    private let keychain = KeychainStore.shared
    private let httpClient = HawkHttpClient.shared
    private var webAuthenticationSession: ASWebAuthenticationSession?
    private var accountGeneration: UInt64 = 0
    private let engine = ConnectedLibrarySyncEngine()
    public private(set) var activeAccount: ConnectedLibraryAccount?
    private struct GoogleAdapter: ConnectedLibraryAdapter {
        let account: ConnectedLibraryAccount
        let load: @MainActor @Sendable () async throws -> [ConnectedCollection]
        func fetchPage(cursor: String?) async throws -> ConnectedLibraryPage {
            ConnectedLibraryPage(collections: try await load(), nextCursor: nil)
        }
    }
    private var authenticationContinuation: CheckedContinuation<Void, Error>?
    private var authenticationDeadline: Task<Void, Never>?
    private var tokenExchangeTask: Task<Void, Never>?

    private struct Credentials: Codable {
        let email: String
        let accessToken: String
        let refreshToken: String?
        let expiry: TimeInterval
        var subject: String? = nil
    }

    private func readCredentials() async throws -> Credentials? {
        let generation = accountGeneration
        if let data = try await keychain.read(key: "google_credentials_v1") {
            return try JSONDecoder().decode(Credentials.self, from: data)
        }
        guard let email = try await keychain.readString(key: "google_account_email"),
              let token = try await keychain.readString(key: "google_access_token") else { return nil }
        let refresh = try await keychain.readString(key: "google_refresh_token")
        let expiry = Double(try await keychain.readString(key: "google_token_expiry") ?? "0") ?? 0
        let migrated = Credentials(email: email, accessToken: token, refreshToken: refresh, expiry: expiry)
        guard generation == accountGeneration else { throw CancellationError() }
        try await keychain.save(key: "google_credentials_v1", data: JSONEncoder().encode(migrated))
        return migrated
    }

    private func finishAuthentication(_ result: Result<Void, Error>) {
        let continuation = authenticationContinuation
        authenticationContinuation = nil
        authenticationDeadline?.cancel()
        authenticationDeadline = nil
        webAuthenticationSession = nil
        continuation?.resume(with: result)
    }

    // Google OAuth 2.0 configuration
    private let scopes = [
        "https://www.googleapis.com/auth/userinfo.email",
        "https://www.googleapis.com/auth/youtube.readonly"
    ].joined(separator: " ")

    /// Represents the strict configuration and readiness state of Google OAuth in this build.
    public enum OAuthConfigurationState: Equatable, Sendable {
        case notConfigured
        case invalidFormat(reason: String)
        case schemeNotRegisteredInBuild(expectedScheme: String, registeredSchemes: [String])
        case ready(clientId: String, reversedScheme: String, redirectUri: String)
    }

    /// Internal test flag allowing unit tests in CLI/SPM environments to bypass iOS Bundle.main check.
    public static var bypassBundleSchemeCheckForTesting: Bool = false

    /// Resolves active Google OAuth Client ID with single authoritative configuration source:
    /// 1. User/Developer custom Client ID stored in UserDefaults (`hawk_google_client_id`).
    /// 2. Bundle Info.plist (`GoogleClientID` key).
    /// Returns nil if neither source is configured or if the value is empty/placeholder.
    public var configuredClientId: String? {
        if let custom = UserDefaults.standard.string(forKey: "hawk_google_client_id"),
           !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return custom.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let bundleId = Bundle.main.object(forInfoDictionaryKey: "GoogleClientID") as? String,
           !bundleId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return bundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    /// Specific errors encountered when validating a Google Cloud Client ID string.
    public enum ClientIdValidationError: Error, CustomStringConvertible, Sendable, Equatable {
        case empty
        case placeholderForbidden
        case missingGoogleSuffix
        case invalidPrefixFormat
        case missingNumericProjectNumber

        public var description: String {
            switch self {
            case .empty:
                return "Client ID cannot be empty."
            case .placeholderForbidden:
                return "Placeholder Client IDs are not permitted. A genuine Google Cloud iOS Client ID is required."
            case .missingGoogleSuffix:
                return "Google Client ID must end with '.apps.googleusercontent.com'."
            case .invalidPrefixFormat:
                return "Google Client ID prefix must follow '<project-number>-<client-hash>' format."
            case .missingNumericProjectNumber:
                return "Google Client ID must begin with a numeric Google Cloud project number."
            }
        }
    }

    /// Validates client ID format against genuine Google Cloud iOS OAuth patterns.
    public static func validateClientIdFormat(_ id: String) -> Result<String, ClientIdValidationError> {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return .failure(.empty)
        }
        let lower = trimmed.lowercased()
        if lower.contains("hawk-music-player") || lower.contains("placeholder") || lower.contains("your_client_id") || lower.contains("example") || lower.contains("dummy") {
            return .failure(.placeholderForbidden)
        }
        guard trimmed.hasSuffix(".apps.googleusercontent.com") else {
            return .failure(.missingGoogleSuffix)
        }
        let prefix = String(trimmed.dropLast(".apps.googleusercontent.com".count))
        guard prefix.contains("-") else {
            return .failure(.invalidPrefixFormat)
        }
        let parts = prefix.split(separator: "-", maxSplits: 1)
        guard let projectNumber = parts.first, CharacterSet.decimalDigits.isSuperset(of: CharacterSet(charactersIn: String(projectNumber))) else {
            return .failure(.missingNumericProjectNumber)
        }
        return .success(trimmed)
    }

    /// Returns URL schemes registered in the installed application's CFBundleURLTypes.
    public static func registeredBundleSchemes() -> [String] {
        guard let urlTypes = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] else {
            return []
        }
        var result: [String] = []
        for dict in urlTypes {
            if let schemes = dict["CFBundleURLSchemes"] as? [String] {
                result.append(contentsOf: schemes)
            }
        }
        return result
    }

    /// Verifies if a given scheme is registered in the compiled application bundle.
    public static func isSchemeRegisteredInBundle(_ scheme: String) -> Bool {
        let lower = scheme.lowercased()
        let registered = registeredBundleSchemes().map { $0.lowercased() }
        return registered.contains(lower)
    }

    /// Current validated configuration state for Google OAuth.
    public var configurationState: OAuthConfigurationState {
        guard let raw = configuredClientId, !raw.isEmpty else {
            return .notConfigured
        }
        switch Self.validateClientIdFormat(raw) {
        case .failure(let error):
            return .invalidFormat(reason: error.description)
        case .success(let validId):
            let scheme = Self.reversedScheme(for: validId)
            let isRegistered = Self.bypassBundleSchemeCheckForTesting || Self.isSchemeRegisteredInBundle(scheme)
            if isRegistered {
                return .ready(
                    clientId: validId,
                    reversedScheme: scheme,
                    redirectUri: Self.redirectUri(for: validId)
                )
            } else {
                return .schemeNotRegisteredInBuild(
                    expectedScheme: scheme,
                    registeredSchemes: Self.registeredBundleSchemes()
                )
            }
        }
    }

    /// Indicates whether a valid client ID is configured and its reversed scheme is registered in the build.
    public var isConfiguredAndReady: Bool {
        if case .ready = configurationState { return true }
        return false
    }

    /// Updates or clears custom Google Cloud OAuth Client ID in authoritative storage (UserDefaults).
    public func setCustomClientId(_ id: String?) {
        let cleaned = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cleaned = cleaned, !cleaned.isEmpty {
            UserDefaults.standard.set(cleaned, forKey: "hawk_google_client_id")
        } else {
            UserDefaults.standard.removeObject(forKey: "hawk_google_client_id")
        }
    }

    /// Derives standard Google iOS reversed Client ID scheme (RFC 8252) from Client ID.
    /// E.g. `123456-abc.apps.googleusercontent.com` -> `com.googleusercontent.apps.123456-abc`
    public static func reversedScheme(for clientId: String) -> String {
        let trimmed = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = ".apps.googleusercontent.com"
        if trimmed.hasSuffix(suffix) {
            let prefix = String(trimmed.dropLast(suffix.count))
            return "com.googleusercontent.apps.\(prefix)"
        }
        return "com.hawk.music"
    }

    /// Derives standard Google iOS OAuth 2.0 redirect URI from Client ID.
    public static func redirectUri(for clientId: String) -> String {
        let scheme = reversedScheme(for: clientId)
        return "\(scheme):/oauth2callback"
    }

    /// Maps Google OAuth 2.0 error codes to user-friendly, actionable diagnostic guidance.
    public static func mapOAuthError(code: String, description: String? = nil) -> String {
        switch code.lowercased() {
        case "invalid_client":
            return "Google OAuth Client ID is invalid or not found in Google Cloud Console. Please configure an authorized iOS Client ID for bundle identifier 'com.hawk.music'."
        case "deleted_client":
            return "The configured Google OAuth client has been deleted from Google Cloud Console. Please configure an active iOS Client ID."
        case "redirect_uri_mismatch":
            return "Google OAuth redirect URI mismatch. In Google Cloud Console, ensure the iOS client has bundle ID 'com.hawk.music' and redirect URI matching your reversed client ID."
        case "invalid_grant":
            return "Authorization code or refresh token has expired or been revoked (invalid_grant). Please sign in again."
        case "access_denied":
            return "Google sign-in was cancelled or access was denied by the user."
        case "invalid_scope":
            return "Requested OAuth scope is invalid. Ensure YouTube Data API v3 and Google userinfo scopes are enabled in Google Cloud Console."
        case "unauthorized_client":
            return "This OAuth client is unauthorized for the authorization code grant type. Verify your Google Cloud client is configured as an 'iOS' application."
        case "interaction_required":
            return "Google user interaction is required to complete authentication. Please sign in again."
        default:
            if let desc = description, !desc.isEmpty {
                return "Google authentication failed: \(desc) (\(code))"
            }
            return "Google authentication failed (\(code)). Please try again."
        }
    }

    public override init() {
        super.init()
        loadPersistedState()
    }

    private func loadPersistedState() {
        Task { [weak self] in
            guard let self = self else { return }
            let generation = self.accountGeneration
            let credentials = try? await self.readCredentials()
            guard generation == self.accountGeneration else { return }
            let email = credentials?.email
            let token = credentials?.accessToken

            if let email = email, let token = token, !token.isEmpty {
                self.accountEmail = email
                self.activeAccount = credentials?.subject.map { ConnectedLibraryAccount(provider: .youtube, stableAccountID: $0) }
                self.isConnected = true
            } else {
                self.isConnected = false
            }

            let lastTime = UserDefaults.standard.double(forKey: "hawk_google_last_sync_timestamp")
            if lastTime > 0, self.activeAccount != nil {
                self.lastSyncDate = Date(timeIntervalSince1970: lastTime)
            }
        }
    }

    // MARK: - ASWebAuthenticationPresentationContextProviding
    public func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if os(iOS)
        if let windowScene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
           let keyWindow = windowScene.windows.first(where: { $0.isKeyWindow }) {
            return keyWindow
        }
        return UIWindow()
        #else
        return ASPresentationAnchor()
        #endif
    }

    // MARK: - OAuth 2.0 Callback Validation (Public for Testing)
    /// Validates an incoming OAuth 2.0 callback URL against state, redirect scheme, path, and error conditions.
    public static func validateOAuthCallback(url: URL, expectedState: String, allowedScheme: String? = nil) throws -> String {
        guard url.user == nil, url.password == nil, url.port == nil, url.fragment == nil, !expectedState.isEmpty else {
            throw HawkError.authRequired("Invalid OAuth callback identity")
        }
        guard let scheme = url.scheme?.lowercased() else {
            throw HawkError.authRequired("OAuth callback missing URL scheme")
        }

        if let expected = allowedScheme?.lowercased() {
            guard scheme == expected else {
                throw HawkError.authRequired("Invalid OAuth callback URL scheme: '\(scheme)'. Expected: '\(expected)'.")
            }
        } else {
            let isGoogleScheme = scheme.starts(with: "com.googleusercontent.apps.")
            let isHawkScheme = scheme == "com.hawk.music"
            guard isGoogleScheme || isHawkScheme else {
                throw HawkError.authRequired("Invalid OAuth callback URL scheme: \(scheme)")
            }
        }

        guard url.host == nil || url.host?.isEmpty == true else {
            throw HawkError.authRequired("Invalid OAuth callback authority")
        }
        let path = url.path
        if path != "/oauth2callback" {
            throw HawkError.authRequired("Invalid OAuth callback URL path: '\(path)'. Expected '/oauth2callback'")
        }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []
        for name in ["state", "code", "error"] {
            guard queryItems.filter({ $0.name == name }).count <= 1 else {
                throw HawkError.authRequired("Duplicate OAuth callback parameter: \(name)")
            }
        }

        // Check for error parameters (e.g. invalid_client, access_denied, redirect_uri_mismatch)
        if let err = queryItems.first(where: { $0.name == "error" })?.value {
            let desc = queryItems.first(where: { $0.name == "error_description" })?.value
            let actionableMessage = mapOAuthError(code: err, description: desc)
            throw HawkError.authRequired(actionableMessage)
        }

        // Validate state token to prevent CSRF
        guard let returnedState = queryItems.first(where: { $0.name == "state" })?.value, !returnedState.isEmpty else {
            throw HawkError.authRequired("OAuth state parameter missing from callback")
        }

        guard returnedState == expectedState else {
            throw HawkError.authRequired("OAuth state mismatch: potential CSRF detected")
        }

        // Validate authorization code
        guard let code = queryItems.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw HawkError.authRequired("Authorization code missing in callback")
        }

        return code
    }

    // MARK: - Authentication
    public func startGoogleSignIn() async throws {
        guard authenticationContinuation == nil else { throw HawkError.authRequired("Sign-in is already in progress") }
        guard case .ready(let activeClientId, let activeReversedScheme, let activeRedirectUri) = configurationState else {
            switch configurationState {
            case .notConfigured:
                throw HawkError.authRequired("Google Cloud iOS Client ID is not configured. Please open Settings and configure an authorized iOS Client ID.")
            case .invalidFormat(let reason):
                throw HawkError.authRequired("Invalid Google Client ID: \(reason)")
            case .schemeNotRegisteredInBuild(let expectedScheme, let registered):
                let regList = registered.isEmpty ? "None" : registered.joined(separator: ", ")
                throw HawkError.authRequired("Reversed scheme '\(expectedScheme)' is not registered in this installed build's Info.plist (Registered: [\(regList)]). Rebuilding HAWK with this Client ID in project.yml is required for iOS URL scheme routing.")
            case .ready:
                break
            }
            return
        }

        // Prepare PKCE code verifier and challenge (RFC 7636)
        let verifier = try Self.generateCodeVerifier()
        let challenge = Self.generateCodeChallenge(from: verifier)
        // Cryptographic state parameter to prevent CSRF / session fixation
        let stateToken = try Self.generateStateToken()

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: activeClientId),
            URLQueryItem(name: "redirect_uri", value: activeRedirectUri),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: stateToken),
            URLQueryItem(name: "prompt", value: "select_account")
        ]

        guard let authURL = components.url else {
            throw HawkError.networkError("Invalid Google authorization URL")
        }

        return try await withTaskCancellationHandler {
          try await withCheckedThrowingContinuation { continuation in
            self.authenticationContinuation = continuation
            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: activeReversedScheme
            ) { [weak self] callbackURL, error in
                guard let self = self else {
                    continuation.resume(throwing: HawkError.authRequired("Session deallocated"))
                    return
                }

                self.webAuthenticationSession = nil
                if let error = error {
                    let nsError = error as NSError
                    if nsError.domain == ASWebAuthenticationSessionErrorDomain &&
                        nsError.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        self.finishAuthentication(.failure(HawkError.authRequired("Google sign-in was cancelled by the user.")))
                    } else {
                        self.finishAuthentication(.failure(HawkError.authRequired(error.localizedDescription)))
                    }
                    return
                }

                guard let callbackURL = callbackURL else {
                    self.finishAuthentication(.failure(HawkError.authRequired("Callback URL missing")))
                    return
                }

                do {
                    let code = try Self.validateOAuthCallback(
                        url: callbackURL,
                        expectedState: stateToken,
                        allowedScheme: activeReversedScheme
                    )
                    self.tokenExchangeTask = Task {
                        do {
                            try await self.exchangeCodeForTokens(
                                code: code,
                                verifier: verifier,
                                clientId: activeClientId,
                                redirectUri: activeRedirectUri
                            )
                            self.finishAuthentication(.success(()))
                        } catch {
                            self.finishAuthentication(.failure(error))
                        }
                    }
                } catch {
                    self.finishAuthentication(.failure(error))
                }
            }

            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.webAuthenticationSession = session
            guard session.start() else {
                self.webAuthenticationSession = nil
                self.finishAuthentication(.failure(HawkError.authRequired("Unable to start the system authentication session")))
                return
            }
            self.authenticationDeadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(180)) } catch { return }
                self?.webAuthenticationSession?.cancel()
                self?.tokenExchangeTask?.cancel()
                self?.finishAuthentication(.failure(HawkError.authRequired("Sign-in timed out. Please try again.")))
            }
          }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.webAuthenticationSession?.cancel()
                self?.tokenExchangeTask?.cancel()
                self?.finishAuthentication(.failure(CancellationError()))
            }
        }
    }

    /// Direct authentication with manual Google Token / Cookie for development & power users.
    public func connectWithToken(
        email: String,
        accessToken: String,
        refreshToken: String? = nil,
        expiresIn: TimeInterval = 3600, subject: String? = nil
    ) async throws {
        accountGeneration &+= 1
        let generation = accountGeneration
        let expiryTimestamp = Date().addingTimeInterval(expiresIn).timeIntervalSince1970
        let credentials = Credentials(email: email, accessToken: accessToken, refreshToken: refreshToken, expiry: expiryTimestamp, subject: subject)
        try await keychain.save(key: "google_credentials_v1", data: JSONEncoder().encode(credentials))
        guard generation == accountGeneration else { throw CancellationError() }

        if let old = activeAccount, old.stableAccountID != subject {
            try await engine.disconnect(account: old, purge: true)
            guard generation == accountGeneration else { throw CancellationError() }
        }
        activeAccount = subject.map { ConnectedLibraryAccount(provider: .youtube, stableAccountID: $0) }
        lastSyncDate = nil
        UserDefaults.standard.removeObject(forKey: "hawk_google_last_sync_timestamp")
        isSyncing = false
        self.accountEmail = email
        self.isConnected = true
        self.syncStatusMessage = "Connected as \(email)"
    }

    public func disconnect() async {
        let disconnectedAccount = activeAccount
        activeAccount = nil
        isConnected = false
        UserDefaults.standard.removeObject(forKey: "hawk_google_last_sync_timestamp")
        accountGeneration &+= 1
        tokenExchangeTask?.cancel()
        webAuthenticationSession?.cancel()
        finishAuthentication(.failure(CancellationError()))
        webAuthenticationSession = nil
        var deletionErrors: [String] = []
        for key in ["google_credentials_v1", "google_account_email", "google_access_token", "google_refresh_token", "google_token_expiry", "yt_cookie"] {
            do { try await keychain.delete(key: key) }
            catch { deletionErrors.append(error.localizedDescription) }
        }
        if let disconnectedAccount {
            do { try await engine.disconnect(account: disconnectedAccount, purge: true) }
            catch { deletionErrors.append("provider snapshot: \(error.localizedDescription)") }
        }

        self.accountEmail = nil
        self.isConnected = false
        self.isSyncing = false
        self.lastSyncDate = nil
        self.syncedPlaylistsCount = 0
        self.syncedSongsCount = 0
        self.syncStatusMessage = deletionErrors.isEmpty ? nil : "Disconnected, but credential cleanup reported: \(deletionErrors.joined(separator: "; "))"
    }

    /// Validates access token and transparently refreshes it via refresh_token if expired.
    public func getValidAccessToken() async throws -> String {
        let generation = accountGeneration
        guard let credentials = try await readCredentials(), !credentials.accessToken.isEmpty else {
            throw HawkError.authRequired("Not connected to Google")
        }

        let token = credentials.accessToken
        let expiryTimestamp = credentials.expiry
        let now = Date().timeIntervalSince1970

        // If token has at least 60 seconds of validity remaining, return it
        if expiryTimestamp > (now + 60) {
            return token
        }

        // Token is expired or expiring imminently -> refresh
        guard let refreshToken = credentials.refreshToken, !refreshToken.isEmpty else {
            if expiryTimestamp > now {
                return token
            }
            throw HawkError.authRequired("Google session expired. Please sign in again.")
        }

        guard let tokenURL = URL(string: "https://oauth2.googleapis.com/token") else {
            throw HawkError.networkError("Invalid token URL")
        }

        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        guard let activeClientId = configuredClientId, !activeClientId.isEmpty else {
            throw HawkError.authRequired("Cannot refresh token: Google OAuth Client ID is not configured.")
        }

        let bodyParams = [
            "client_id": activeClientId,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ]

        let bodyString = Self.formEncoded(bodyParams)
        request.httpBody = bodyString.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard generation == accountGeneration else { throw CancellationError() }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw HawkError.networkError("Token refresh server returned invalid response")
        }

        if httpResponse.statusCode == 400 || httpResponse.statusCode == 401 {
            let errorJson = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let errStr = errorJson?["error"] as? String ?? "token_refresh_failed"
            let errDesc = errorJson?["error_description"] as? String
            if errStr == "invalid_grant" {
                // User revoked access from their Google account
                await disconnect()
                throw HawkError.authRequired("Google access has been revoked or expired (invalid_grant). Please reconnect your account.")
            }
            let actionableMessage = Self.mapOAuthError(code: errStr, description: errDesc)
            throw HawkError.authRequired("Token refresh failed: \(actionableMessage)")
        }

        guard (200...299).contains(httpResponse.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let newAccessToken = json["access_token"] as? String else {
            throw HawkError.authRequired("Token refresh failed. Please sign in again.")
        }

        let expiresIn = json["expires_in"] as? Double ?? 3600
        let newExpiry = Date().addingTimeInterval(expiresIn).timeIntervalSince1970
        let refreshed = Credentials(email: credentials.email, accessToken: newAccessToken, refreshToken: json["refresh_token"] as? String ?? credentials.refreshToken, expiry: newExpiry, subject: credentials.subject)
        try await keychain.save(key: "google_credentials_v1", data: JSONEncoder().encode(refreshed))
        guard generation == accountGeneration else { throw CancellationError() }

        return newAccessToken
    }

    private func exchangeCodeForTokens(
        code: String,
        verifier: String,
        clientId: String? = nil,
        redirectUri: String? = nil
    ) async throws {
        let generation = accountGeneration
        guard let tokenURL = URL(string: "https://oauth2.googleapis.com/token") else {
            throw HawkError.networkError("Invalid token URL")
        }

        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        guard let activeClientId = clientId ?? configuredClientId, !activeClientId.isEmpty else {
            throw HawkError.authRequired("Cannot exchange authorization code: Google OAuth Client ID is not configured.")
        }
        let activeRedirectUri = redirectUri ?? Self.redirectUri(for: activeClientId)

        let bodyParams = [
            "code": code,
            "client_id": activeClientId,
            "redirect_uri": activeRedirectUri,
            "grant_type": "authorization_code",
            "code_verifier": verifier
        ]

        let bodyString = Self.formEncoded(bodyParams)
        request.httpBody = bodyString.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw HawkError.networkError("Token exchange server returned invalid response")
        }

        if httpResponse.statusCode == 400 || httpResponse.statusCode == 401 {
            let errorJson = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let errStr = errorJson?["error"] as? String ?? "token_exchange_failed"
            let errDesc = errorJson?["error_description"] as? String
            let actionableMessage = Self.mapOAuthError(code: errStr, description: errDesc)
            throw HawkError.authRequired("Token exchange failed: \(actionableMessage)")
        }

        guard (200...299).contains(httpResponse.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String else {
            throw HawkError.networkError("Token exchange failed")
        }

        let refreshToken = json["refresh_token"] as? String
        let expiresIn = json["expires_in"] as? Double ?? 3600
        guard let profile = try await fetchProfile(accessToken: accessToken) else { throw HawkError.networkError("Google identity unavailable") }
        try Task.checkCancellation()
        guard generation == accountGeneration else { throw CancellationError() }
        try await connectWithToken(email: profile.email, accessToken: accessToken, refreshToken: refreshToken, expiresIn: expiresIn, subject: profile.id)
        await syncNow()
    }

    private func fetchProfile(accessToken: String) async throws -> (email: String, id: String)? {
        guard let url = URL(string: "https://www.googleapis.com/oauth2/v2/userinfo") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["id"] as? String, !id.isEmpty, let email = json["email"] as? String else {
            return nil
        }
        return (email, id)
    }

    // MARK: - YouTube Music Library Synchronisation (Music-Only Scope & Robust Pagination)
    public func syncNow() async {
        guard !isSyncing else { return }
        guard isConnected else {
            syncStatusMessage = "Not connected to Google"
            return
        }

        let generation = accountGeneration
        isSyncing = true
        syncStatusMessage = "Syncing YouTube Music library..."

        defer { if generation == accountGeneration { isSyncing = false } }
        do {
            let token = try await getValidAccessToken()
            guard generation == accountGeneration, isConnected else { throw CancellationError() }
            if activeAccount == nil {
                guard let profile = try await fetchProfile(accessToken: token),
                      var credentials = try await readCredentials(),
                      credentials.accessToken == token, generation == accountGeneration else { throw CancellationError() }
                credentials.subject = profile.id
                try await keychain.save(key: "google_credentials_v1", data: JSONEncoder().encode(credentials))
                guard generation == accountGeneration else { throw CancellationError() }
                activeAccount = ConnectedLibraryAccount(provider: .youtube, stableAccountID: profile.id)
            }
            guard let account = activeAccount else { throw CancellationError() }
            let result = try await engine.sync(adapter: GoogleAdapter(account: account) { [self] in
                try await self.fetchSnapshot(token: token, generation: generation, stableAccountID: account.stableAccountID)
            })
            guard generation == accountGeneration, isConnected else { return }
            syncedPlaylistsCount = result.filter { $0.providerCollectionID != "liked-music" }.count
            syncedSongsCount = result.reduce(0) { $0 + $1.occurrences.count }
            lastSyncDate = Date()
            UserDefaults.standard.set(lastSyncDate?.timeIntervalSince1970, forKey: "hawk_google_last_sync_timestamp")
            syncStatusMessage = "Sync complete: \(syncedPlaylistsCount) playlists, \(syncedSongsCount) entries."
        } catch {
            guard generation == accountGeneration else { return }
            if error as? ConnectedLibrarySyncError == .paginationLimit {
                syncStatusMessage = "Partial results at the provider limit. Previous library retained."
            } else if ConnectedLibraryFailure.classify(error) == .offline {
                syncStatusMessage = "Offline. Previous library retained."
            } else {
                syncStatusMessage = "Sync incomplete. Previous library retained. " + error.localizedDescription
            }
        }
    }

    private func fetchSnapshot(token: String, generation: UInt64, stableAccountID: String) async throws -> [ConnectedCollection] {
        // 1. Fetch User Playlists with Pagination
        let playlists = try await fetchUserMusicPlaylists(accessToken: token)

        var stagedCollections: [ConnectedCollection] = []

        for p in playlists {
            guard generation == accountGeneration, isConnected else { throw CancellationError() }
            let fetchedPlaylist = try await fetchPlaylistMusicTracks(playlistId: p.id, accessToken: token)
            try Task.checkCancellation()
            stagedCollections.append(ConnectedCollection(
                provider: .youtube,
                stableAccountID: stableAccountID,
                providerCollectionID: p.id,
                title: p.title,
                sourceURL: URL(string: "https://www.youtube.com/playlist?list=\(p.id)"),
                occurrences: fetchedPlaylist.occurrences
            ))
        }

        // 2. Fetch Liked Music Tracks (Strict Category: Music)
        let likedTracks = try await fetchLikedMusic(accessToken: token)
        try Task.checkCancellation()
        stagedCollections.append(ConnectedCollection(
            provider: .youtube,
            stableAccountID: stableAccountID,
            providerCollectionID: "liked-music",
            title: "YouTube Likes (Music)",
            sourceURL: URL(string: "https://www.youtube.com/playlist?list=LL"),
            occurrences: likedTracks.enumerated().map { index, song in
                ConnectedTrackOccurrence(
                    id: "liked:\(index):\(song.id)",
                    providerTrackID: song.id,
                    position: index,
                    title: song.title,
                    artist: song.artist,
                    duration: song.duration,
                    artworkURL: song.artworkURL,
                    sourceURL: URL(string: "https://www.youtube.com/watch?v=\(song.id)")
                )
            }
        ))

        guard generation == accountGeneration, isConnected else { throw CancellationError() }
        return stagedCollections
    }

    /// Refreshes only when connected, enabled, and the last successful snapshot is stale.
    @discardableResult
    public func refreshIfStale(maxAge: TimeInterval = 6 * 60 * 60) async -> Bool {
        guard isConnected, isAutoSyncEnabled, !isSyncing else { return true }
        if let lastSyncDate, Date().timeIntervalSince(lastSyncDate) < maxAge { return true }
        let previous = lastSyncDate
        await syncNow()
        return lastSyncDate != nil && lastSyncDate != previous
    }

    private func fetchUserMusicPlaylists(accessToken: String) async throws -> [(id: String, title: String)] {
        var playlists: [(id: String, title: String)] = []
        var nextPageToken: String? = nil
        var visited = Set<String>()
        var pageCount = 0
        let maxPages = 100 // explicit safety ceiling; truncation is an error

        repeat {
            try Task.checkCancellation()
            pageCount += 1
            var urlString = "https://www.googleapis.com/youtube/v3/playlists?part=snippet,contentDetails&mine=true&maxResults=50"
            if let token = nextPageToken {
                urlString += "&pageToken=\(token)"
            }
            guard let url = URL(string: urlString) else { throw HawkError.networkError("Invalid Google playlists page URL") }

            var req = URLRequest(url: url)
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw HawkError.networkError("Invalid Google playlists response") }

            if http.statusCode == 403 {
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                if let errorObj = json?["error"] as? [String: Any],
                   let errors = errorObj["errors"] as? [[String: Any]],
                   let reason = errors.first?["reason"] as? String,
                   reason == "quotaExceeded" || reason == "rateLimitExceeded" {
                    throw HawkError.networkError("YouTube API daily quota exceeded (10,000 units/day). Sync will resume after quota resets.")
                }
                throw HawkError.invalidResponse(http.statusCode)
            }

            guard (200...299).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["items"] as? [[String: Any]] else {
                throw HawkError.invalidResponse(http.statusCode)
            }

            for item in items {
                guard let id = item["id"] as? String,
                      let snippet = item["snippet"] as? [String: Any],
                      let title = snippet["title"] as? String else { throw ConnectedLibrarySyncError.nonAuthoritative }
                playlists.append((id: id, title: "YT Music: \(title)"))
            }

            nextPageToken = try Self.nextCursor(json, visited: &visited)
        } while nextPageToken != nil && pageCount < maxPages

        if nextPageToken != nil { throw HawkError.networkError("Google playlists exceeded the safe pagination ceiling") }

        return playlists
    }

    private func fetchPlaylistMusicTracks(playlistId: String, accessToken: String) async throws -> (songs: [Song], occurrences: [ConnectedTrackOccurrence]) {
        var songs: [Song] = []
        var occurrences: [ConnectedTrackOccurrence] = []
        var nextPageToken: String? = nil
        var visited = Set<String>()
        var pageCount = 0
        let maxPages = 100

        repeat {
            try Task.checkCancellation()
            pageCount += 1
            var urlString = "https://www.googleapis.com/youtube/v3/playlistItems?part=snippet,contentDetails&playlistId=\(playlistId)&maxResults=50"
            if let token = nextPageToken {
                urlString += "&pageToken=\(token)"
            }
            guard let url = URL(string: urlString) else { throw HawkError.networkError("Invalid Google playlist-items page URL") }

            var req = URLRequest(url: url)
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw HawkError.networkError("Invalid Google playlist-items response") }

            if http.statusCode == 403 {
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                if let errorObj = json?["error"] as? [String: Any],
                   let errors = errorObj["errors"] as? [[String: Any]],
                   let reason = errors.first?["reason"] as? String,
                   reason == "quotaExceeded" || reason == "rateLimitExceeded" {
                    throw HawkError.networkError("YouTube API daily quota exceeded (10,000 units/day). Sync will resume after quota resets.")
                }
                throw HawkError.invalidResponse(http.statusCode)
            }

            guard (200...299).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["items"] as? [[String: Any]] else {
                throw HawkError.invalidResponse(http.statusCode)
            }

            for item in items {
                guard let snippet = item["snippet"] as? [String: Any] else { throw ConnectedLibrarySyncError.nonAuthoritative }
                let title = snippet["title"] as? String ?? "Unavailable item"
                let position = snippet["position"] as? Int ?? occurrences.count
                let occurrenceID = item["id"] as? String ?? "\(playlistId):\(position)"
                let contentDetails = item["contentDetails"] as? [String: Any]
                guard title != "Private video", title != "Deleted video",
                      let videoId = contentDetails?["videoId"] as? String else {
                    occurrences.append(ConnectedTrackOccurrence(
                        id: occurrenceID,
                        providerTrackID: contentDetails?["videoId"] as? String,
                        position: position,
                        title: title,
                        artist: "Unavailable",
                        duration: 0,
                        isAvailable: false
                    ))
                    continue
                }

                let channelTitle = snippet["videoOwnerChannelTitle"] as? String ?? snippet["channelTitle"] as? String ?? "Unknown Artist"
                let artist = channelTitle.replacingOccurrences(of: " - Topic", with: "").trimmingCharacters(in: .whitespaces)

                // Multi-factor confidence classification: reject podcasts and non-music videos
                let classificationResult = MusicClassificationService.classify(
                    title: title,
                    channelOrArtist: channelTitle,
                    duration: 210
                )

                guard classificationResult.classification.isPlayableSong else {
                    continue
                }

                var artworkURL: URL?
                if let thumbs = snippet["thumbnails"] as? [String: Any],
                   let high = thumbs["high"] as? [String: Any],
                   let urlStr = high["url"] as? String {
                    artworkURL = URL(string: urlStr)
                }

                let song = Song(
                    id: videoId,
                    title: title,
                    artist: artist,
                    duration: 210,
                    artworkURL: artworkURL,
                    sourceId: "youtube"
                )
                songs.append(song)
                occurrences.append(ConnectedTrackOccurrence(
                    id: occurrenceID,
                    providerTrackID: videoId,
                    position: position,
                    title: title,
                    artist: artist,
                    duration: song.duration,
                    artworkURL: artworkURL,
                    sourceURL: URL(string: "https://www.youtube.com/watch?v=\(videoId)")
                ))
            }

            nextPageToken = try Self.nextCursor(json, visited: &visited)
        } while nextPageToken != nil && pageCount < maxPages

        if nextPageToken != nil { throw HawkError.networkError("Google playlist exceeded the safe pagination ceiling") }

        return (songs, occurrences)
    }

    static func nextCursor(_ json: [String: Any], visited: inout Set<String>) throws -> String? {
        guard let raw = json["nextPageToken"] else { return nil }
        guard let token = raw as? String, !token.isEmpty else { throw ConnectedLibrarySyncError.nonAuthoritative }
        guard visited.insert(token).inserted else { throw ConnectedLibrarySyncError.cursorLoop }
        return token
    }

    private func fetchLikedMusic(accessToken: String) async throws -> [Song] {
        var rawCount = 0
        var songs: [Song] = []
        var nextPageToken: String? = nil
        var visited = Set<String>()
        var pageCount = 0
        let maxPages = 100

        repeat {
            try Task.checkCancellation()
            pageCount += 1
            guard let url = Self.likedMusicRequestURL(pageToken: nextPageToken) else { throw HawkError.networkError("Invalid Google liked-music page URL") }

            var req = URLRequest(url: url)
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw HawkError.networkError("Invalid Google liked-music response") }

            if http.statusCode == 403 {
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                if let errorObj = json?["error"] as? [String: Any],
                   let errors = errorObj["errors"] as? [[String: Any]],
                   let reason = errors.first?["reason"] as? String,
                   reason == "quotaExceeded" || reason == "rateLimitExceeded" {
                    throw HawkError.networkError("YouTube API daily quota exceeded (10,000 units/day). Sync will resume after quota resets.")
                }
                throw HawkError.invalidResponse(http.statusCode)
            }

            guard (200...299).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["items"] as? [[String: Any]] else {
                throw HawkError.invalidResponse(http.statusCode)
            }

            rawCount += items.count
            guard rawCount < 1_000 else { throw ConnectedLibrarySyncError.paginationLimit }
            for item in items {
                guard let id = item["id"] as? String,
                      let snippet = item["snippet"] as? [String: Any],
                      let title = snippet["title"] as? String else { throw ConnectedLibrarySyncError.nonAuthoritative }

                let channelTitle = snippet["channelTitle"] as? String ?? "Unknown Artist"
                let artist = channelTitle.replacingOccurrences(of: " - Topic", with: "").trimmingCharacters(in: .whitespaces)

                let classificationResult = MusicClassificationService.classify(
                    title: title,
                    channelOrArtist: channelTitle,
                    duration: 210,
                    categoryId: snippet["categoryId"] as? String
                )

                guard classificationResult.classification.isPlayableSong else {
                    continue
                }

                var artworkURL: URL?
                if let thumbs = snippet["thumbnails"] as? [String: Any],
                   let high = thumbs["high"] as? [String: Any],
                   let urlStr = high["url"] as? String {
                    artworkURL = URL(string: urlStr)
                }

                let song = Song(
                    id: id,
                    title: title,
                    artist: artist,
                    duration: 210,
                    artworkURL: artworkURL,
                    sourceId: "youtube"
                )
                songs.append(song)
            }

            nextPageToken = try Self.nextCursor(json, visited: &visited)
        } while nextPageToken != nil && pageCount < maxPages

        if nextPageToken != nil { throw HawkError.networkError("Google liked music exceeded the safe pagination ceiling") }

        return songs
    }

    /// `videoCategoryId` is intentionally absent: YouTube only permits that filter with `chart`, not `myRating`.
    public static func likedMusicRequestURL(pageToken: String?) -> URL? {
        var components = URLComponents(string: "https://www.googleapis.com/youtube/v3/videos")
        components?.queryItems = [
            URLQueryItem(name: "part", value: "snippet,contentDetails"),
            URLQueryItem(name: "myRating", value: "like"),
            URLQueryItem(name: "maxResults", value: "50")
        ]
        if let pageToken { components?.queryItems?.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        return components?.url
    }

    // MARK: - PKCE Cryptography Helpers (RFC 7636)
    public static func generateCodeVerifier() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw HawkError.authRequired("Secure random generation failed (OSStatus \(status))")
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func generateCodeChallenge(from verifier: String) -> String {
        guard let data = verifier.data(using: .utf8) else { return verifier }
        let digest = CryptoUtils.sha256(data: data)
        return digest.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func generateStateToken() throws -> String {
        try generateCodeVerifier()
    }

    private static func formEncoded(_ parameters: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return parameters.sorted(by: { $0.key < $1.key }).map {
            let key = $0.key.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            let value = $0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return "\(key)=\(value)"
        }.joined(separator: "&")
    }
}
