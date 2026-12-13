import HawkSecurity
import XCTest
import Foundation
@testable import HawkSources

final class SpotifyTests: XCTestCase {
    func testDisabledAndExactLinkParsing() {
        XCTAssertFalse(ConnectedLibraryReleasePolicy.spotifyAccountSyncEnabled)
        let id = "37i9dQZF1DXcBWIGoYBM5M"
        XCTAssertEqual(SpotifyImporter.extractPlaylistId(from: "https://open.spotify.com/playlist/\(id)?si=x"), id)
        XCTAssertNil(SpotifyImporter.extractPlaylistId(from: "spotify:playlist:bad"))
        XCTAssertNil(SpotifyImporter.extractPlaylistId(from: "https://example.org/playlist/\(id)"))
    }

    @MainActor
    func testPKCECallbackIsSingleUse() throws {
        let flow = try SpotifyAuthorization(clientID: "fixture", redirect: "hawk-test://callback")
        let url = try XCTUnwrap(URLComponents(url: flow.url, resolvingAgainstBaseURL: false))
        let state = try XCTUnwrap(url.queryItems?.first { $0.name == "state" }?.value)
        XCTAssertEqual(url.queryItems?.first { $0.name == "code_challenge_method" }?.value, "S256")
        let reply = try XCTUnwrap(URL(string: "hawk-test://callback?state=\(state)&code=fixture"))
        let request = try flow.consume(reply)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertThrowsError(try flow.consume(reply))
    }

    @MainActor
    func testRejectsWrongStateOrRoute() throws {
        XCTAssertThrowsError(try SpotifyAuthorization(clientID: "", redirect: "hawk-test://callback"))
        for route in ["hawk-test://other", "hawk-test://callback", "other://callback"] {
            let flow = try SpotifyAuthorization(clientID: "fixture", redirect: "hawk-test://callback")
            let reply = try XCTUnwrap(URL(string: "\(route)?code=fake&state=wrong"))
            XCTAssertThrowsError(try flow.consume(reply))
        }
    }

    private let account = ConnectedLibraryAccount(provider: .spotify, stableAccountID: "test")

    func testOverThousandAndOrder() async throws {
        let adapter = SpotifyLibrary(fetch: { url in
            let offset = Int(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "offset" })?.value ?? "0") ?? 0
            let count = min(50, 1001 - offset)
            let item = ["track": ["name":"Repeat","id":"same","type":"track"]]
            let next: Any = offset == 1000 ? NSNull() as Any : "https://api.spotify.com/v1/me/tracks?offset=\(offset+count)"
            let page: [String:Any] = ["items":Array(repeating:item,count:count),"total":1001,"offset":offset,"next":next]
            return .init(status: 200, data: try JSONSerialization.data(withJSONObject: page))
        })

        let result = try await adapter.read(.saved, account: account, title: "Likes")
        XCTAssertEqual(result.occurrences.map(\.position), Array(0...1000))
        XCTAssertEqual(Set(result.occurrences.map(\.id)).count, 1001)
    }

    func testNoPartialSuccess() async throws {
        for payload in [#"{}"#, #"{"items":[],"total":1,"next":null}"#, #"{"items":[{}],"next":null}"#,
                        #"{"items":[],"next":"https://example.org/"}"#] {
            let api = SpotifyLibrary(fetch: { _ in .init(status: 200, data: Data(payload.utf8)) })
            do { _ = try await api.read(.saved, account: account, title: "Likes"); XCTFail() }
            catch SpotifyIssue.malformed {}
        }
    }

    func testTypedErrors() async throws {
        let cases: [Int:SpotifyIssue] = [401:.expired,403:.permission,404:.missing,409:.conflict,429:.limited(90),503:.unavailable]
        for (code, expected) in cases {
            let api = SpotifyLibrary(fetch: { _ in .init(status: code, data: Data(), retryAfter: 90) }, sleep: { _ in })
            do { _ = try await api.read(.saved, account: account, title: "Likes"); XCTFail() }
            catch { XCTAssertEqual(error as? SpotifyIssue, expected) }
        }
    }

    func testPlaylistTombstones() async throws {
        let payload = #"{"items":[{"item":null},{"item":{"type":"track","name":"A","id":"a","explicit":true,"is_playable":false}}],"next":null}"#
        let api = SpotifyLibrary(fetch: { _ in .init(status: 200, data: Data(payload.utf8)) })
        let result = try await api.read(.playlist("37i9dQZF1DXcBWIGoYBM5M"), account: account, title: "Test")
        XCTAssertEqual(result.occurrences.map(\.isAvailable), [false,false])
        XCTAssertEqual(result.occurrences.last?.explicit, true)
    }

    actor Counter {
        var hits = 0
        func hit() { hits += 1 }
    }

    func testRefreshTokenSingleFlightAndDisconnect() async throws {
        let counter = Counter()
        let session = SpotifySession(accountID: "test", vault: KeychainStore(inMemoryOnly: true))
        try await session.save(.init(access: "old", refresh: "fixture", expiry: .distantPast))
        let renew: @Sendable (String) async throws -> SpotifyGrant = { _ in
            await counter.hit()
            return .init(access: "current", refresh: "fixture", expiry: .distantFuture)
        }
        async let first = session.access(renew: renew)
        async let second = session.access(renew: renew)
        let values = try await [first, second]
        XCTAssertEqual(values, ["current", "current"])
        let count = await counter.hits
        XCTAssertEqual(count, 1)
        try await session.disconnect()
        do { _ = try await session.access(renew: renew); XCTFail() }
        catch SpotifyIssue.expired {}
    }

    func testIndependentCommitAcrossFailureAndRestart() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ConnectedLibraryStore(storageURL: url)
        let id = "37i9dQZF1DXcBWIGoYBM5M"
        let prior = ConnectedCollection(provider: .spotify, stableAccountID: "test",
            providerCollectionID: "playlists/\(id)/items", title: "Previous", occurrences: [])
        try await store.replaceSnapshot(for: account, with: [prior])
        let api = SpotifyLibrary(fetch: { url in
            let json: String
            switch url.path {
            case "/v1/me/playlists":
                json = #"{"items":[{"name":"New","type":"playlist","id":"37i9dQZF1DXcBWIGoYBM5M"}],"next":null}"#
            case "/v1/me/following": json = #"{"artists":{"items":[],"next":null}}"#
            case "/v1/me/tracks", "/v1/me/albums": json = #"{"items":[],"next":null}"#
            default: return .init(status: 403, data: Data())
            }
            return .init(status: 200, data: Data(json.utf8))
        })
        let worker = SpotifyRefresh(accountID: "test", store: store, api: api)
        try await worker.refresh()
        try await worker.refresh()
        let values = await ConnectedLibraryStore(storageURL: url).collections(for: account)
        XCTAssertEqual(values.count, 5)
        XCTAssertTrue(values.contains { $0.title == "Previous" })
        let failure = await worker.statuses[prior.providerCollectionID]?.issue
        XCTAssertEqual(failure, .permission)
        try await worker.disconnect()
        let cleared = await store.collections(for: account)
        XCTAssertTrue(cleared.isEmpty)
    }

    func testCancellationAfterLastPageAndBeforePublication() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ConnectedLibraryStore(storageURL: url)
        let api = SpotifyLibrary(fetch: { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return .init(status: 200, data: Data(#"{"items":[],"next":null}"#.utf8))
        })
        let worker = SpotifyRefresh(accountID: "test", store: store, api: api)
        do { try await worker.refresh(); XCTFail() } catch is CancellationError {}
        let result = await store.collections(for: account)
        XCTAssertTrue(result.isEmpty)
    }

    func testQuotaAndNetworkErrors() async throws {
        for failure in [SpotifyIssue.quota(10), .offline, .timeout] {
            let api = SpotifyLibrary(fetch: { _ in
                if failure == .offline { throw URLError(.notConnectedToInternet) }
                if failure == .timeout { throw URLError(.timedOut) }
                return .init(status: 429, data: Data(#"{"error":{"reason":"QUOTA_EXCEEDED"}}"#.utf8), retryAfter: 10)
            })
            do { _ = try await api.read(.saved, account: account, title: "Likes"); XCTFail() }
            catch { XCTAssertEqual(error as? SpotifyIssue, failure) }
        }
    }

    func testGrantRotationAndRevocation() throws {
        let data = Data(#"{"access_token":"new","expires_in":3600,"token_type":"Bearer"}"#.utf8)
        let updated = try SpotifyGrant.decode(data, priorRefresh: "existing")
        XCTAssertEqual(updated.refresh, "existing")
        XCTAssertThrowsError(try SpotifyGrant.decode(Data(#"{"error":"invalid_grant"}"#.utf8)))
    }

    func testBuildTenOccurrenceDecodes() throws {
        let data = Data(#"{"id":"0","position":0,"title":"Old","artist":"Artist","duration":5,"isAvailable":true}"#.utf8)
        let value = try JSONDecoder().decode(ConnectedTrackOccurrence.self, from: data)
        XCTAssertEqual(value.title, "Old")
        XCTAssertNil(value.albumID)
    }
}
