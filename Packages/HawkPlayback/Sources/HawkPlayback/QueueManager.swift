import Foundation
import HawkCore

public enum RepeatMode: String, Codable, Sendable {
    case off = "OFF"
    case all = "ALL"
    case one = "ONE"
}

public struct QueueRemovalResult: Sendable, Equatable {
    public let removedCurrentEntry: Bool
    public let newCurrentSong: Song?
}

/// Owns one ordered queue. An occurrence is identified by `queueEntryId`, not by
/// its catalog song ID, so the same recording can safely appear more than once.
public actor QueueManager {
    public static let shared = QueueManager()
    public static let didChangeNotification = Notification.Name("HawkQueueDidChange")

    private var timeline: [Song] = []
    private var originalContextOrder: [UUID] = []
    public private(set) var playHistory: [Song] = []
    public private(set) var currentIndex = 0
    public private(set) var repeatMode: RepeatMode = .off
    public private(set) var isShuffleActive = false

    public init() {}

    public var fullTimeline: [Song] { timeline }
    public var userQueue: [Song] { timeline.filter { $0.queueTier == .userQueue } }
    public var contextQueue: [Song] { timeline.filter { $0.queueTier == .context } }
    public var autoplayQueue: [Song] { timeline.filter { $0.queueTier == .autoplay } }
    public var currentSong: Song? {
        guard timeline.indices.contains(currentIndex) else { return nil }
        return timeline[currentIndex]
    }

    public func setContext(songs: [Song], startAt index: Int = 0) {
        timeline = songs.map { $0.withQueueMetadata(tier: .context) }
        originalContextOrder = timeline.map(\.queueEntryId)
        currentIndex = timeline.isEmpty ? 0 : min(max(0, index), timeline.count - 1)
        playHistory.removeAll(keepingCapacity: true)
        isShuffleActive = false
        notifyChange()
    }

    public func playNext(song: Song) {
        let insertion = timeline.isEmpty ? 0 : min(currentIndex + 1, timeline.count)
        timeline.insert(song.withQueueMetadata(tier: .userQueue), at: insertion)
        notifyChange()
    }

    public func addToQueue(song: Song) {
        let entry = song.withQueueMetadata(tier: .userQueue)
        let lowerBound = timeline.isEmpty ? 0 : min(currentIndex + 1, timeline.count)
        let insertion = timeline[lowerBound...].lastIndex(where: { $0.queueTier == .userQueue })
            .map { $0 + 1 } ?? lowerBound
        timeline.insert(entry, at: insertion)
        notifyChange()
    }

    public func appendAutoplay(songs: [Song]) {
        timeline.append(contentsOf: songs.map { $0.withQueueMetadata(tier: .autoplay) })
        notifyChange()
    }

    public func next(isAutoAdvance: Bool = false) -> Song? {
        guard !timeline.isEmpty else { return nil }
        if isAutoAdvance && repeatMode == .one { return currentSong }
        if let currentSong {
            playHistory.append(currentSong)
            if playHistory.count > 100 { playHistory.removeFirst(playHistory.count - 100) }
        }
        if timeline.indices.contains(currentIndex + 1) {
            currentIndex += 1
            return timeline[currentIndex]
        }
        if repeatMode == .all {
            currentIndex = 0
            return timeline[0]
        }
        return nil
    }

    public func peekNext() -> Song? {
        guard !timeline.isEmpty else { return nil }
        if repeatMode == .one { return currentSong }
        if timeline.indices.contains(currentIndex + 1) { return timeline[currentIndex + 1] }
        return repeatMode == .all ? timeline.first : nil
    }

    public func previous() -> Song? {
        guard !timeline.isEmpty else { return nil }
        if currentIndex > 0 {
            currentIndex -= 1
            return timeline[currentIndex]
        }
        if repeatMode == .all {
            currentIndex = timeline.count - 1
            return timeline[currentIndex]
        }
        return currentSong
    }

    public func jumpTo(index: Int) -> Song? {
        guard timeline.indices.contains(index) else { return nil }
        currentIndex = index
        return timeline[index]
    }

    /// Catalog-ID jumps are ambiguous when duplicates exist; deep links should
    /// prefer `jumpTo(entryId:)` after selecting a concrete queue occurrence.
    public func jumpTo(songId: String) -> Song? {
        guard let index = timeline.firstIndex(where: { $0.id == songId }) else { return nil }
        return jumpTo(index: index)
    }

    public func jumpTo(entryId: UUID) -> Song? {
        guard let index = timeline.firstIndex(where: { $0.queueEntryId == entryId }) else { return nil }
        return jumpTo(index: index)
    }

    public func toggleShuffle() {
        guard !timeline.isEmpty else {
            isShuffleActive.toggle()
            return
        }
        let activeId = currentSong?.queueEntryId
        let prefix = Array(timeline.prefix(currentIndex + 1))
        var suffix = Array(timeline.dropFirst(currentIndex + 1))

        if isShuffleActive {
            let order = Dictionary(uniqueKeysWithValues: originalContextOrder.enumerated().map { ($1, $0) })
            let indices = suffix.indices.filter { suffix[$0].queueTier == .context }
            var contexts = indices.map { suffix[$0] }
            contexts.sort { (order[$0.queueEntryId] ?? .max) < (order[$1.queueEntryId] ?? .max) }
            for (index, song) in zip(indices, contexts) { suffix[index] = song }
        } else {
            let indices = suffix.indices.filter { suffix[$0].queueTier == .context }
            var contexts = indices.map { suffix[$0] }
            contexts.shuffle()
            for (index, song) in zip(indices, contexts) { suffix[index] = song }
        }

        timeline = prefix + suffix
        if let activeId, let index = timeline.firstIndex(where: { $0.queueEntryId == activeId }) {
            currentIndex = index
        }
        isShuffleActive.toggle()
        notifyChange()
    }

    public func toggleRepeat() {
        repeatMode = repeatMode == .off ? .all : (repeatMode == .all ? .one : .off)
    }

    public func setRepeatMode(_ mode: RepeatMode) { repeatMode = mode }

    public func makeSessionSnapshot(position: TimeInterval, currentEntryId: UUID?) -> PlaybackSessionSnapshot {
        PlaybackSessionSnapshot(
            queue: timeline,
            originalContextEntryIds: originalContextOrder,
            currentEntryId: currentEntryId,
            position: position,
            repeatMode: repeatMode,
            isShuffleActive: isShuffleActive
        )
    }

    /// Restores an exact persisted queue without generating new occurrence IDs.
    public func restore(from snapshot: PlaybackSessionSnapshot) {
        timeline = snapshot.queue
        let validIds = Set(timeline.map(\.queueEntryId))
        originalContextOrder = snapshot.originalContextEntryIds.filter(validIds.contains)
        if originalContextOrder.isEmpty {
            originalContextOrder = timeline.filter { $0.queueTier == .context }.map(\.queueEntryId)
        }
        currentIndex = snapshot.currentEntryId
            .flatMap { id in timeline.firstIndex { $0.queueEntryId == id } } ?? 0
        currentIndex = timeline.isEmpty ? 0 : min(currentIndex, timeline.count - 1)
        repeatMode = snapshot.repeatMode
        isShuffleActive = snapshot.isShuffleActive
        playHistory.removeAll(keepingCapacity: true)
        notifyChange()
    }

    @discardableResult
    public func removeTrack(entryId: UUID) -> QueueRemovalResult {
        guard let removalIndex = timeline.firstIndex(where: { $0.queueEntryId == entryId }) else {
            return QueueRemovalResult(removedCurrentEntry: false, newCurrentSong: currentSong)
        }
        let removedCurrent = removalIndex == currentIndex
        timeline.remove(at: removalIndex)
        originalContextOrder.removeAll { $0 == entryId }
        if removalIndex < currentIndex { currentIndex -= 1 }
        currentIndex = timeline.isEmpty ? 0 : min(currentIndex, timeline.count - 1)
        notifyChange()
        return QueueRemovalResult(removedCurrentEntry: removedCurrent, newCurrentSong: currentSong)
    }

    public func moveUserQueueItem(fromOffsets source: IndexSet, toOffset destination: Int) {
        let userIndices = timeline.indices.filter { timeline[$0].queueTier == .userQueue }
        let selected = source.compactMap { userIndices.indices.contains($0) ? timeline[userIndices[$0]] : nil }
        guard !selected.isEmpty else { return }
        let activeId = currentSong?.queueEntryId
        let ids = Set(selected.map(\.queueEntryId))
        timeline.removeAll { ids.contains($0.queueEntryId) }
        let remaining = timeline.indices.filter { timeline[$0].queueTier == .userQueue }
        let insertion = destination < remaining.count
            ? remaining[destination]
            : (remaining.last.map { $0 + 1 } ?? min(currentIndex + 1, timeline.count))
        timeline.insert(contentsOf: selected, at: min(insertion, timeline.count))
        if let activeId, let index = timeline.firstIndex(where: { $0.queueEntryId == activeId }) {
            currentIndex = index
        }
        notifyChange()
    }

    public func clearQueue() {
        timeline.removeAll()
        originalContextOrder.removeAll()
        playHistory.removeAll()
        currentIndex = 0
        isShuffleActive = false
        notifyChange()
    }

    private func notifyChange() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }
}
