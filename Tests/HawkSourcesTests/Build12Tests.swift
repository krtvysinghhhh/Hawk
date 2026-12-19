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
}
