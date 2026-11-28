import Foundation
import SwiftUI
import HawkCore
import HawkPlayback
import HawkSources
import HawkStats

/// Primary reactive playback coordinator bridging UI controls to HawkAudioEngine, QueueManager, and PlaylistStore.
@MainActor
@Observable
public final class PlaybackCoordinator {
    public static let shared = PlaybackCoordinator()

    public var currentSong: Song?
    public var playbackState: PlaybackState = .idle
    public var currentTime: TimeInterval = 0.0
    public var duration: TimeInterval = 0.0
    public var errorMessage: String?
    public var showNowPlaying: Bool = false
    public var isFavorite: Bool = false
    public var repeatMode: RepeatMode = .off
    public var isShuffleActive: Bool = false
    public var queue: [Song] = []

    public var isPlaying: Bool {
        playbackState.isPlaying
    }

    public var isBuffering: Bool {
        playbackState.isBuffering
    }

    public var formattedCurrentTime: String {
        Song.formatDuration(currentTime)
    }

    public var formattedRemainingTime: String {
        guard duration > 0 && duration >= currentTime else { return "--:--" }
        return "-" + Song.formatDuration(duration - currentTime)
    }

    private var pollTask: Task<Void, Never>?
    private var playbackTask: Task<Void, Never>?
    private var navigationRequestId: UInt64 = 0
    private var lastPresentedEngineError: String?

    public init() {
        startPolling()
        setupTrackFinishedCallback()
        setupRemoteHandlers()
    }

    private func setupRemoteHandlers() {
        Task { [weak self] in
            await HawkAudioEngine.shared.setRemoteCommandHandlers(
                onNext: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.next()
                    }
                },
                onPrevious: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.previous()
                    }
                }
            )
        }
    }

    private func setupTrackFinishedCallback() {
        Task { [weak self] in
            await HawkAudioEngine.shared.setGaplessAdvanceHandler { [weak self] song in
                await MainActor.run {
                    self?.currentSong = song
                    self?.currentTime = 0
                    self?.duration = song.duration
                    self?.playbackState = .playing(song)
                }
            }
            await HawkAudioEngine.shared.setOnTrackFinished { [weak self] in
                Task { @MainActor [weak self] in
                    self?.next(isAutoAdvance: true)
                }
            }
        }
    }

    private func startPolling() {
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                // High-fidelity 20Hz polling (50ms) for ultra-responsive scrubber and live lyrics tracking
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard let self = self else { continue }
                await HawkAudioEngine.shared.refreshPlaybackState()
                let state = await HawkAudioEngine.shared.playbackState

                // Consistent atomic state: only sync playbackState if state song matches currentSong or coordinator is idle
                if let stateSong = state.currentSong {
                    if stateSong.queueEntryId == self.currentSong?.queueEntryId {
                        self.playbackState = state
                    }
                } else if self.currentSong == nil {
                    self.playbackState = state
                }

                if let err = state.errorMessage, err != self.lastPresentedEngineError {
                    self.errorMessage = err
                    self.lastPresentedEngineError = err
                }

                let time = await HawkAudioEngine.shared.currentTime()
                if time.isFinite && time >= 0 {
                    self.currentTime = time
                }

                let dur = await HawkAudioEngine.shared.currentDuration()
                if dur.isFinite && dur > 0 {
                    self.duration = dur
                }

                // Feed wall-clock listening sampler
                if let song = self.currentSong {
                    await ListeningStatsRecorder.shared.onSample(song: song, isPlaying: self.isPlaying, playbackPosition: self.currentTime)
                }
            }
        }
    }

    public func play(song: Song, context: [Song]? = nil, isAutoAdvance: Bool = false) {
        // Cancel any pending playback or source-resolution task (latest-request-wins)
        playbackTask?.cancel()
        navigationRequestId &+= 1
        let thisReqId = navigationRequestId

        self.currentSong = song
        self.playbackState = .loading(song)
        self.currentTime = 0.0
        self.duration = song.duration
        self.errorMessage = nil
        self.lastPresentedEngineError = nil

        playbackTask = Task { [weak self] in
            guard let self = self else { return }

            if let context = context, !context.isEmpty {
                let startIndex = context.firstIndex(where: { $0.id == song.id }) ?? 0
                await QueueManager.shared.setContext(songs: context, startAt: startIndex)
            } else {
                let currentQueue = await QueueManager.shared.fullTimeline
                if let idx = currentQueue.firstIndex(where: { $0.queueEntryId == song.queueEntryId }) {
                    _ = await QueueManager.shared.jumpTo(index: idx)
                } else {
                    await QueueManager.shared.setContext(songs: [song], startAt: 0)
                }
            }

            guard !Task.isCancelled, thisReqId == self.navigationRequestId else { return }

            self.queue = await QueueManager.shared.fullTimeline
            self.repeatMode = await QueueManager.shared.repeatMode
            self.isShuffleActive = await QueueManager.shared.isShuffleActive

            // Check favorite status
            self.isFavorite = await PlaylistStore.shared.isFavorite(songId: song.id)

            do {
                guard !Task.isCancelled, thisReqId == self.navigationRequestId,
                      let selected = await QueueManager.shared.currentSong else { return }
                self.currentSong = selected
                try await HawkAudioEngine.shared.play(song: selected, isAutoAdvance: isAutoAdvance)
            } catch {
                if !Task.isCancelled && thisReqId == self.navigationRequestId {
                    self.errorMessage = error.localizedDescription
                    self.playbackState = .failed(song, .playbackFailed(error.localizedDescription))
                }
            }
        }
    }

    public func togglePlayPause() {
        if isPlaying || isBuffering {
            playbackTask?.cancel()
            navigationRequestId &+= 1
            Task {
                await HawkAudioEngine.shared.pause()
                self.playbackState = .paused(currentSong ?? Song(id: "", title: "", artist: ""))
            }
        } else {
            guard let song = currentSong else { return }
            Task {
                if await HawkAudioEngine.shared.hasPreparedCurrentItem {
                    await HawkAudioEngine.shared.resume()
                } else { self.play(song: song) }
            }
        }
    }

    public func seek(to time: TimeInterval) {
        self.currentTime = time
        Task {
            await HawkAudioEngine.shared.seek(to: time)
        }
    }

    public func next(isAutoAdvance: Bool = false) {
        navigationRequestId &+= 1
        let thisReqId = navigationRequestId
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            if let nextSong = await QueueManager.shared.next(isAutoAdvance: isAutoAdvance) {
                guard thisReqId == self.navigationRequestId else { return }
                self.play(song: nextSong, context: nil, isAutoAdvance: isAutoAdvance)
            } else {
                guard thisReqId == self.navigationRequestId else { return }
                self.playbackState = .idle
            }
        }
    }

    public func previous() {
        navigationRequestId &+= 1
        let thisReqId = navigationRequestId
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            // If more than 3 seconds into song, standard behavior is to restart current track
            if self.currentTime > 3.0 {
                self.seek(to: 0.0)
                return
            }

            if let prevSong = await QueueManager.shared.previous() {
                guard thisReqId == self.navigationRequestId else { return }
                self.play(song: prevSong, context: nil)
            } else {
                guard thisReqId == self.navigationRequestId else { return }
                self.seek(to: 0.0)
            }
        }
    }

    public func toggleRepeat() {
        Task {
            await QueueManager.shared.toggleRepeat()
            self.repeatMode = await QueueManager.shared.repeatMode
        }
    }

    public func toggleShuffle() {
        Task {
            await QueueManager.shared.toggleShuffle()
            await HawkAudioEngine.shared.queueDidChange()
            self.isShuffleActive = await QueueManager.shared.isShuffleActive
            self.queue = await QueueManager.shared.fullTimeline
        }
    }

    public func toggleFavorite() {
        guard let song = currentSong else { return }
        Task {
            do { self.isFavorite = try await PlaylistStore.shared.toggleFavorite(song: song) }
            catch { self.errorMessage = error.localizedDescription }
        }
    }

    public func playNext(song: Song) {
        Task {
            await QueueManager.shared.playNext(song: song)
            await HawkAudioEngine.shared.queueDidChange()
            self.queue = await QueueManager.shared.fullTimeline
        }
    }

    public func addToQueue(song: Song) {
        Task {
            await QueueManager.shared.addToQueue(song: song)
            await HawkAudioEngine.shared.queueDidChange()
            self.queue = await QueueManager.shared.fullTimeline
        }
    }

    public func removeFromQueue(entryId: UUID) {
        Task {
            let result = await QueueManager.shared.removeTrack(entryId: entryId)
            self.queue = await QueueManager.shared.fullTimeline
            if result.removedCurrentEntry {
                if let replacement = result.newCurrentSong {
                    self.play(song: replacement)
                } else {
                    await HawkAudioEngine.shared.pause()
                    self.currentSong = nil
                    self.playbackState = .idle
                }
            } else {
                await HawkAudioEngine.shared.queueDidChange()
            }
        }
    }
}
