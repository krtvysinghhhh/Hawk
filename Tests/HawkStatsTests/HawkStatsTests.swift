import XCTest
@testable import HawkStats
@testable import HawkCore

final class HawkStatsTests: XCTestCase {

    func testMonthRotationRetainsFailedWritesForRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("storage")
        try Data([1]).write(to: storage) // intentionally prevents directory creation
        let recorder = ListeningStatsRecorder(storageDirectory: storage)
        let song = Song(id: "month", title: "Month", artist: "A", duration: 2)
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23, minute: 59, second: 58))!
        await recorder.onSample(song: song, isPlaying: true, timestamp: start)
        await recorder.onSample(song: song, isPlaying: true, timestamp: start.addingTimeInterval(1))
        await recorder.onSample(song: song, isPlaying: true, timestamp: start.addingTimeInterval(2))
        let november = await recorder.getMonthlyReplay(monthKey: "2026-11")
        let december = await recorder.getMonthlyReplay(monthKey: "2026-12")
        XCTAssertEqual(november?.totalListeningSeconds, 1)
        XCTAssertEqual(december?.totalListeningSeconds, 1)
        try FileManager.default.removeItem(at: storage)
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        await recorder.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: storage.appendingPathComponent("2026-11.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: storage.appendingPathComponent("2026-12.json").path))
    }

    func testBucketSorting() {
        var bucket = MonthlyBucket(monthKey: "2026-11")

        bucket.tracks["t1"] = TrackPlayStat(songId: "t1", title: "Song 1", artist: "Artist A", playCount: 5)
        bucket.tracks["t2"] = TrackPlayStat(songId: "t2", title: "Song 2", artist: "Artist B", playCount: 15)

        bucket.artists["Artist A"] = ArtistPlayStat(name: "Artist A", playCount: 5)
        bucket.artists["Artist B"] = ArtistPlayStat(name: "Artist B", playCount: 15)

        let topTracks = bucket.topTracks
        XCTAssertEqual(topTracks.first?.songId, "t2")
        XCTAssertEqual(topTracks.first?.playCount, 15)

        let topArtists = bucket.topArtists
        XCTAssertEqual(topArtists.first?.name, "Artist B")
    }

    func testRecorderPause() async {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let recorder = ListeningStatsRecorder(storageDirectory: tempDir)

        let song = Song(id: "s_rec", title: "Test Song", artist: "Test Artist", duration: 180)

        // Sample when paused should not record time
        await recorder.onSample(song: song, isPlaying: false)
        let history = await recorder.getRecentlyPlayed()
        XCTAssertTrue(history.isEmpty)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM"
        let currentMonth = formatter.string(from: Date())

        let bucket = await recorder.getMonthlyReplay(monthKey: currentMonth)
        XCTAssertTrue(bucket == nil || bucket?.totalListeningSeconds == 0)
    }
}
