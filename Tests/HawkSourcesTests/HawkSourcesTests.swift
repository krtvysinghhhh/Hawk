import XCTest
@testable import HawkSources
@testable import HawkCore

final class HawkSourcesTests: XCTestCase {

    private struct FixtureProvider: MusicSourceProvider {
        let sourceId: String
        var displayName: String { sourceId }
        var capabilities: Set<SourceCapability> { [.streamResolution] }
        func search(query: String, filter: SearchFilter) async throws -> [Song] { [] }
        func resolveStream(song: Song, qualityCeiling: AudioQuality) async throws -> SourceStream {
            SourceStream(url: URL(string: "https://example.invalid/\(sourceId)/\(song.id).m4a")!, sourceId: sourceId)
        }
    }

    func testResolverSeparatesProvidersWithIdenticalMetadata() async throws {
        let resolver = SourceResolver(providers: [FixtureProvider(sourceId: "one"), FixtureProvider(sourceId: "two")])
        let first = Song(id: "a", title: "Same", artist: "Same", sourceId: "one")
        let second = Song(id: "b", title: "Same", artist: "Same", sourceId: "two")
        let firstStream = try await resolver.resolve(song: first)
        let secondStream = try await resolver.resolve(song: second)
        XCTAssertEqual(firstStream.sourceId, "one")
        XCTAssertEqual(secondStream.sourceId, "two")
        XCTAssertNotEqual(firstStream.url, secondStream.url)
    }

    func testResolverPrefersLocalAndInvalidatesDeletedFile() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        try Data([1, 2, 3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let resolver = SourceResolver(providers: [FixtureProvider(sourceId: "one"), LocalLibrarySource()])
        let remote = Song(id: "a", title: "Same", artist: "Same", sourceId: "one")
        _ = try await resolver.resolve(song: remote)
        let local = remote.storedLocally(at: file, quality: .high)
        let localStream = try await resolver.resolve(song: local)
        XCTAssertEqual(localStream.url, file)
        try FileManager.default.removeItem(at: file)
        let fallback = try await resolver.resolve(song: local)
        XCTAssertFalse(fallback.url.isFileURL)
    }

    func testChunkedPlaylistFramingAndLimits() throws {
        XCTAssertEqual(try PinnedPlaylistFetcher.decodeChunks(Data("4\r\ntest\r\n0\r\n\r\n".utf8)), Data("test".utf8))
        XCTAssertThrowsError(try PinnedPlaylistFetcher.decodeChunks(Data("7fffffff\r\na\r\n0\r\n\r\n".utf8)))
        XCTAssertThrowsError(try PinnedPlaylistFetcher.decodeChunks(Data("4\r\nab\r\n".utf8)))
        XCTAssertThrowsError(try PinnedPlaylistFetcher.decodeChunks(Data("z\r\n".utf8)))
    }

    @MainActor func testOAuthRequiresExactRedirectIdentity() throws {
        let scheme = "com.googleusercontent.apps.123-abc"
        XCTAssertEqual(try GoogleMusicSyncManager.validateOAuthCallback(url: URL(string: "\(scheme):/oauth2callback?code=valid&state=expected")!, expectedState: "expected", allowedScheme: scheme), "valid")
        for callback in ["com.hawk.music:/oauth2callback", "\(scheme)://attacker/oauth2callback", "\(scheme):/"] {
            XCTAssertThrowsError(try GoogleMusicSyncManager.validateOAuthCallback(url: URL(string: callback + "?code=valid&state=expected")!, expectedState: "expected", allowedScheme: scheme))
        }
    }

    func testExactMatch() {
        let score = TrackMatcher.matchScore(
            titleA: "Starboy",
            artistA: "The Weeknd",
            durationA: 230.0,
            titleB: "Starboy",
            artistB: "The Weeknd",
            durationB: 231.0
        )
        XCTAssertGreaterThanOrEqual(score, 0.9)
    }

    func testDurationMismatch() {
        let score = TrackMatcher.matchScore(
            titleA: "Hotel California",
            artistA: "Eagles",
            durationA: 391.0,
            titleB: "Hotel California (Live Acoustic)",
            artistB: "Eagles",
            durationB: 450.0
        )
        XCTAssertLessThan(score, 0.7)
    }

    func testLocalLibrarySource() {
        let source = LocalLibrarySource()
        XCTAssertEqual(source.sourceId, "local")
        XCTAssertEqual(source.displayName, "Local Files")
    }

    func testEmptyMetadataNeverMatches() {
        XCTAssertEqual(TrackMatcher.matchScore(titleA: "", artistA: "", durationA: nil, titleB: "", artistB: "", durationB: nil), 0)
    }

    func testM3URejectsNonFiniteDuration() {
        let parsed = UniversalPlaylistImporter.parseM3U(content: "#EXTM3U\n#EXTINF:inf,Artist - Song\nhttps://example.com/song.mp3")
        XCTAssertEqual(parsed.tracks.first?.duration, 0)
    }

    func testProviderParsersDistinguishEmptyResultsFromMalformedResponses() throws {
        XCTAssertEqual(try JioSaavnSource().parseSearchResults(from: Data(#"{"results":[]}"#.utf8)), [])
        XCTAssertThrowsError(try JioSaavnSource().parseSearchResults(from: Data(#"{"error":"changed"}"#.utf8))) {
            XCTAssertEqual(ProviderSearchFailureKind.classify($0), .parsing)
        }

        let validEmptyYouTube = Data(#"{"contents":{"sectionListRenderer":{"contents":[]}}}"#.utf8)
        XCTAssertEqual(try YouTubeSource().parseSearchResults(from: validEmptyYouTube), [])
        XCTAssertThrowsError(try YouTubeSource().parseSearchResults(from: Data(#"{"error":"changed"}"#.utf8))) {
            XCTAssertEqual(ProviderSearchFailureKind.classify($0), .parsing)
        }
    }

    func testProviderFailureClassificationAndPriority() {
        XCTAssertEqual(ProviderSearchFailureKind.classify(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(ProviderSearchFailureKind.classify(URLError(.timedOut)), .timeout)
        XCTAssertEqual(ProviderSearchFailureKind.classify(HawkError.invalidResponse(401)), .authentication)
        XCTAssertEqual(ProviderSearchFailureKind.classify(HawkError.invalidResponse(503)), .server)
        XCTAssertEqual(ProviderSearchFailureKind.classify(HawkError.decodeError("fixture")), .parsing)
        XCTAssertEqual(ProviderSearchFailureKind.classifyCombined([.timeout, .offline]), .offline)
    }

    func testProviderSearchPreservesPartialResultsAndReportsTotalFailure() {
        let song = Song(id: "local", title: "Believer", artist: "Fixture")
        let partial = ProviderSearchSummary.merge(localSongs: [song], responses: [
            .failed(providerName: "YouTube Music", error: URLError(.timedOut)),
            .success(providerName: "JioSaavn", songs: [])
        ])
        XCTAssertEqual(partial.songs, [song])
        XCTAssertEqual(partial.failures.first?.kind, .timeout)

        let total = ProviderSearchSummary.merge(localSongs: [], responses: [
            .failed(providerName: "YouTube Music", error: HawkError.invalidResponse(503)),
            .failed(providerName: "JioSaavn", error: HawkError.decodeError("fixture"))
        ])
        XCTAssertTrue(total.songs.isEmpty)
        XCTAssertEqual(total.failures.map(\.kind), [.server, .parsing])
    }

    func testSearchRequestSequenceRejectsStaleResults() {
        var sequence = SearchRequestSequence()
        let first = sequence.begin()
        let second = sequence.begin()
        XCTAssertFalse(sequence.accepts(first))
        XCTAssertTrue(sequence.accepts(second))
    }
}
