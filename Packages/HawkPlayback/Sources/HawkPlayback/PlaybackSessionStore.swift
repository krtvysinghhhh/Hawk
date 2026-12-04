import Foundation
import HawkCore

/// Versioned representation of the user-visible playback session.
public struct PlaybackSessionSnapshot: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let queue: [Song]
    public let originalContextEntryIds: [UUID]
    public let currentEntryId: UUID?
    public let position: TimeInterval
    public let repeatMode: RepeatMode
    public let isShuffleActive: Bool
    public let savedAt: Date

    public init(
        queue: [Song],
        originalContextEntryIds: [UUID]? = nil,
        currentEntryId: UUID?,
        position: TimeInterval,
        repeatMode: RepeatMode,
        isShuffleActive: Bool,
        savedAt: Date = Date()
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.queue = queue
        self.originalContextEntryIds = originalContextEntryIds ?? queue.filter { $0.queueTier == .context }.map(\.queueEntryId)
        self.currentEntryId = currentEntryId
        self.position = position.isFinite ? max(0, position) : 0
        self.repeatMode = repeatMode
        self.isShuffleActive = isShuffleActive
        self.savedAt = savedAt
    }
}

/// Atomic, corruption-tolerant persistence for playback restoration.
public actor PlaybackSessionStore {
    public static let shared = PlaybackSessionStore()

    private let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(fileURL: URL? = nil) {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.fileURL = fileURL ?? root.appendingPathComponent("HAWK/playback-session.json")
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
    }

    public func save(_ snapshot: PlaybackSessionSnapshot) throws {
        let parent = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let data = try encoder.encode(snapshot)
        try data.write(to: fileURL, options: .atomic)
    }

    public func load() -> PlaybackSessionSnapshot? {
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? decoder.decode(PlaybackSessionSnapshot.self, from: data),
              snapshot.schemaVersion == PlaybackSessionSnapshot.currentSchemaVersion,
              snapshot.queue.count <= 10_000 else { return nil }
        return snapshot
    }

    public func clear() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }
}
