import Foundation
import AVFoundation
import HawkCore
import HawkSecurity

public enum DownloadState: Sendable, Equatable {
    case idle
    case queued
    case downloading(progress: Double)
    case paused(resumeData: Data?)
    case completed(localURL: URL)
    case failed(String)
    case cancelled

    public var isCompleted: Bool {
        if case .completed = self { return true }
        return false
    }

    public var isDownloading: Bool {
        if case .downloading = self { return true }
        return false
    }

    public var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }
}

public struct DownloadActivity: Sendable, Identifiable {
    public var id: String { song.id }
    public let song: Song
    public let state: DownloadState
}

/// Actor orchestrating offline song downloads, lifecycle management, progress tracking, and sandboxed storage.
public actor DownloadManager {
    public static let shared = DownloadManager()

    private let downloadsDirectory: URL
    private let indexFileURL: URL
    private var activeStates: [String: DownloadState] = [:]
    private var downloadedSongs: [String: Song] = [:]
    private var activeDownloadTasks: [String: Task<Void, Error>] = [:]
    private var generations: [String: UUID] = [:]
    private var pendingSongs: [String: Song] = [:]
    public private(set) var revision: UInt64 = 0
    private let maximumDownloadBytes: Int64 = 500 * 1024 * 1024

    public init(downloadsDirectory: URL? = nil) {
        let dir: URL
        if let customDir = downloadsDirectory {
            dir = customDir
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            dir = docs.appendingPathComponent("Downloads", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        self.downloadsDirectory = dir
        let indexURL = dir.appendingPathComponent("downloads_index.json")
        self.indexFileURL = indexURL

        var loaded: [String: Song] = [:]
        if let data = try? Data(contentsOf: indexURL),
           let list = try? JSONDecoder().decode([Song].self, from: data) {
            for song in list {
                if let url = song.localFileURL,
                   FileManager.default.fileExists(atPath: url.path),
                   let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                   (attrs[.size] as? Int64 ?? 0) > 1024 {
                    loaded[song.id] = song
                }
            }
        }
        self.downloadedSongs = loaded
    }

    // MARK: - Query Status
    public func getActivities() -> [DownloadActivity] {
        pendingSongs.values.compactMap { song in
            guard let state = activeStates[song.id], !state.isCompleted, state != .cancelled else { return nil }
            return DownloadActivity(song: song, state: state)
        }.sorted { $0.song.title < $1.song.title }
    }
    public func getDownloadedSongs() -> [Song] {
        Array(downloadedSongs.values)
    }

    public func isDownloaded(songId: String) -> Bool {
        guard let song = downloadedSongs[songId], let url = song.localFileURL else { return false }
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        return size > 1024
    }

    public func getState(songId: String) -> DownloadState {
        if let state = activeStates[songId] {
            return state
        }
        if isDownloaded(songId: songId), let song = downloadedSongs[songId], let url = song.localFileURL {
            return .completed(localURL: url)
        }
        return .idle
    }

    // MARK: - Download Lifecycle
    public func download(song: Song) async throws {
        if isDownloaded(songId: song.id) {
            return
        }

        if let existing = activeDownloadTasks[song.id] {
            return try await existing.value
        }
        let restoredTransfer = await BackgroundDownloadSession.shared.hasTransfer(songId: song.id)
        if let existing = activeDownloadTasks[song.id] { return try await existing.value }
        if restoredTransfer {
            pendingSongs[song.id] = song
            activeStates[song.id] = .downloading(progress: 0)
            return
        }
        guard activeDownloadTasks.count < 3 else { throw HawkError.networkError("Three downloads are already active. Please retry after one completes.") }
        activeStates[song.id] = .queued
        pendingSongs[song.id] = song
        let generation = UUID()
        generations[song.id] = generation

        let task = Task<Void, Error> { [weak self] in
            guard let self = self else { return }

            // 1. Resolve stream URL
            let stream = try await SourceResolver.shared.resolve(song: song, qualityCeiling: .high)
            try Task.checkCancellation()

            await self.updateState(songId: song.id, state: .downloading(progress: 0.25), generation: generation)

            let storageId = String(CryptoUtils.sha256Hex(song.id).prefix(40))
            let rawExtension = stream.url.pathExtension.lowercased()
            let allowedExtensions = Set(["m4a", "mp3", "aac", "flac", "wav", "aiff", "caf"])
            let fileExtension = allowedExtensions.contains(rawExtension) ? rawExtension : "m4a"
            let destinationURL = self.downloadsDirectory.appendingPathComponent("\(storageId).\(fileExtension)")

            // 2. Fetch media bytes
            let (tempURL, response) = try await BackgroundDownloadSession.shared.download(song: song, url: stream.url, headers: stream.headers)
            defer { BackgroundDownloadSession.shared.processingFinished() }
            defer { try? FileManager.default.removeItem(at: tempURL) }
            try Task.checkCancellation()

            guard let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) else {
                await self.updateState(songId: song.id, state: .failed("HTTP response status error"), generation: generation)
                throw HawkError.networkError("Download failed with HTTP status")
            }
            if httpResponse.expectedContentLength > self.maximumDownloadBytes {
                throw HawkError.storageError("Download exceeds the 500 MB offline-file limit")
            }
            if let mime = httpResponse.mimeType?.lowercased(),
               !mime.hasPrefix("audio/"), mime != "application/octet-stream" {
                throw HawkError.decodeError("Server returned non-audio content (\(mime))")
            }

            await self.updateState(songId: song.id, state: .downloading(progress: 0.85), generation: generation)

            // 3. Move and verify file integrity
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path),
                  let fileSize = attrs[.size] as? Int64, fileSize > 1024 else {
                await self.updateState(songId: song.id, state: .failed("File integrity check failed: zero-byte file"), generation: generation)
                throw HawkError.storageError("Downloaded audio file was empty or corrupted")
            }
            guard fileSize <= self.maximumDownloadBytes else {
                throw HawkError.storageError("Download exceeds the 500 MB offline-file limit")
            }
            let asset = AVURLAsset(url: tempURL)
            guard (try? await asset.load(.isPlayable)) == true else {
                throw HawkError.decodeError("Downloaded file is not a playable media asset")
            }
            try Task.checkCancellation()
            try await self.validateGeneration(songId: song.id, generation: generation)
            let stagingURL = destinationURL.appendingPathExtension("\(generation.uuidString).pending")
            try? FileManager.default.removeItem(at: stagingURL)
            try FileManager.default.moveItem(at: tempURL, to: stagingURL)
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: stagingURL)
            } else {
                try FileManager.default.moveItem(at: stagingURL, to: destinationURL)
            }

            // 4. Update index
            let downloadedSong = Song(
                id: song.id,
                title: song.title,
                artist: song.artist,
                artists: song.artists,
                albumTitle: song.albumTitle,
                albumId: song.albumId,
                duration: song.duration,
                durationText: song.durationText,
                artworkURL: song.artworkURL,
                queueTier: song.queueTier,
                queueEntryId: song.queueEntryId,
                localFileURL: destinationURL,
                sourceQuality: stream.quality,
                isVideo: song.isVideo,
                isLiked: song.isLiked,
                isrc: song.isrc,
                mediaUri: song.mediaUri,
                sourceId: song.sourceId,
                version: song.version,
                providerIdentifiers: song.providerIdentifiers,
                explicitStatus: song.explicitStatus
            )

            try await self.saveCompletedDownload(song: downloadedSong, url: destinationURL, generation: generation)
            BackgroundDownloadSession.shared.discardResumeData(songId: song.id)
        }

        activeDownloadTasks[song.id] = task

        do {
            try await task.value
            guard generations[song.id] == generation else { return }
            activeDownloadTasks.removeValue(forKey: song.id)
        } catch {
            guard generations[song.id] == generation else { return }
            activeDownloadTasks.removeValue(forKey: song.id)
            if activeStates[song.id]?.isPaused == true || activeStates[song.id] == .cancelled {
                // User intent wins over a late worker cancellation callback.
            } else if error is CancellationError {
                activeStates[song.id] = .cancelled
            } else {
                activeStates[song.id] = .failed(error.localizedDescription)
                throw error
            }
        }
    }

    private func updateState(songId: String, state: DownloadState, generation: UUID) {
        guard generations[songId] == generation else { return }
        self.activeStates[songId] = state
    }

    private func validateGeneration(songId: String, generation: UUID) throws {
        guard generations[songId] == generation else { throw CancellationError() }
    }

    func receiveBackgroundProgress(songId: String, progress: Double) {
        guard activeStates[songId]?.isDownloading == true else { return }
        activeStates[songId] = .downloading(progress: min(1, max(0, progress)))
    }

    func recoverBackgroundDownload(song: Song, stagedURL: URL, response: URLResponse) async {
        defer { try? FileManager.default.removeItem(at: stagedURL) }
        do {
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let size = try stagedURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size > 1024, size <= maximumDownloadBytes else {
                throw HawkError.storageError("Recovered download failed integrity validation")
            }
            guard try await AVURLAsset(url: stagedURL).load(.isPlayable) else {
                throw HawkError.decodeError("Recovered download is not playable")
            }
            let suffix = response.url?.pathExtension.lowercased() ?? "m4a"
            let allowed = Set(["m4a", "mp3", "aac", "flac", "wav", "aiff", "caf"])
            let fileExtension = allowed.contains(suffix) ? suffix : "m4a"
            let destination = downloadsDirectory.appendingPathComponent(String(CryptoUtils.sha256Hex(song.id).prefix(40)) + "." + fileExtension)
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: stagedURL)
            } else { try FileManager.default.moveItem(at: stagedURL, to: destination) }
            let generation = UUID()
            generations[song.id] = generation
            try saveCompletedDownload(song: song.storedLocally(at: destination, quality: .high), url: destination, generation: generation)
        } catch { activeStates[song.id] = .failed(error.localizedDescription) }
    }

    private func saveCompletedDownload(song: Song, url: URL, generation: UUID) throws {
        try validateGeneration(songId: song.id, generation: generation)
        var candidate = downloadedSongs
        candidate[song.id] = song
        try saveIndex(candidate)
        downloadedSongs = candidate
        revision &+= 1
        pendingSongs.removeValue(forKey: song.id)
        activeStates[song.id] = .completed(localURL: url)
    }

    public func pause(songId: String) {
        generations[songId] = UUID()
        let cancelledTransfer = BackgroundDownloadSession.shared.pause(songId: songId)
        if let task = activeDownloadTasks[songId] {
            if !cancelledTransfer { task.cancel() }
            activeDownloadTasks.removeValue(forKey: songId)
        }
        activeStates[songId] = .paused(resumeData: nil)
    }

    public func resume(song: Song) async throws {
        try await download(song: song)
    }

    public func cancel(songId: String) {
        pendingSongs.removeValue(forKey: songId)
        generations[songId] = UUID()
        BackgroundDownloadSession.shared.cancel(songId: songId)
        if let task = activeDownloadTasks[songId] {
            task.cancel()
            activeDownloadTasks.removeValue(forKey: songId)
        }
        activeStates[songId] = .cancelled
    }

    public func retry(song: Song) async throws {
        cancel(songId: song.id)
        try await download(song: song)
    }

    public func deleteDownload(songId: String) throws {
        cancel(songId: songId)
        guard let song = downloadedSongs[songId], let url = song.localFileURL else { return }
        let root = downloadsDirectory.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard url.isFileURL, url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root) else {
            throw HawkError.storageError("Refusing to remove a file outside the offline library")
        }
        let staged = downloadsDirectory.appendingPathComponent(".delete-\(UUID().uuidString)")
        let exists = FileManager.default.fileExists(atPath: url.path)
        if exists { try FileManager.default.moveItem(at: url, to: staged) }
        var candidate = downloadedSongs
        candidate.removeValue(forKey: songId)
        do { try saveIndex(candidate) }
        catch {
            if exists { try? FileManager.default.moveItem(at: staged, to: url) }
            throw error
        }
        downloadedSongs = candidate
        revision &+= 1
        activeStates.removeValue(forKey: songId)
        if exists { try FileManager.default.removeItem(at: staged) }
    }

    public func clearAllDownloads() throws {
        for id in Array(activeDownloadTasks.keys) {
            cancel(songId: id)
        }
        for id in Array(downloadedSongs.keys) { try deleteDownload(songId: id) }
        activeStates.removeAll()
    }

    public func totalDownloadedBytes() -> Int64 {
        var total: Int64 = 0
        for (_, song) in downloadedSongs {
            guard let url = song.localFileURL,
                  let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? Int64 else { continue }
            total += size
        }
        return total
    }

    // MARK: - Persistence
    private func saveIndex(_ songs: [String: Song]) throws {
        let data = try JSONEncoder().encode(Array(songs.values))
        try data.write(to: indexFileURL, options: .atomic)
        _ = try JSONDecoder().decode([Song].self, from: Data(contentsOf: indexFileURL))
    }
}
