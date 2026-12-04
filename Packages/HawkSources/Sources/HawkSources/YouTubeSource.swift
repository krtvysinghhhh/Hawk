import Foundation
import HawkCore
import HawkSecurity
import HawkNetworking

/// Native YouTube Music provider querying YouTubei's public and authenticated endpoints.
public final class YouTubeSource: MusicSourceProvider, @unchecked Sendable {
    public let sourceId = "youtube"
    public let displayName = "YouTube Music"
    public let capabilities: Set<SourceCapability> = [
        .search, .streamResolution
    ]

    private let httpClient: HawkHttpClient
    private let keychain: KeychainStore

    public init(httpClient: HawkHttpClient = .shared, keychain: KeychainStore = .shared) {
        self.httpClient = httpClient
        self.keychain = keychain
    }

    // MARK: - Search
    public func search(query: String, filter: SearchFilter = .all) async throws -> [Song] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }

        guard let url = URL(string: "https://music.youtube.com/youtubei/v1/search") else {
            throw HawkError.networkError("Invalid YouTube Music URL")
        }

        let headers = standardHeaders()

        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": "1.20250101.01.00",
                    "hl": "en",
                    "gl": "US"
                ]
            ],
            "query": query
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            throw HawkError.decodeError("Failed to serialize search payload")
        }

        let (data, response) = try await httpClient.request(
            url: url,
            method: "POST",
            headers: headers,
            body: bodyData
        )

        guard (200...299).contains(response.statusCode) else {
            throw HawkError.invalidResponse(response.statusCode)
        }

        return try parseSearchResults(from: data)
    }

    // MARK: - Stream Resolution
    public func resolveStream(song: Song, qualityCeiling: AudioQuality = .high) async throws -> SourceStream {
        if song.sourceId != sourceId, song.providerIdentifiers[sourceId] == nil {
            let matches = try await search(query: "\(song.title) \(song.artist)")
            let ranked = matches.map { candidate in
                (candidate, TrackMatcher.matchScore(titleA: song.title, artistA: song.artist, durationA: song.duration,
                                                    titleB: candidate.title, artistB: candidate.artist, durationB: candidate.duration))
            }.sorted { $0.1 > $1.1 }
            guard let match = ranked.first, match.1 >= TrackMatcher.confidenceThreshold else {
                throw HawkError.streamNotFound(song.title)
            }
            return try await resolveStream(song: match.0, qualityCeiling: qualityCeiling)
        }
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player") else {
            throw HawkError.networkError("Invalid YouTube Player URL")
        }

        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "IOS",
                    "clientVersion": "19.29.1",
                    "deviceModel": "iPhone13,2",
                    "hl": "en",
                    "gl": "US"
                ]
            ],
            "videoId": song.providerIdentifiers[sourceId] ?? song.id,
            "playbackContext": [
                "contentPlaybackContext": [
                    "html5Preference": "HTML5_PREF_WANTS"
                ]
            ]
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            throw HawkError.decodeError("Failed to encode player request")
        }

        let headers = [
            "Content-Type": "application/json",
            "User-Agent": "com.google.ios.youtube/19.29.1 (iPhone13,2; U; CPU iOS 17_0 like Mac OS X; en_US)",
            "x-youtube-client-name": "5",
            "x-youtube-client-version": "19.29.1"
        ]

        let (data, response) = try await httpClient.request(
            url: url,
            method: "POST",
            headers: headers,
            body: bodyData
        )

        guard (200...299).contains(response.statusCode) else {
            throw HawkError.invalidResponse(response.statusCode)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let streamingData = json["streamingData"] as? [String: Any],
              let adaptiveFormats = streamingData["adaptiveFormats"] as? [[String: Any]] else {
            throw HawkError.streamNotFound(song.id)
        }

        // Filter and pick highest bitrate audio format conforming to quality ceiling
        let audioFormats = adaptiveFormats.filter { format in
            guard let mimeType = format["mimeType"] as? String else { return false }
            return mimeType.hasPrefix("audio/mp4") && mimeType.contains("mp4a")
        }

        let sorted = audioFormats.sorted { f1, f2 in
            let b1 = f1["bitrate"] as? Int ?? 0
            let b2 = f2["bitrate"] as? Int ?? 0
            return b1 > b2
        }

        for format in sorted {
            guard let urlString = format["url"] as? String,
                  let streamURL = URL(string: urlString) else { continue }
            let bitrate = (format["bitrate"] as? Int ?? 128000) / 1000
            let mimeType = format["mimeType"] as? String ?? "audio/mp4"

            if bitrate <= qualityCeiling.maxKbps {
                return SourceStream(
                    url: streamURL,
                    quality: bitrate >= 256 ? .high : .standard,
                    mimeType: mimeType,
                    sourceId: sourceId
                )
            }
        }

        throw HawkError.streamNotFound(song.id)
    }

    // MARK: - Private Helpers
    private func standardHeaders() -> [String: String] {
        [
            "Content-Type": "application/json",
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36",
            "x-youtube-client-name": "67",
            "x-youtube-client-version": "1.20250101.01.00",
            "x-origin": "https://music.youtube.com"
        ]
    }

    func parseSearchResults(from data: Data) throws -> [Song] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HawkError.decodeError("YouTube Music search returned malformed JSON")
        }
        guard json["contents"] != nil || json["continuationContents"] != nil else {
            throw HawkError.decodeError("YouTube Music search response did not contain search contents")
        }

        var results: [Song] = []

        // Navigate YouTube Music sectionListRenderer / musicShelfRenderer JSON tree
        func traverse(obj: Any) {
            if let dict = obj as? [String: Any] {
                if let renderer = dict["musicResponsiveListItemRenderer"] as? [String: Any] {
                    if let song = extractSong(from: renderer) {
                        results.append(song)
                    }
                } else {
                    for (_, val) in dict {
                        traverse(obj: val)
                    }
                }
            } else if let arr = obj as? [Any] {
                for item in arr {
                    traverse(obj: item)
                }
            }
        }

        traverse(obj: json)
        return results
    }

    private func extractSong(from renderer: [String: Any]) -> Song? {
        // Extract video ID from flexColumns
        guard let playlistItemData = renderer["playlistItemData"] as? [String: Any],
              let videoId = playlistItemData["videoId"] as? String else {
            return nil
        }

        guard let flexColumns = renderer["flexColumns"] as? [[String: Any]],
              !flexColumns.isEmpty else { return nil }

        // Column 0: Title
        var title = "Unknown Title"
        if let col0 = flexColumns.first,
           let textRenderer0 = col0["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
           let text = textRenderer0["text"] as? [String: Any],
           let runs = text["runs"] as? [[String: Any]],
           let firstRun = runs.first,
           let titleText = firstRun["text"] as? String {
            title = titleText
        }

        let metadata = flexColumns.dropFirst().flatMap { column -> [[String: Any]] in
            let renderer = column["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any]
            let text = renderer?["text"] as? [String: Any]
            return text?["runs"] as? [[String: Any]] ?? []
        }
        func pageType(_ run: [String: Any]) -> String? {
            let endpoint = run["navigationEndpoint"] as? [String: Any]
            let browse = endpoint?["browseEndpoint"] as? [String: Any]
            let context = browse?["browseEndpointContextSupportedConfigs"] as? [String: Any]
            let config = context?["browseEndpointContextMusicConfig"] as? [String: Any]
            return config?["pageType"] as? String
        }
        let artistNames = metadata.filter {
            ["MUSIC_PAGE_TYPE_ARTIST", "MUSIC_PAGE_TYPE_USER_CHANNEL"].contains(pageType($0) ?? "")
        }.compactMap { $0["text"] as? String }
        let fallbackArtist = metadata.compactMap { $0["text"] as? String }.first {
            let value = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            let typeLabels = ["song", "video", "album", "artist", "playlist", "single", "ep"]
            return !value.isEmpty && value != "•" && !typeLabels.contains(value.lowercased())
                && parseDuration(value) == 0
        }
        let artist = artistNames.isEmpty ? (fallbackArtist ?? "Unknown Artist") : artistNames.joined(separator: ", ")
        let album = metadata.first { pageType($0) == "MUSIC_PAGE_TYPE_ALBUM" }
        let albumEndpoint = album?["navigationEndpoint"] as? [String: Any]
        let albumBrowse = albumEndpoint?["browseEndpoint"] as? [String: Any]
        let fixedColumns = renderer["fixedColumns"] as? [[String: Any]] ?? []
        let fixedDurations = fixedColumns.flatMap { column -> [String] in
            let cell = column["musicResponsiveListItemFixedColumnRenderer"] as? [String: Any]
            let text = cell?["text"] as? [String: Any]
            let runs = text?["runs"] as? [[String: Any]] ?? []
            return runs.compactMap { $0["text"] as? String }
        }
        let duration = (fixedDurations + metadata.compactMap { $0["text"] as? String })
            .lazy.map(parseDuration).first { $0 > 0 } ?? 0
        let isVideo = metadata.contains { ($0["text"] as? String)?.lowercased() == "video" }

        // Artwork
        var artworkURL: URL?
        if let thumbnail = renderer["thumbnail"] as? [String: Any],
           let musicThumbnailRenderer = thumbnail["musicThumbnailRenderer"] as? [String: Any],
           let thumb = musicThumbnailRenderer["thumbnail"] as? [String: Any],
           let thumbs = thumb["thumbnails"] as? [[String: Any]],
           let best = thumbs.last,
           let urlString = best["url"] as? String {
            artworkURL = URL(string: urlString)
        }

        return Song(
            id: videoId,
            title: title,
            artist: artist,
            albumTitle: album?["text"] as? String,
            albumId: albumBrowse?["browseId"] as? String,
            duration: duration,
            artworkURL: artworkURL,
            isVideo: isVideo,
            sourceId: sourceId,
            providerIdentifiers: [sourceId: videoId]
        )
    }

    private func parseDuration(_ text: String) -> TimeInterval {
        let fields = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ":")
        let parts = fields.compactMap(Int.init)
        guard fields.count == parts.count, (2...3).contains(parts.count),
              parts[0] >= 0, parts[0] < 10_000,
              parts.dropFirst().allSatisfy({ (0..<60).contains($0) }) else { return 0 }
        if parts.count == 2 {
            return TimeInterval(parts[0] * 60 + parts[1])
        } else if parts.count == 3 {
            return TimeInterval(parts[0] * 3600 + parts[1] * 60 + parts[2])
        }
        return 0
    }
}
