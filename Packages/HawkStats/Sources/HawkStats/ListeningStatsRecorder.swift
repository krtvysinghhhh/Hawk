import Foundation
import HawkCore

/// Actor recording authentic wall-clock listening statistics, persistent history, and generating monthly Replay recaps.
public actor ListeningStatsRecorder {
    public static let shared = ListeningStatsRecorder()

    private let storageDirectory: URL
    private let recentlyPlayedURL: URL
    private var currentSongId: String?
    private var currentSong: Song?
    private var lastSampleTimestamp: Date?
    private var currentTrackListenedSeconds: Double = 0
    private var playCountRegistered: Bool = false
    private var recentlyPlayedRegistered = false
    private var lastFlushDate = Date.distantPast
    private var isDirty = false
    public private(set) var lastPersistenceError: String?
    private var lastPlaybackPosition: TimeInterval?
    private let flushInterval: TimeInterval = 10

    private var activeBucket: MonthlyBucket?
    private var pendingBuckets: [String: MonthlyBucket] = [:]
    private var recentlyPlayed: [Song] = []

    public init(storageDirectory: URL? = nil) {
        let dir: URL
        if let customDir = storageDirectory {
            dir = customDir
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            dir = docs.appendingPathComponent("HawkStats", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        self.storageDirectory = dir
        self.recentlyPlayedURL = dir.appendingPathComponent("recently_played.json")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Load persisted recent tracks
        if let data = try? Data(contentsOf: self.recentlyPlayedURL),
           let list = try? JSONDecoder().decode([Song].self, from: data) {
            self.recentlyPlayed = list
        }
    }

    /// Returns persistent history of genuinely listened tracks.
    public func getRecentlyPlayed() -> [Song] {
        return recentlyPlayed
    }

    public func clearRecentlyPlayed() {
        recentlyPlayed.removeAll()
        saveRecentlyPlayed()
    }

    /// Ticks progress from the playback engine sampler.
    ///
    /// - Parameters:
    ///   - song: The currently playing song.
    ///   - isPlaying: Whether audio is genuinely rendering.
    public func onSample(song: Song, isPlaying: Bool, playbackPosition: TimeInterval? = nil, timestamp now: Date = Date()) {
        let restarted = playbackPosition.map { position in
            position < 1 && (lastPlaybackPosition ?? 0) > 3
        } ?? false
        lastPlaybackPosition = playbackPosition

        if currentSongId != song.queueEntryId.uuidString || restarted {
            // A selection is not history until audio has rendered.
            currentSongId = song.queueEntryId.uuidString
            currentSong = song
            currentTrackListenedSeconds = 0
            playCountRegistered = false
            recentlyPlayedRegistered = false
            lastSampleTimestamp = isPlaying ? now : nil
            return
        }

        guard isPlaying else {
            lastSampleTimestamp = nil
            return
        }

        guard let last = lastSampleTimestamp else {
            lastSampleTimestamp = now
            return
        }

        let delta = now.timeIntervalSince(last)
        lastSampleTimestamp = now

        // Cap delta at 5 seconds to prevent lock screen pauses or skips inflating statistics
        guard delta > 0 && delta <= 5.0 else { return }

        currentTrackListenedSeconds += delta

        if !recentlyPlayedRegistered && currentTrackListenedSeconds >= 1 {
            recentlyPlayedRegistered = true
            recordRecentlyPlayed(song: song)
        }

        // Play count qualifies at 50% of track length or 4 minutes (240s floor)
        let threshold = song.duration > 0 ? min(song.duration * 0.5, 240.0) : 30.0
        let qualifiesPlayCount = !playCountRegistered && currentTrackListenedSeconds >= threshold

        if qualifiesPlayCount {
            playCountRegistered = true
        }

        recordListening(song: song, seconds: delta, countPlay: qualifiesPlayCount, timestamp: now)
    }

    private func recordRecentlyPlayed(song: Song) {
        recentlyPlayed.removeAll(where: { $0.id == song.id })
        recentlyPlayed.insert(song, at: 0)
        if recentlyPlayed.count > 50 {
            recentlyPlayed = Array(recentlyPlayed.prefix(50))
        }
        saveRecentlyPlayed()
    }

    private func saveRecentlyPlayed() {
        guard let data = try? JSONEncoder().encode(recentlyPlayed) else { return }
        try? data.write(to: recentlyPlayedURL, options: .atomic)
    }

    private func recordListening(song: Song, seconds: Double, countPlay: Bool, timestamp: Date) {
        let monthKey = currentMonthKey(timestamp)
        if activeBucket?.monthKey != monthKey {
            flush()
            activeBucket = pendingBuckets[monthKey] ?? loadBucket(monthKey: monthKey) ?? MonthlyBucket(monthKey: monthKey)
        }
        guard activeBucket != nil else { return }
        pendingBuckets.removeValue(forKey: monthKey)
        activeBucket!.totalListeningSeconds += seconds

        let day = Calendar.current.component(.day, from: timestamp)
        activeBucket!.dailyListeningSeconds[day, default: 0] += seconds

        // Update track stat
        if activeBucket!.tracks[song.id] == nil { activeBucket!.tracks[song.id] = TrackPlayStat(
            songId: song.id,
            title: song.title,
            artist: song.artist,
            playCount: 0,
            totalSeconds: 0
        ) }
        activeBucket!.tracks[song.id]!.totalSeconds += seconds
        if countPlay { activeBucket!.tracks[song.id]!.playCount += 1 }

        // Update artist stat
        if activeBucket!.artists[song.artist] == nil { activeBucket!.artists[song.artist] = ArtistPlayStat(
            name: song.artist,
            playCount: 0,
            totalSeconds: 0
        ) }
        activeBucket!.artists[song.artist]!.totalSeconds += seconds
        if countPlay { activeBucket!.artists[song.artist]!.playCount += 1 }
        isDirty = true
        if Date().timeIntervalSince(lastFlushDate) >= flushInterval { flush() }
    }

    public func getMonthlyReplay(monthKey: String) -> MonthlyBucket? {
        if let pending = pendingBuckets[monthKey] { return pending }
        if let active = activeBucket, active.monthKey == monthKey {
            return active
        }
        return loadBucket(monthKey: monthKey)
    }

    private func currentMonthKey(_ date: Date = Date()) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    private func bucketFileURL(monthKey: String) -> URL {
        storageDirectory.appendingPathComponent("\(monthKey).json")
    }

    private func saveBucket(_ bucket: MonthlyBucket) throws {
        let file = bucketFileURL(monthKey: bucket.monthKey)
        let data = try JSONEncoder().encode(bucket)
        try data.write(to: file, options: .atomic)
    }

    /// Persists accumulated samples at lifecycle boundaries and bounded intervals.
    public func flush() {
        guard isDirty else { return }
        if let activeBucket { pendingBuckets[activeBucket.monthKey] = activeBucket }
        do {
            for (key, bucket) in pendingBuckets {
                try saveBucket(bucket)
                pendingBuckets.removeValue(forKey: key)
            }
            isDirty = false
            lastFlushDate = Date()
            lastPersistenceError = nil
        } catch {
            lastPersistenceError = error.localizedDescription
        }
    }

    private func loadBucket(monthKey: String) -> MonthlyBucket? {
        let file = bucketFileURL(monthKey: monthKey)
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(MonthlyBucket.self, from: data)
    }
}
