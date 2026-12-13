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
}
