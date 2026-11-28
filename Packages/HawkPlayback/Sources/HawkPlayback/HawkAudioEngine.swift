import Foundation
@preconcurrency import AVFoundation
import MediaPlayer
import ImageIO
import HawkCore
import HawkSources

/// Primary native audio engine managing playback, dual-player crossfade, audio sessions, and lock screen controls.
public actor HawkAudioEngine {
    public static let shared = HawkAudioEngine(installSystemIntegration: true)

    private var playerA: AVQueuePlayer
    private let resolver: SourceResolver
    private var playerB: AVQueuePlayer
    private var isUsingPlayerA = true

    public private(set) var playbackState: PlaybackState = .idle
    public private(set) var crossfadeDuration: TimeInterval = 4.0 // 0 to 12s
    public private(set) var playbackSpeed: Float = 1.0

    // Monotonic request ID for race-condition prevention during rapid switching
    public private(set) var activePlayRequestId: UInt64 = 0

    private var timeObserverToken: Any?
    private weak var timeObserverPlayer: AVPlayer?
    private var endObserverToken: Any?
    private var stallObserverToken: Any?
    private var itemStatusObserver: NSKeyValueObservation?
    private var crossfadeTask: Task<Void, Never>?
    private var preloadTask: Task<Void, Never>?
    private var preloadedSongId: String?
    private var preloadedItem: AVPlayerItem?
    private var wantsPlayback = false
    private var resumeAfterInterruption = false
    private var preparedEntryId: UUID?
    private var transitionRequestedForItem: ObjectIdentifier?
    private var gaplessNext: (song: Song, item: AVPlayerItem)?
    private var queueItemObserver: NSKeyValueObservation?
    private var gaplessAdvanceHandler: (@Sendable (Song) async -> Void)?

    public func setGaplessAdvanceHandler(_ handler: @escaping @Sendable (Song) async -> Void) {
        gaplessAdvanceHandler = handler
    }
    public var hasPreparedCurrentItem: Bool {
        activePlayer.currentItem != nil && preparedEntryId == playbackState.currentSong?.queueEntryId
    }

    public var onTrackFinished: (@Sendable () async -> Void)?
    public var onNextRequested: (@Sendable () async -> Void)?
    public var onPreviousRequested: (@Sendable () async -> Void)?

    public func setOnTrackFinished(_ handler: @escaping @Sendable () async -> Void) {
        self.onTrackFinished = handler
    }

    public func setRemoteCommandHandlers(
        onNext: @escaping @Sendable () async -> Void,
        onPrevious: @escaping @Sendable () async -> Void
    ) {
        self.onNextRequested = onNext
        self.onPreviousRequested = onPrevious
    }

    public init(installSystemIntegration: Bool = false, resolver: SourceResolver = .shared) {
        self.resolver = resolver
        self.playerA = AVQueuePlayer()
        self.playerB = AVQueuePlayer()
        // Low-latency startup: start playing as soon as initial packets arrive
        self.playerA.automaticallyWaitsToMinimizeStalling = false
        self.playerB.automaticallyWaitsToMinimizeStalling = false

        if UserDefaults.standard.object(forKey: "hawk_crossfade_duration") != nil {
            let saved = UserDefaults.standard.double(forKey: "hawk_crossfade_duration")
            self.crossfadeDuration = saved.isFinite ? max(0, min(12, saved)) : 0
        }

        if installSystemIntegration {
            setupAudioSession()
            setupRemoteCommands()
        }
    }

    /// User's preferred audio quality ceiling loaded from persisted settings.
    public var preferredQuality: AudioQuality {
        if let raw = UserDefaults.standard.string(forKey: "hawk_audio_quality"),
           let q = AudioQuality(rawValue: raw) {
            return q
        }
        return .high
    }

    private var activePlayer: AVPlayer {
        isUsingPlayerA ? playerA : playerB
    }

    private var standbyPlayer: AVPlayer {
        isUsingPlayerA ? playerB : playerA
    }

    // MARK: - Playback Control
    public func play(song: Song, isAutoAdvance: Bool = false) async throws {
        #if os(iOS)
        try AVAudioSession.sharedInstance().setActive(true)
        #endif
        await MainActor.run { _ = EqualizerManager.shared }
        activePlayRequestId &+= 1
        let thisRequestId = activePlayRequestId
        wantsPlayback = true
        cancelScheduledGapless()
        crossfadeTask?.cancel()
        if !isAutoAdvance {
            playerA.pause()
            playerB.pause()
            standbyPlayer.replaceCurrentItem(with: nil)
        }
        playbackState = .loading(song)

        do {
            let playerItem: AVPlayerItem
            if preloadedSongId == song.queueEntryId.uuidString, let cached = preloadedItem {
                playerItem = cached
                preloadedSongId = nil
                preloadedItem = nil
            } else {
                let stream = try await resolver.resolve(song: song, qualityCeiling: preferredQuality)
                // If a newer play() superseded this one while resolving, abort early
                guard thisRequestId == self.activePlayRequestId, self.wantsPlayback else {
                    return
                }
                playerItem = AVPlayerItem(url: stream.url)
                // Set preferred forward buffer to 5 seconds for rapid instant start
                playerItem.preferredForwardBufferDuration = 5.0
            }

            try Task.checkCancellation()
            if let audioTrack = try await playerItem.asset.loadTracks(withMediaType: .audio).first {
                let mix = try EqualizerAudioTap.makeMix(for: audioTrack)
                await MainActor.run { playerItem.audioMix = mix }
            }
            guard thisRequestId == self.activePlayRequestId, wantsPlayback else {
                return
            }

            setupItemObservers(for: playerItem, song: song, requestId: thisRequestId)

            if isAutoAdvance && crossfadeDuration > 0 && activePlayer.currentItem != nil && activePlayer.rate > 0 {
                // Natural track finish: smooth dual-player crossfade
                await executeCrossfade(to: playerItem, song: song, requestId: thisRequestId)
            } else {
                // Manual track selection / skip: instant cut-in without 4s silent ramp
                activePlayer.replaceCurrentItem(with: playerItem)
                activePlayer.volume = 1.0
                activePlayer.rate = playbackSpeed
                activePlayer.play()
                playbackState = .buffering(song)
            }
            observeItemEnd(item: playerItem)
            transitionRequestedForItem = nil
            preparedEntryId = song.queueEntryId

            // Trigger background predictive preload for the next queued track
            Task { [weak self] in
                await self?.triggerPredictivePreload()
            }
        } catch let err as HawkError {
            if thisRequestId == self.activePlayRequestId {
                playbackState = .failed(song, err)
            }
            throw err
        } catch {
            let hawkErr = HawkError.playbackFailed(error.localizedDescription)
            if thisRequestId == self.activePlayRequestId {
                playbackState = .failed(song, hawkErr)
            }
            throw hawkErr
        }
    }

    /// Background preloader warming up the next sequential track's stream and audio buffer.
    public func triggerPredictivePreload() async {
        preloadTask?.cancel()
        guard let nextSong = await QueueManager.shared.peekNext() else { return }

        preloadTask = Task { [weak self] in
            guard let self = self else { return }
            let ceiling = await self.preferredQuality
            guard let stream = try? await self.resolver.resolve(song: nextSong, qualityCeiling: ceiling) else { return }
            if Task.isCancelled { return }
            let item = AVPlayerItem(url: stream.url)
            _ = try? await item.asset.load(.isPlayable)
            guard !Task.isCancelled else { return }
            if let track = try? await item.asset.loadTracks(withMediaType: .audio).first,
               let mix = try? EqualizerAudioTap.makeMix(for: track) {
                await MainActor.run { item.audioMix = mix }
            }
            guard !Task.isCancelled else { return }
            await self.setPreloadedItem(song: nextSong, item: item)
        }
    }

    private func setPreloadedItem(song: Song, item: AVPlayerItem) {
        self.preloadedSongId = song.queueEntryId.uuidString
        self.preloadedItem = item
        let gapless = UserDefaults.standard.object(forKey: "hawk_gapless_enabled") == nil || UserDefaults.standard.bool(forKey: "hawk_gapless_enabled")
        guard gapless, crossfadeDuration == 0, wantsPlayback,
              let current = activePlayer.currentItem,
              let player = activePlayer as? AVQueuePlayer,
              player.canInsert(item, after: current) else { return }
        gaplessNext = (song, item)
        queueItemObserver?.invalidate()
        queueItemObserver = player.observe(\.currentItem, options: [.new]) { [weak self] _, _ in
            Task { await self?.handleScheduledGaplessAdvance() }
        }
        player.insert(item, after: current)
    }

    private func cancelScheduledGapless() {
        queueItemObserver?.invalidate()
        queueItemObserver = nil
        if let pending = gaplessNext, activePlayer.currentItem !== pending.item,
           let player = activePlayer as? AVQueuePlayer { player.remove(pending.item) }
        gaplessNext = nil
    }

    public func queueDidChange() async {
        cancelScheduledGapless()
        preloadedSongId = nil
        preloadedItem = nil
        await triggerPredictivePreload()
    }

    private func handleScheduledGaplessAdvance() async {
        guard wantsPlayback, let next = gaplessNext, activePlayer.currentItem === next.item else { return }
        gaplessNext = nil
        queueItemObserver?.invalidate()
        queueItemObserver = nil
        preloadedSongId = nil
        preloadedItem = nil
        let queued = await QueueManager.shared.next(isAutoAdvance: true)
        guard queued?.queueEntryId == next.song.queueEntryId else {
            pause()
            playbackState = .failed(next.song, .playbackFailed("Queue changed during a scheduled transition"))
            return
        }
        activePlayRequestId &+= 1
        preparedEntryId = next.song.queueEntryId
        playbackState = .playing(next.song)
        setupItemObservers(for: next.item, song: next.song, requestId: activePlayRequestId)
        observeItemEnd(item: next.item)
        updateNowPlaying(song: next.song)
        if let handler = gaplessAdvanceHandler { await handler(next.song) }
        await triggerPredictivePreload()
    }

    private func setupItemObservers(for item: AVPlayerItem, song: Song, requestId: UInt64) {
        itemStatusObserver?.invalidate()
        itemStatusObserver = item.observe(\.status, options: [.new, .initial]) { [weak self] observedItem, _ in
            Task { [weak self] in
                guard let self else { return }
                let currentReq = await self.activePlayRequestId
                guard currentReq == requestId else { return }

                switch observedItem.status {
                case .readyToPlay:
                    await self.handleItemReady(song: song, item: observedItem, requestId: requestId)
                case .failed:
                    let errMsg = observedItem.error?.localizedDescription ?? "Audio playback stream failed"
                    await self.handleItemFailed(song: song, errorDescription: errMsg, requestId: requestId)
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        if let token = stallObserverToken {
            NotificationCenter.default.removeObserver(token)
        }
        stallObserverToken = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { [weak self] in
                let currentReq = await self?.activePlayRequestId
                if currentReq == requestId {
                    await self?.handlePlaybackStalled(song: song)
                }
            }
        }
    }

    private func handleItemReady(song: Song, item: AVPlayerItem, requestId: UInt64) {
        guard requestId == activePlayRequestId, activePlayer.currentItem === item else { return }
        synchronizePlaybackState(song: song)
        installEarlyTransitionObserver(for: item, requestId: requestId)
        updateNowPlaying(song: song)
    }

    private func handleItemFailed(song: Song, errorDescription: String, requestId: UInt64) {
        guard requestId == activePlayRequestId else { return }
        playbackState = .failed(song, .playbackFailed(errorDescription))
    }

    private func handlePlaybackStalled(song: Song) {
        if wantsPlayback {
            playbackState = .buffering(song)
        }
    }

    /// Reconciles UI state with AVPlayer's actual state. Called by the UI poller
    /// as well as item callbacks so a stalled stream can return to `.playing`.
    public func refreshPlaybackState() {
        if case .failed = playbackState { return }
        if case .ended = playbackState { return }
        guard let song = playbackState.currentSong else { return }
        synchronizePlaybackState(song: song)
    }

    private func synchronizePlaybackState(song: Song) {
        guard wantsPlayback else {
            playbackState = activePlayer.currentItem == nil ? .ready(song) : .paused(song)
            return
        }
        switch activePlayer.timeControlStatus {
        case .playing: playbackState = .playing(song)
        case .waitingToPlayAtSpecifiedRate: playbackState = .buffering(song)
        case .paused:
            playbackState = activePlayer.currentItem?.status == .readyToPlay ? .ready(song) : .buffering(song)
        @unknown default: playbackState = .buffering(song)
        }
    }

    private func installEarlyTransitionObserver(for item: AVPlayerItem, requestId: UInt64) {
        if let token = timeObserverToken, let player = timeObserverPlayer {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
        timeObserverPlayer = nil
        guard crossfadeDuration > 0,
              item.duration.isValid,
              !item.duration.isIndefinite,
              item.duration.seconds.isFinite,
              item.duration.seconds > crossfadeDuration + 0.25 else { return }
        let player = activePlayer
        let boundary = CMTime(seconds: item.duration.seconds - crossfadeDuration, preferredTimescale: 600)
        timeObserverPlayer = player
        timeObserverToken = player.addBoundaryTimeObserver(forTimes: [NSValue(time: boundary)], queue: .main) { [weak self] in
            Task { [weak self] in
                guard let self, await self.activePlayRequestId == requestId else { return }
                await self.handleEarlyTransition(forItem: item)
            }
        }
    }

    private func handleEarlyTransition(forItem item: AVPlayerItem) async {
        guard activePlayer.currentItem === item, wantsPlayback,
              transitionRequestedForItem != ObjectIdentifier(item),
              await QueueManager.shared.peekNext() != nil,
              let onTrackFinished else { return }
        transitionRequestedForItem = ObjectIdentifier(item)
        await onTrackFinished()
    }

    private func observeItemEnd(item: AVPlayerItem) {
        if let token = endObserverToken {
            NotificationCenter.default.removeObserver(token)
        }
        endObserverToken = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] notif in
            let endedItem = notif.object as? AVPlayerItem
            Task { [weak self] in
                await self?.handleTrackEnded(forItem: endedItem)
            }
        }
    }

    public func handleTrackEnded(forItem item: AVPlayerItem? = nil) async {
        if gaplessNext != nil { return }
        if let item, transitionRequestedForItem == ObjectIdentifier(item) { return }
        if let item = item, activePlayer.currentItem !== item {
            return
        }
        if let song = playbackState.currentSong {
            playbackState = .ended(song)
        }
        if let onTrackFinished {
            await onTrackFinished()
        }
    }

    public func pause() {
        resumeAfterInterruption = false
        activePlayRequestId &+= 1
        wantsPlayback = false
        preloadTask?.cancel()
        cancelScheduledGapless()
        crossfadeTask?.cancel()
        playerA.pause()
        playerB.pause()
        playerA.volume = 1
        playerB.volume = 1
        if let song = playbackState.currentSong {
            playbackState = .paused(song)
            updateNowPlayingPlaybackRate(0.0)
        }
    }

    public func resume() {
        guard hasPreparedCurrentItem, let item = activePlayer.currentItem else { return }
        #if os(iOS)
        do { try AVAudioSession.sharedInstance().setActive(true) }
        catch {
            playbackState = .failed(playbackState.currentSong, .playbackFailed(error.localizedDescription))
            return
        }
        #endif
        wantsPlayback = true
        if let song = playbackState.currentSong {
            setupItemObservers(for: item, song: song, requestId: activePlayRequestId)
        }
        Task { await self.triggerPredictivePreload() }
        activePlayer.play()
        activePlayer.rate = playbackSpeed
        if let song = playbackState.currentSong {
            synchronizePlaybackState(song: song)
            updateNowPlayingPlaybackRate(Double(playbackSpeed))
        }
    }

    public func seek(to seconds: TimeInterval) {
        guard seconds.isFinite else { return }
        if let song = playbackState.currentSong {
            playbackState = .seeking(song, seconds)
        }
        let time = CMTime(seconds: seconds, preferredTimescale: 1000)
        activePlayer.seek(to: time) { [weak self] _ in
            Task { [weak self] in
                await self?.handleSeekFinished()
            }
        }
    }

    private func handleSeekFinished() {
        guard let song = playbackState.currentSong else { return }
        if activePlayer.rate > 0 {
            playbackState = .playing(song)
        } else {
            playbackState = .paused(song)
        }
        updateNowPlayingPlaybackRate(Double(activePlayer.rate))
    }

    public func setCrossfadeDuration(_ duration: TimeInterval) {
        guard duration.isFinite else { return }
        self.crossfadeDuration = max(0, min(12.0, duration))
        UserDefaults.standard.set(self.crossfadeDuration, forKey: "hawk_crossfade_duration")
    }

    public func setPlaybackSpeed(_ speed: Float) {
        guard speed.isFinite, speed >= 0.5, speed <= 2 else { return }
        self.playbackSpeed = speed
        if activePlayer.rate > 0 {
            activePlayer.rate = speed
        }
        updateNowPlayingPlaybackRate(Double(activePlayer.rate))
    }

    public func currentTime() -> TimeInterval {
        let secs = activePlayer.currentTime().seconds
        return (!secs.isFinite || secs < 0) ? 0 : secs
    }

    public func currentDuration() -> TimeInterval {
        if let item = activePlayer.currentItem,
           item.duration.isValid && !item.duration.isIndefinite {
            let secs = item.duration.seconds
            if secs.isFinite && secs > 0 {
                return secs
            }
        }
        return playbackState.currentSong?.duration ?? 0
    }

    // MARK: - Dual Player Crossfade
    private func executeCrossfade(to nextItem: AVPlayerItem, song: Song, requestId: UInt64) async {
        crossfadeTask?.cancel()
        guard requestId == activePlayRequestId else { return }

        let outgoing = activePlayer
        let incoming = standbyPlayer

        incoming.replaceCurrentItem(with: nextItem)
        incoming.volume = 0.0
        incoming.rate = playbackSpeed
        incoming.play()

        let steps = 20
        let stepInterval = crossfadeDuration / Double(steps)

        isUsingPlayerA.toggle()
        playbackState = .playing(song)
        updateNowPlaying(song: song)

        crossfadeTask = Task {
            for step in 0...steps {
                guard !Task.isCancelled, requestId == self.activePlayRequestId, self.wantsPlayback else { return }
                let progress = Double(step) / Double(steps)
                let gainOut = Float(cos(progress * .pi / 2.0))
                let gainIn = Float(sin(progress * .pi / 2.0))

                outgoing.volume = max(0.0, gainOut)
                incoming.volume = min(1.0, gainIn)

                try? await Task.sleep(nanoseconds: UInt64(stepInterval * 1_000_000_000))
            }
            outgoing.pause()
            outgoing.replaceCurrentItem(with: nil)
            incoming.volume = 1.0
        }
    }

    // MARK: - Audio Session & Interruptions
    nonisolated private func setupAudioSession() {
        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.allowAirPlay, .allowBluetoothA2DP])

            NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: nil,
                queue: .main
            ) { notification in
                let userInfo = notification.userInfo
                let typeValue = userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                let optionsValue = userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
                Task {
                    if let typeValue {
                        await HawkAudioEngine.shared.handleInterruption(typeValue: typeValue, optionsValue: optionsValue)
                    }
                }
            }

            NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: nil,
                queue: .main
            ) { notification in
                let reasonValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                Task {
                    if let reasonValue {
                        await HawkAudioEngine.shared.handleRouteChange(reasonValue: reasonValue)
                    }
                }
            }
            NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { _ in
                Task { await HawkAudioEngine.shared.recoverMediaServices() }
            }
        } catch {
            print("Failed to configure AVAudioSession: \(error)")
        }
        #endif
    }

    #if os(iOS)
    private func recoverMediaServices() async {
        let song = playbackState.currentSong
        let position = currentTime()
        let shouldResume = wantsPlayback
        pause()
        playerA = AVQueuePlayer()
        playerB = AVQueuePlayer()
        isUsingPlayerA = true
        preparedEntryId = nil
        guard let song else { return }
        if shouldResume {
            do {
                try await play(song: song)
                seek(to: position)
            } catch { playbackState = .failed(song, .playbackFailed(error.localizedDescription)) }
        } else { playbackState = .ready(song) }
    }

    public func handleInterruption(typeValue: UInt, optionsValue: UInt?) {
        guard let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

        switch type {
        case .began:
            let wasPlaying = wantsPlayback
            pause()
            resumeAfterInterruption = wasPlaying
        case .ended:
            if let optionsValue {
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                if options.contains(.shouldResume), resumeAfterInterruption {
                    resumeAfterInterruption = false
                    resume()
                }
            }
        @unknown default:
            break
        }
    }

    public func handleRouteChange(reasonValue: UInt) {
        guard let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else { return }

        if reason == .oldDeviceUnavailable {
            pause()
        }
    }
    #endif

    // MARK: - Lock Screen & Control Center
    nonisolated private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { _ in
            Task { await HawkAudioEngine.shared.resume() }
            return .success
        }

        center.pauseCommand.addTarget { _ in
            Task { await HawkAudioEngine.shared.pause() }
            return .success
        }

        center.togglePlayPauseCommand.addTarget { _ in
            Task {
                let state = await HawkAudioEngine.shared.playbackState
                if state.isPlaying {
                    await HawkAudioEngine.shared.pause()
                } else {
                    await HawkAudioEngine.shared.resume()
                }
            }
            return .success
        }

        center.nextTrackCommand.addTarget { _ in
            Task {
                if let handler = await HawkAudioEngine.shared.onNextRequested {
                    await handler()
                } else if let nextSong = await QueueManager.shared.next() {
                    try? await HawkAudioEngine.shared.play(song: nextSong)
                }
            }
            return .success
        }

        center.previousTrackCommand.addTarget { _ in
            Task {
                if let handler = await HawkAudioEngine.shared.onPreviousRequested {
                    await handler()
                } else {
                    let curTime = await HawkAudioEngine.shared.currentTime()
                    if curTime > 3.0 {
                        await HawkAudioEngine.shared.seek(to: 0.0)
                    } else if let prevSong = await QueueManager.shared.previous() {
                        try? await HawkAudioEngine.shared.play(song: prevSong)
                    } else {
                        await HawkAudioEngine.shared.seek(to: 0.0)
                    }
                }
            }
            return .success
        }

        center.changePlaybackPositionCommand.addTarget { event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let targetPosition = posEvent.positionTime
            Task { await HawkAudioEngine.shared.seek(to: targetPosition) }
            return .success
        }
    }

    private func updateNowPlaying(song: Song) {
        var info = [String: Any]()
        info[MPMediaItemPropertyTitle] = song.title
        info[MPMediaItemPropertyArtist] = song.artist
        if let album = song.albumTitle {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        info[MPMediaItemPropertyPlaybackDuration] = song.duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime()
        info[MPNowPlayingInfoPropertyPlaybackRate] = Double(activePlayer.rate)

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        #if canImport(UIKit)
        if let artworkURL = song.artworkURL {
            let requestId = activePlayRequestId
            Task {
                if let data = try? await Self.loadBoundedArtwork(artworkURL),
                   requestId == activePlayRequestId,
                   let source = CGImageSourceCreateWithData(data as CFData, nil),
                   let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 512] as CFDictionary) {
                    let image = UIImage(cgImage: thumbnail)
                    var currentInfo = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                    let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                    currentInfo[MPMediaItemPropertyArtwork] = artwork
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = currentInfo
                }
            }
        }
        #endif
    }

    private func updateNowPlayingPlaybackRate(_ rate: Double) {
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime()
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = Double(playbackSpeed)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private static func loadBoundedArtwork(_ url: URL) async throws -> Data {
        let (bytes, response) = try await URLSession.shared.bytes(from: url)
        guard response.expectedContentLength <= 5 * 1024 * 1024 else { throw HawkError.networkError("Artwork too large") }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 5 * 1024 * 1024 else { throw HawkError.networkError("Artwork too large") }
            data.append(byte)
        }
        return data
    }
}
