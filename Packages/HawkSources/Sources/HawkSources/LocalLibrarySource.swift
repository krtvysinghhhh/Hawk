import Foundation
import AVFoundation
import HawkCore
import HawkSecurity

private actor LocalMetadataIndex {
    static let shared = LocalMetadataIndex()
    struct Entry: Sendable, Codable {
        let modified: Date?
        let size: Int?
        let song: Song
    }
    private var entries: [URL: Entry] = [:]
    private var dirty = false
    private let file: URL
    init() {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        file = directory.appendingPathComponent("HAWKLocalMetadata-v1.json")
        if let data = try? Data(contentsOf: file), data.count <= 32 * 1024 * 1024,
           let loaded = try? JSONDecoder().decode([URL: Entry].self, from: data) { entries = loaded }
    }
    func lookup(_ url: URL, modified: Date?, size: Int?) -> Song? {
        guard let entry = entries[url], entry.modified == modified, entry.size == size else { return nil }
        return entry.song
    }
    func insert(_ song: Song, url: URL, modified: Date?, size: Int?) {
        if entries.count >= 100_000 { entries.removeAll(keepingCapacity: true) }
        entries[url] = Entry(modified: modified, size: size, song: song)
        dirty = true
    }
    func flush() {
        guard dirty, let data = try? JSONEncoder().encode(entries), data.count <= 32 * 1024 * 1024 else { return }
        do { try data.write(to: file, options: .atomic); dirty = false } catch { /* Rebuildable cache; retain dirty state for retry. */ }
    }
}

/// Music provider scanning and importing audio files from the local iOS sandbox directory.
public final class LocalLibrarySource: MusicSourceProvider, @unchecked Sendable {
    public let sourceId = "local"
    public let displayName = "Local Files"
    public let capabilities: Set<SourceCapability> = [
        .search, .streamResolution, .highResolutionAudio
    ]

    private let libraryDirectory: URL

    public init(libraryDirectory: URL? = nil) {
        if let dir = libraryDirectory {
            self.libraryDirectory = dir
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            self.libraryDirectory = docs.appendingPathComponent("LocalMusic", isDirectory: true)
            try? FileManager.default.createDirectory(at: self.libraryDirectory, withIntermediateDirectories: true)
        }
    }

    /// Scans the local music directory and indexes all playable audio files.
    public func scanLocalTracks() async -> [Song] {
        var collectedURLs: [URL] = []
        if let enumerator = FileManager.default.enumerator(
            at: libraryDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            while let fileURL = enumerator.nextObject() as? URL {
                collectedURLs.append(fileURL)
            }
        }

        let supportedExtensions = ["mp3", "m4a", "flac", "wav", "alac", "aac", "aiff"]
        var songs: [Song] = []

        for fileURL in collectedURLs {
            guard supportedExtensions.contains(fileURL.pathExtension.lowercased()) else { continue }
            if let song = await extractMetadata(from: fileURL) {
                songs.append(song)
            }
        }

        await LocalMetadataIndex.shared.flush()
        return songs
    }

    public func search(query: String, filter: SearchFilter = .all) async throws -> [Song] {
        let all = await scanLocalTracks()
        guard !query.isEmpty else { return all }
        let q = query.lowercased()
        return all.filter {
            $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q)
        }
    }

    public func resolveStream(song: Song, qualityCeiling: AudioQuality = .lossless) async throws -> SourceStream {
        guard let localURL = song.localFileURL ?? URL(string: song.id),
              localURL.isFileURL,
              FileManager.default.fileExists(atPath: localURL.path) else {
            throw HawkError.streamNotFound(song.id)
        }

        return SourceStream(
            url: localURL,
            quality: song.sourceQuality ?? (["flac", "wav", "alac", "aiff"].contains(localURL.pathExtension.lowercased()) ? .lossless : .high),
            mimeType: "audio/\(localURL.pathExtension)",
            sourceId: sourceId
        )
    }

    private func extractMetadata(from fileURL: URL) async -> Song? {
        guard !Task.isCancelled,
              let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true else { return nil }
        if let cached = await LocalMetadataIndex.shared.lookup(fileURL, modified: values.contentModificationDate, size: values.fileSize) { return cached }
        let asset = AVURLAsset(url: fileURL)
        var title = fileURL.deletingPathExtension().lastPathComponent
        var artist = "Local Artist"
        var albumTitle: String?
        var artworkURL: URL?
        var duration: TimeInterval = 0

        if let dur = try? await asset.load(.duration) {
            duration = CMTimeGetSeconds(dur)
        }

        if let commonMetadata = try? await asset.load(.commonMetadata) {
            for item in commonMetadata {
                if let key = item.commonKey?.rawValue {
                    if key == AVMetadataKey.commonKeyTitle.rawValue,
                       let val = try? await item.load(.stringValue) {
                        title = val
                    } else if key == AVMetadataKey.commonKeyArtist.rawValue,
                              let val = try? await item.load(.stringValue) {
                        artist = val
                    } else if key == AVMetadataKey.commonKeyAlbumName.rawValue,
                              let val = try? await item.load(.stringValue) {
                        albumTitle = val
                    } else if key == AVMetadataKey.commonKeyArtwork.rawValue,
                              let data = try? await item.load(.dataValue),
                              data.count <= 20 * 1024 * 1024 {
                        artworkURL = cacheArtwork(data, for: fileURL)
                    }
                }
            }
        }

        let song = Song(
            id: fileURL.absoluteString,
            title: title,
            artist: artist,
            albumTitle: albumTitle,
            duration: duration,
            artworkURL: artworkURL,
            localFileURL: fileURL,
            sourceQuality: ["flac", "wav", "alac", "aiff"].contains(fileURL.pathExtension.lowercased()) ? .lossless : .high
        )
        await LocalMetadataIndex.shared.insert(song, url: fileURL, modified: values.contentModificationDate, size: values.fileSize)
        return song
    }

    private func cacheArtwork(_ data: Data, for audioURL: URL) -> URL? {
        let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("HAWKArtwork", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let key = CryptoUtils.sha256Hex(audioURL.absoluteString)
            let destination = root.appendingPathComponent("\(key).artwork")
            if !FileManager.default.fileExists(atPath: destination.path) {
                try data.write(to: destination, options: .atomic)
            }
            return destination
        } catch {
            return nil
        }
    }
}
