import XCTest
import AVFoundation
import HawkSources
@testable import HawkPlayback
@testable import HawkCore

final class HawkPlaybackTests: XCTestCase {

    private struct DelayedProvider: MusicSourceProvider {
        let sourceId = "delayed"
        let displayName = "Fixture"
        let capabilities: Set<SourceCapability> = [.streamResolution]
        func search(query: String, filter: SearchFilter) async throws -> [Song] { [] }
        func resolveStream(song: Song, qualityCeiling: AudioQuality) async throws -> SourceStream {
            try await Task.sleep(for: .milliseconds(100))
            return SourceStream(url: URL(fileURLWithPath: "/tmp/hawk-missing-fixture-\(song.id).m4a"), sourceId: sourceId)
        }
    }

    func testPauseDuringResolutionCannotStartPlayback() async throws {
        let engine = HawkAudioEngine(resolver: SourceResolver(providers: [DelayedProvider()]))
        let song = Song(id: UUID().uuidString, title: "Delayed", artist: "Fixture", sourceId: "delayed")
        let play = Task { try await engine.play(song: song) }
        while await engine.activePlayRequestId == 0 { await Task.yield() }
        await engine.pause()
        try await play.value
        let state = await engine.playbackState
        let prepared = await engine.hasPreparedCurrentItem
        XCTAssertTrue(state.isPaused)
        XCTAssertFalse(prepared)
    }

    func testAudioTapProcessesChannelsIndependently() throws {
        let context = EqualizerTapContext()
        var format = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8,
            mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        context.prepare(format)
        let count = 4_800
        var samples = [Float](repeating: 0, count: count * 2)
        for frame in 0..<count { samples[frame * 2] = 0.1 * sin(2 * .pi * Float(frame) * 1000 / 48_000) }
        EqualizerParameters.shared.update(enabled: true, gains: [0, 0, 0, 0, 0, 6, 0, 0, 0, 0])
        defer { EqualizerParameters.shared.update(enabled: false, gains: Array(repeating: 0, count: 10)) }
        samples.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            context.process(&list, frames: count)
        }
        let left = stride(from: 1000, to: count, by: 1).map { samples[$0 * 2] }
        let rms = sqrt(left.reduce(Float(0)) { $0 + $1 * $1 } / Float(left.count))
        XCTAssertGreaterThan(rms, 0.12)
        XCTAssertTrue(stride(from: 1, to: samples.count, by: 2).allSatisfy { samples[$0] == 0 })
        XCTAssertTrue(samples.allSatisfy(\.isFinite))
        _ = format
    }

    func testQueueMutationInvariantsUnderLoad() async {
        let q = QueueManager()
        let songs = (0..<10_000).map { Song(id: "\($0 % 20)", title: "Track \($0)", artist: "A") }
        await q.setContext(songs: songs, startAt: 500)
        let active = await q.currentSong!.queueEntryId
        for index in 0..<100 {
            await q.playNext(song: songs[index])
            await q.addToQueue(song: songs[index])
            await q.toggleShuffle()
            let current = await q.currentSong
            XCTAssertEqual(current?.queueEntryId, active)
        }
        let timeline = await q.fullTimeline
        XCTAssertEqual(Set(timeline.map(\.queueEntryId)).count, timeline.count)
        let removed = timeline[700].queueEntryId
        await q.removeTrack(entryId: removed)
        await q.toggleShuffle()
        await q.toggleShuffle()
        let after = await q.fullTimeline
        XCTAssertFalse(after.contains { $0.queueEntryId == removed })
    }

    func testQueueTierPriority() async {
        let q = QueueManager()

        let contextTrack1 = Song(id: "c1", title: "Context 1", artist: "Artist A")
        let contextTrack2 = Song(id: "c2", title: "Context 2", artist: "Artist A")
        await q.setContext(songs: [contextTrack1, contextTrack2])

        let userTrack = Song(id: "u1", title: "User Pick", artist: "Artist B")
        await q.playNext(song: userTrack)

        let timeline = await q.fullTimeline
        XCTAssertEqual(timeline.count, 3)
        XCTAssertEqual(timeline[0].id, "c1")
        XCTAssertEqual(timeline[1].queueTier, .userQueue)
        XCTAssertEqual(timeline[1].id, "u1")
        let current = await q.currentSong
        let next = await q.next()
        XCTAssertEqual(current?.id, "c1")
        XCTAssertEqual(next?.id, "u1")
    }

    func testDuplicateOccurrencesAdvanceAndShufflePreservesCurrent() async {
        let q = QueueManager()
        let duplicate = Song(id: "same", title: "Same", artist: "Artist")
        await q.setContext(songs: [duplicate, duplicate, Song(id: "last", title: "Last", artist: "Artist")])
        let firstEntry = await q.currentSong?.queueEntryId
        await q.toggleShuffle()
        let shuffledCurrent = await q.currentSong
        let next = await q.next()
        XCTAssertEqual(shuffledCurrent?.queueEntryId, firstEntry)
        XCTAssertNotEqual(next?.queueEntryId, firstEntry)
    }

    func testRemovingCurrentReportsReplacement() async {
        let q = QueueManager()
        await q.setContext(songs: [Song(id: "a", title: "A", artist: "A"), Song(id: "b", title: "B", artist: "B")])
        let entry = await q.currentSong!.queueEntryId
        let result = await q.removeTrack(entryId: entry)
        XCTAssertTrue(result.removedCurrentEntry)
        XCTAssertEqual(result.newCurrentSong?.id, "b")
    }

    func testQueueNavigation() async {
        let q = QueueManager()
        let song1 = Song(id: "s1", title: "Song 1", artist: "A")
        let song2 = Song(id: "s2", title: "Song 2", artist: "A")

        await q.setContext(songs: [song1, song2])
        let curIdx = await q.currentIndex
        XCTAssertEqual(curIdx, 0)

        let nextSong = await q.next()
        XCTAssertEqual(nextSong?.id, "s2")
        let newIdx = await q.currentIndex
        XCTAssertEqual(newIdx, 1)

        let atEnd = await q.next()
        XCTAssertNil(atEnd)
    }

    func testPlaybackSessionRoundTripAndQueueRestore() async throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("hawk-session-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let entries = [
            Song(id: "duplicate", title: "First", artist: "Artist"),
            Song(id: "duplicate", title: "Second", artist: "Artist")
        ]
        let queue = QueueManager()
        await queue.setContext(songs: entries, startAt: 1)
        await queue.setRepeatMode(.all)
        let timeline = await queue.fullTimeline
        let snapshot = PlaybackSessionSnapshot(
            queue: timeline,
            currentEntryId: timeline[1].queueEntryId,
            position: 42.5,
            repeatMode: .all,
            isShuffleActive: false
        )
        let store = PlaybackSessionStore(fileURL: file)
        try await store.save(snapshot)
        let decoded = await store.load()
        XCTAssertEqual(decoded, snapshot)

        let restored = QueueManager()
        await restored.restore(from: try XCTUnwrap(decoded))
        let restoredCurrent = await restored.currentSong
        let restoredRepeat = await restored.repeatMode
        let restoredTimeline = await restored.fullTimeline
        XCTAssertEqual(restoredCurrent?.queueEntryId, timeline[1].queueEntryId)
        XCTAssertEqual(restoredRepeat, .all)
        XCTAssertEqual(restoredTimeline.map(\.queueEntryId), timeline.map(\.queueEntryId))
    }

    func testPlaybackSessionRejectsCorruption() async throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("hawk-corrupt-session-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("not-json".utf8).write(to: file)
        let store = PlaybackSessionStore(fileURL: file)
        let loaded = await store.load()
        XCTAssertNil(loaded)
    }

    @MainActor
    func testEqualizerPresets() {
        let eq = EqualizerManager()
        eq.applyPreset(.bassBooster)

        XCTAssertEqual(eq.currentPreset.name, "Bass Booster")
        XCTAssertEqual(eq.customGains[0], 6.0)
    }
}
