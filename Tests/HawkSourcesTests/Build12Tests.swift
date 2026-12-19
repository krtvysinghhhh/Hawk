import XCTest
import HawkCore
@testable import HawkSources

final class Build12Tests: XCTestCase {
    func testNoProviderSignalsOrRepeatedRecommendations() {
        let local = Song(id: "a", title: "Example", artist: "Local", sourceId: "local")
        let remote = Song(id: "b", title: "Provider", artist: "Remote", sourceId: "spotify")
        let ranked = HawkRecommendationEngine.rank([local, remote, local].map { .init(song: $0, playCount: 1) })
        XCTAssertEqual(ranked.map(\.id), ["a"])
    }

    func testM3UCatalogRoundTripAndSafeMetadata() {
        let song = Song(id: "a", title: "A\n#EXTINF:2,Injected", artist: "Artist")
        let text = UniversalPlaylistImporter.exportToM3U8(playlist: Playlist(title: "Test", songs: [song, song]))
        XCTAssertFalse(text.contains("\n#EXTINF:2,Injected"))
        XCTAssertEqual(UniversalPlaylistImporter.parseM3U(content: text).tracks.count, 2)
    }

    func testUnadornedM3UUsesBasename() {
        let result = UniversalPlaylistImporter.parseM3U(content: "Disc/Example.mp3\nDisc/Example.mp3")
        XCTAssertEqual(result.tracks.map(\.title), ["Example", "Example"])
    }

    func testUnknownStoreSchemaCannotBeOverwritten() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bytes = Data(#"{"schemaVersion":999,"collectionsByAccount":{}}"#.utf8)
        try bytes.write(to: url)
        let store = ConnectedLibraryStore(storageURL: url)
        do {
            try await store.replaceSnapshot(for: .init(provider: .youtube, stableAccountID: "test"), with: [])
            XCTFail("Unexpected overwrite")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    @MainActor
    func testRejectInsecureAuthorizationConfiguration() {
        XCTAssertThrowsError(try SpotifyAuthorization(clientID: "   ", redirect: "hawk-test://callback"))
        XCTAssertThrowsError(try SpotifyAuthorization(clientID: "fixture", redirect: "file://callback"))
    }

    func testMalformedTotalDoesNotAuthorizeEmptySnapshot() async throws {
        let api = SpotifyLibrary(fetch: { _ in .init(status: 200, data: Data(#"{"items":[],"total":"1","next":null}"#.utf8)) })
        do {
            _ = try await api.read(.saved, account: .init(provider: .spotify, stableAccountID: "a"), title: "Likes")
            XCTFail("Malformed total accepted")
        } catch SpotifyIssue.malformed {}
    }

    func testPortablePlaylistHidesPathsAndURLs() throws {
        let song = Song(id: "file:///private/sample", title: "Ä", artist: "曲",
                        localFileURL: URL(fileURLWithPath: "/private/a.mp3"), mediaUri: "https://example.org/a?private")
        let playlist = Playlist(title: "Test", songs: [song, song])
        let bytes = try UniversalPlaylistImporter.exportToJSON(playlist: playlist)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("private"))
        XCTAssertFalse(UniversalPlaylistImporter.exportToM3U8(playlist: playlist).contains("private"))
        XCTAssertEqual(try UniversalPlaylistImporter.parseJSON(data: bytes).songs.map(\.artist), ["曲", "曲"])
    }

    func testOrderedLocalMatchAtScale() throws {
        for size in [1000, 5000, 10000] {
            let songs = (0..<size).map { Song(id: String($0), title: "S\($0)", artist: "À") }
            let rows = songs.reversed().map { ($0.title, "a", 0.0) }
            let start = Date()
            let result = try UniversalPlaylistImporter.matchLocal(rows, title: "Synthetic", catalog: songs)
            print("Fixture local match \(size) rows \(Date().timeIntervalSince(start) * 1000) ms")
            XCTAssertEqual(result.matchedTracks.map(\.id), songs.reversed().map(\.id))
        }
    }

    func testInsufficientSpotifyScopes() throws {
        let data = Data(#"{"scope":"user-library-read","access_token":"a","refresh_token":"b","expires_in":3600,"token_type":"Bearer"}"#.utf8)
        XCTAssertThrowsError(try SpotifyHTTP.validatedGrant(data, prior: nil, history: false))
        XCTAssertNil(SpotifyConfiguration.client)
    }
}
