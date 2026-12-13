import XCTest
import HawkCore
@testable import HawkSources

final class ConnectedLibrariesTests: XCTestCase {
    actor FixtureAdapter: ConnectedLibraryAdapter {
        nonisolated let account: ConnectedLibraryAccount
        private var pages: [ConnectedLibraryPage]
        private let failureIndex: Int?
        private let delayNanoseconds: UInt64
        private var index = 0

        init(account: ConnectedLibraryAccount, pages: [ConnectedLibraryPage], failureIndex: Int? = nil, delayNanoseconds: UInt64 = 0) {
            self.account = account
            self.pages = pages
            self.failureIndex = failureIndex
            self.delayNanoseconds = delayNanoseconds
        }

        func fetchPage(cursor: String?) async throws -> ConnectedLibraryPage {
            if delayNanoseconds > 0 { try await Task.sleep(nanoseconds: delayNanoseconds) }
            if index == failureIndex { throw URLError(.timedOut) }
            defer { index += 1 }
            return pages[index]
        }
    }

    private func temporaryStore() -> ConnectedLibraryStore {
        ConnectedLibraryStore(storageURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    private func collection(account: ConnectedLibraryAccount, id: String = "playlist", revision: String? = nil, occurrences: [ConnectedTrackOccurrence]) -> ConnectedCollection {
        ConnectedCollection(provider: account.provider, stableAccountID: account.stableAccountID, providerCollectionID: id, title: id, revision: revision, occurrences: occurrences)
    }

    private func occurrence(_ id: String, position: Int, available: Bool = true) -> ConnectedTrackOccurrence {
        ConnectedTrackOccurrence(id: id, providerTrackID: id, position: position, title: id, artist: "Artist", duration: 180, isAvailable: available)
    }

    func testPaginationPublishesOnlyCompleteAuthoritativeSnapshot() async throws {
        let account = ConnectedLibraryAccount(provider: .youtube, stableAccountID: "one")
        let store = temporaryStore()
        let adapter = FixtureAdapter(account: account, pages: [
            .init(collections: [collection(account: account, id: "a", occurrences: [])], nextCursor: "next"),
            .init(collections: [collection(account: account, id: "b", occurrences: [])], nextCursor: nil)
        ])
        let result = try await ConnectedLibrarySyncEngine(store: store).sync(adapter: adapter)
        XCTAssertEqual(result.map(\.providerCollectionID), ["a", "b"])
        let stored = await store.collections(for: account)
        XCTAssertEqual(stored.map(\.providerCollectionID), ["a", "b"])
    }

    func testPartialFailurePreservesLastGoodSnapshot() async throws {
        let account = ConnectedLibraryAccount(provider: .youtube, stableAccountID: "one")
        let store = temporaryStore()
        let old = collection(account: account, id: "old", occurrences: [])
        try await store.replaceSnapshot(for: account, with: [old])
        let adapter = FixtureAdapter(account: account, pages: [
            .init(collections: [collection(account: account, id: "new", occurrences: [])], nextCursor: "next")
        ], failureIndex: 1)
        do { _ = try await ConnectedLibrarySyncEngine(store: store).sync(adapter: adapter); XCTFail("Expected failure") }
        catch { XCTAssertTrue(error is URLError) }
        let stored = await store.collections(for: account)
        XCTAssertEqual(stored.map(\.providerCollectionID), ["old"])
    }

    func testDuplicateOccurrencesAndOrderArePreserved() async throws {
        let account = ConnectedLibraryAccount(provider: .spotify, stableAccountID: "one")
        let store = temporaryStore()
        let list = collection(account: account, occurrences: [occurrence("same-a", position: 2), occurrence("other", position: 1), occurrence("same-b", position: 3)])
        try await store.replaceSnapshot(for: account, with: [list])
        let saved = await store.collections(for: account)[0]
        XCTAssertEqual(saved.occurrences.map(\.id), ["other", "same-a", "same-b"])
        XCTAssertEqual(saved.occurrences.count, 3)
    }

    func testIdempotentReplacementDoesNotDuplicateCollections() async throws {
        let account = ConnectedLibraryAccount(provider: .youtube, stableAccountID: "one")
        let store = temporaryStore()
        let value = collection(account: account, occurrences: [occurrence("1", position: 0)])
        try await store.replaceSnapshot(for: account, with: [value])
        try await store.replaceSnapshot(for: account, with: [value])
        let stored = await store.collections(for: account)
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored[0].occurrences.count, 1)
    }

    func testAccountIsolationAndScopedDisconnectCleanup() async throws {
        let store = temporaryStore()
        let first = ConnectedLibraryAccount(provider: .youtube, stableAccountID: "first")
        let second = ConnectedLibraryAccount(provider: .youtube, stableAccountID: "second")
        try await store.replaceSnapshot(for: first, with: [collection(account: first, id: "first", occurrences: [])])
        try await store.replaceSnapshot(for: second, with: [collection(account: second, id: "second", occurrences: [])])
        let engine = ConnectedLibrarySyncEngine(store: store)
        try await engine.disconnect(account: first, purge: true)
        let firstCollections = await store.collections(for: first)
        let secondCollections = await store.collections(for: second)
        XCTAssertTrue(firstCollections.isEmpty)
        XCTAssertEqual(secondCollections.count, 1)
    }

    func testLateResponseCannotRestoreDisconnectedData() async throws {
        let account = ConnectedLibraryAccount(provider: .youtube, stableAccountID: "one")
        let store = temporaryStore()
        let adapter = FixtureAdapter(account: account, pages: [.init(collections: [collection(account: account, occurrences: [])], nextCursor: nil)], delayNanoseconds: 80_000_000)
        let engine = ConnectedLibrarySyncEngine(store: store)
        let task = Task { try await engine.sync(adapter: adapter) }
        try await Task.sleep(nanoseconds: 10_000_000)
        try await engine.disconnect(account: account, purge: true)
        do { _ = try await task.value; XCTFail("Expected cancellation or disconnected result") }
        catch { }
        let stored = await store.collections(for: account)
        XCTAssertTrue(stored.isEmpty)
    }

    func testNonAuthoritativeAndPaginationLoopNeverReplaceSnapshot() async throws {
        let account = ConnectedLibraryAccount(provider: .youtube, stableAccountID: "one")
        let store = temporaryStore()
        let original = collection(account: account, id: "original", occurrences: [])
        try await store.replaceSnapshot(for: account, with: [original])
        let partial = FixtureAdapter(account: account, pages: [.init(collections: [], nextCursor: nil, isAuthoritative: false)])
        do { _ = try await ConnectedLibrarySyncEngine(store: store).sync(adapter: partial); XCTFail("Expected non-authoritative failure") }
        catch { XCTAssertEqual(error as? ConnectedLibrarySyncError, .nonAuthoritative) }
        let loop = FixtureAdapter(account: account, pages: [.init(collections: [], nextCursor: "same"), .init(collections: [], nextCursor: "same")])
        do { _ = try await ConnectedLibrarySyncEngine(store: store).sync(adapter: loop); XCTFail("Expected cursor loop") }
        catch { XCTAssertEqual(error as? ConnectedLibrarySyncError, .cursorLoop) }
        let stored = await store.collections(for: account)
        XCTAssertEqual(stored.first?.providerCollectionID, "original")
    }

    func testRecommendationRankingExcludesHiddenAndLimitsArtistRepeats() {
        func song(_ id: String, artist: String) -> Song { Song(id: id, title: id, artist: artist, duration: 180, sourceId: "local") }
        let values = [
            HawkRecommendationSignal(song: song("a", artist: "Same"), playCount: 10),
            HawkRecommendationSignal(song: song("b", artist: "Same"), playCount: 9),
            HawkRecommendationSignal(song: song("c", artist: "Same"), playCount: 8),
            HawkRecommendationSignal(song: song("d", artist: "Other"), playCount: 7),
            HawkRecommendationSignal(song: song("hidden", artist: "Hidden"), playCount: 100, isHidden: true)
        ]
        let ranked = HawkRecommendationEngine.rank(values)
        XCTAssertEqual(ranked.filter { $0.artist == "Same" }.count, 2)
        XCTAssertFalse(ranked.contains { $0.id == "hidden" })
    }

    func testUnavailableEntriesSurvivePersistence() async throws {
        let account = ConnectedLibraryAccount(provider: .spotify, stableAccountID: "one")
        let store = temporaryStore()
        try await store.replaceSnapshot(for: account, with: [collection(account: account, occurrences: [occurrence("gone", position: 0, available: false)])])
        let value = await store.collections(for: account)[0].occurrences[0]
        XCTAssertFalse(value.isAvailable)
    }

    @MainActor
    func testLikedMusicRequestUsesValidYouTubeParameterCombination() throws {
        let url = try XCTUnwrap(GoogleMusicSyncManager.likedMusicRequestURL(pageToken: "next token"))
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.first(where: { $0.name == "myRating" })?.value, "like")
        XCTAssertEqual(items.first(where: { $0.name == "maxResults" })?.value, "50")
        XCTAssertNil(items.first(where: { $0.name == "videoCategoryId" }))
        XCTAssertEqual(items.first(where: { $0.name == "pageToken" })?.value, "next token")
    }

    func testProviderFailuresClassifyAuthenticationAccessRateLimitAndOffline() {
        XCTAssertEqual(ConnectedLibraryFailure.classify(status: 401), .authenticationExpired)
        XCTAssertEqual(ConnectedLibraryFailure.classify(status: 403), .accessRestricted)
        XCTAssertEqual(ConnectedLibraryFailure.classify(status: 429, retryAfter: "12"), .rateLimited(retryAfter: 12))
        XCTAssertEqual(ConnectedLibraryFailure.classify(URLError(.notConnectedToInternet)), .offline)
    }

    func testMixedAccountAndDuplicateCollectionRollback() async throws {
        let a = ConnectedLibraryAccount(provider: .youtube, stableAccountID: "a")
        let b = ConnectedLibraryAccount(provider: .youtube, stableAccountID: "b")
        let store = temporaryStore()
        let original = collection(account: a, occurrences: [])
        try await store.replaceSnapshot(for: a, with: [original])
        for invalid in [[collection(account: b, occurrences: [])], [original, original]] {
            let adapter = FixtureAdapter(account: a, pages: [.init(collections: invalid, nextCursor: nil)])
            do {
                _ = try await ConnectedLibrarySyncEngine(store: store).sync(adapter: adapter)
                XCTFail("Invalid snapshot committed")
            } catch ConnectedLibrarySyncError.nonAuthoritative {}
            let snapshot = await store.collections(for: a)
            XCTAssertEqual(snapshot, [original])
        }
    }

    @MainActor
    func testGoogleCursorRejectsMalformedAndRepeatedTokens() throws {
        var visited = Set<String>()
        let page = ["nextPageToken": "abc"]
        XCTAssertEqual(try GoogleMusicSyncManager.nextCursor(page, visited: &visited), "abc")
        XCTAssertThrowsError(try GoogleMusicSyncManager.nextCursor(page, visited: &visited))
        XCTAssertThrowsError(try GoogleMusicSyncManager.nextCursor(["nextPageToken": 1], visited: &visited))
        XCTAssertNil(try GoogleMusicSyncManager.nextCursor([:], visited: &visited))
    }
}
