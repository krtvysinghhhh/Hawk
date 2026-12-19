import Foundation
import HawkCore
import Darwin

public struct ImportedTrackItem: Sendable, Identifiable {
    public let id: Int
    public let title: String
    public let artist: String
    public let duration: TimeInterval
    public let matchedSong: Song?
    public let matchConfidence: Double

    public init(id: Int, title: String, artist: String, duration: TimeInterval = 0, matchedSong: Song? = nil, matchConfidence: Double = 0) {
        self.id = id
        self.title = title
        self.artist = artist
        self.duration = duration
        self.matchedSong = matchedSong
        self.matchConfidence = matchConfidence
    }
}

public struct PlaylistImportResult: Sendable {
    public let playlistTitle: String
    public let orderedTracks: [ImportedTrackItem]
    public init(playlistTitle: String, orderedTracks: [ImportedTrackItem]) {
        self.playlistTitle = playlistTitle
        self.orderedTracks = orderedTracks
    }
    public var totalTracks: Int { orderedTracks.count }
    public var matchedTracks: [Song] { orderedTracks.filter { $0.matchConfidence >= TrackMatcher.confidenceThreshold }.compactMap(\.matchedSong) }
    public var ambiguousTracks: [ImportedTrackItem] { orderedTracks.filter { $0.matchedSong != nil && $0.matchConfidence >= 0.40 && $0.matchConfidence < TrackMatcher.confidenceThreshold } }
    public var missingTracks: [ImportedTrackItem] { orderedTracks.filter { $0.matchedSong == nil || $0.matchConfidence < 0.40 } }

    public var successRate: Double {
        guard totalTracks > 0 else { return 0 }
        return Double(matchedTracks.count) / Double(totalTracks)
    }
}

/// URLSession delegate enforcing redirect destination validation, redirect loop detection,
/// and maximum redirect depth limits.
final class SafeRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private var redirectCount: Int = 0
    private var visitedURLs: Set<String> = []
    private let maxRedirects: Int = 5

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        redirectCount += 1
        if redirectCount > maxRedirects {
            // Excessive redirects - abort
            completionHandler(nil)
            return
        }

        guard let newURL = request.url else {
            completionHandler(nil)
            return
        }

        let canonical = newURL.absoluteString
        if visitedURLs.contains(canonical) {
            // Cyclic redirect loop detected - abort
            completionHandler(nil)
            return
        }
        visitedURLs.insert(canonical)

        // Strict revalidation of redirect target URL and its resolved IP address
        if !UniversalPlaylistImporter.isSafeRemoteURL(newURL) {
            // Public-to-private redirect blocked!
            completionHandler(nil)
            return
        }

        completionHandler(request)
    }
}

/// Universal playlist import and export architecture supporting M3U/M3U8, and JSON,
/// with HLS manifest isolation, advanced SSRF/DNS-rebinding protection, and DoS payload caps.
public enum UniversalPlaylistImporter {

    public static let maxPayloadBytes: Int = 5 * 1024 * 1024 // 5 MB ceiling
    public static let maxTimeoutInterval: TimeInterval = 15.0 // 15 seconds

    // MARK: - M3U8 Export
    public static func exportToM3U8(playlist: Playlist) -> String {
        func clean(_ value: String) -> String {
            value.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
        }
        var lines = ["#EXTM3U", "#PLAYLIST:\(clean(playlist.title))"]
        for (position, song) in playlist.songs.enumerated() {
            let dur = song.duration.isFinite && song.duration > 0 ? Int(min(song.duration, 315_576_000)) : -1
            lines.append("#EXTINF:\(dur),\(clean(song.artist)) - \(clean(song.title))")
            if let local = song.localFileURL, local.isFileURL {
                lines.append("./" + clean(local.lastPathComponent))
            } else {
                // Never export absolute paths, provider URLs, query parameters or credentials.
                lines.append("#HAWK-CATALOG-ID:\(position)")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - JSON Export
    public static func exportToJSON(playlist: Playlist) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let portable = playlist.songs.enumerated().map { index, song in
            Song(id: "entry-\(index)", title: song.title, artist: song.artist,
                 albumTitle: song.albumTitle, duration: song.duration)
        }
        var object = try JSONSerialization.jsonObject(with: encoder.encode(
            Playlist(title: playlist.title, songs: portable, dateCreated: playlist.dateCreated,
                     dateModified: playlist.dateModified))) as? [String: Any] ?? [:]
        object["schemaVersion"] = 1
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    // MARK: - HLS vs M3U Validation
    public static func isHLSManifest(content: String) -> Bool {
        content.contains("#EXT-X-TARGETDURATION") ||
        content.contains("#EXT-X-STREAM-INF") ||
        content.contains("#EXT-X-MEDIA-SEQUENCE") ||
        content.contains("#EXT-X-PLAYLIST-TYPE") ||
        content.contains("#EXT-X-KEY") ||
        content.contains("#EXT-X-MAP")
    }

    // MARK: - M3U / M3U8 Parsing
    public static func parseM3U(content: String) -> (title: String, tracks: [(title: String, artist: String, duration: TimeInterval)]) {
        if isHLSManifest(content: content) {
            return (title: "HLS Stream (Ignored)", tracks: [])
        }

        var tracks: [(title: String, artist: String, duration: TimeInterval)] = []
        var playlistTitle = "Imported Playlist"

        let lines = content.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}")).components(separatedBy: .newlines)
        var pendingDuration: TimeInterval = 0
        var pendingArtist = "Unknown Artist"
        var pendingTitle = "Unknown Title"

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("#PLAYLIST:") {
                playlistTitle = line.replacingOccurrences(of: "#PLAYLIST:", with: "").trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("#EXTINF:") {
                pendingArtist = "Unknown Artist"
                pendingTitle = "Unknown Title"
                pendingDuration = 0
                let meta = line.replacingOccurrences(of: "#EXTINF:", with: "")
                let parts = meta.components(separatedBy: ",")
                if let durStr = parts.first, let sec = Double(durStr), sec.isFinite {
                    pendingDuration = max(0, sec)
                }
                if parts.count > 1 {
                    let fullInfo = parts[1...].joined(separator: ",")
                    let songParts = fullInfo.components(separatedBy: " - ")
                    if songParts.count >= 2 {
                        pendingArtist = songParts[0].trimmingCharacters(in: .whitespaces)
                        pendingTitle = songParts[1...].joined(separator: " - ").trimmingCharacters(in: .whitespaces)
                    } else {
                        pendingTitle = fullInfo.trimmingCharacters(in: .whitespaces)
                    }
                }
            } else if !line.hasPrefix("#") || line.hasPrefix("#HAWK-CATALOG-ID:") {
                if pendingTitle == "Unknown Title" && !line.hasPrefix("#") {
                    let file = line.replacingOccurrences(of: "\\", with: "/").split(separator: "?").first
                    pendingTitle = URL(fileURLWithPath: String(file ?? "")).deletingPathExtension().lastPathComponent
                }
                if !pendingTitle.isEmpty {
                    tracks.append((title: pendingTitle, artist: pendingArtist, duration: pendingDuration))
                }
                pendingDuration = 0
                pendingArtist = "Unknown Artist"
                pendingTitle = "Unknown Title"
            }
        }

        return (title: playlistTitle, tracks: tracks)
    }

    // MARK: - JSON Import
    public static func parseJSON(data: Data) throws -> Playlist {
        guard data.count <= maxPayloadBytes else { throw HawkError.decodeError("Playlist exceeds 5 MB") }
        if let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
           let schema = object["schemaVersion"], schema as? Int != 1 {
            throw HawkError.decodeError("Unsupported playlist version")
        }
        if let playlist = try? JSONDecoder().decode(Playlist.self, from: data) {
            return playlist
        }
        if let songs = try? JSONDecoder().decode([Song].self, from: data) {
            return Playlist(title: "Imported JSON Playlist", songs: songs)
        }
        throw HawkError.decodeError("JSON data does not match known playlist schemas")
    }

    // MARK: - Advanced SSRF & DNS Rebinding Protection
    public static func isPrivateOrReservedIPv4(_ addr: in_addr) -> Bool {
        let ip = CFSwapInt32BigToHost(addr.s_addr)
        // 0.0.0.0/8 (Current network)
        if (ip & 0xFF000000) == 0x00000000 { return true }
        // 10.0.0.0/8 (Private RFC 1918)
        if (ip & 0xFF000000) == 0x0A000000 { return true }
        // 100.64.0.0/10 (Carrier-grade NAT RFC 6598)
        if (ip & 0xFFC00000) == 0x64400000 { return true }
        // 127.0.0.0/8 (Loopback RFC 1122)
        if (ip & 0xFF000000) == 0x7F000000 { return true }
        // 169.254.0.0/16 (Link-local RFC 3927)
        if (ip & 0xFFFF0000) == 0xA9FE0000 { return true }
        // 172.16.0.0/12 (Private RFC 1918)
        if (ip & 0xFFF00000) == 0xAC100000 { return true }
        // 192.0.0.0/24 (IETF Protocol Assignments)
        if (ip & 0xFFFFFF00) == 0xC0000000 { return true }
        // 192.0.2.0/24 (TEST-NET-1)
        if (ip & 0xFFFFFF00) == 0xC0000200 { return true }
        // 192.88.99.0/24 (6to4 Relay)
        if (ip & 0xFFFFFF00) == 0xC0586300 { return true }
        // 192.168.0.0/16 (Private RFC 1918)
        if (ip & 0xFFFF0000) == 0xC0A80000 { return true }
        // 198.18.0.0/15 (Benchmarking)
        if (ip & 0xFFFE0000) == 0xC6120000 { return true }
        // 198.51.100.0/24 (TEST-NET-2)
        if (ip & 0xFFFFFF00) == 0xC6336400 { return true }
        // 203.0.113.0/24 (TEST-NET-3)
        if (ip & 0xFFFFFF00) == 0xCB007100 { return true }
        // 224.0.0.0/4 (Multicast RFC 5771)
        if (ip & 0xF0000000) == 0xE0000000 { return true }
        // 240.0.0.0/4 (Reserved RFC 1112)
        if (ip & 0xF0000000) == 0xF0000000 { return true }
        // 255.255.255.255/32 (Broadcast)
        if ip == 0xFFFFFFFF { return true }
        return false
    }

    public static func isPrivateOrReservedIPv6(_ addr: in6_addr) -> Bool {
        var bytes = [UInt8](repeating: 0, count: 16)
        var temp = addr
        memcpy(&bytes, &temp, 16)
        // Only ordinary global unicast is permitted. This also rejects IPv4
        // compatible/translation forms and scoped or unallocated destinations.
        if bytes[0] & 0xE0 != 0x20 { return true }
        // 6to4 and Teredo/special-purpose ranges can encapsulate private IPv4.
        if bytes[0] == 0x20 && bytes[1] == 0x02 { return true }
        if bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] <= 1 { return true }

        // Loopback ::1
        var isLoopback = true
        for i in 0..<15 { if bytes[i] != 0 { isLoopback = false; break } }
        if isLoopback && bytes[15] == 1 { return true }

        // Unspecified ::
        var isUnspecified = true
        for i in 0..<16 { if bytes[i] != 0 { isUnspecified = false; break } }
        if isUnspecified { return true }

        // IPv4-mapped IPv6 (::ffff:0:0/96)
        var isIPv4Mapped = true
        for i in 0..<10 { if bytes[i] != 0 { isIPv4Mapped = false; break } }
        if bytes[10] != 0xFF || bytes[11] != 0xFF { isIPv4Mapped = false }
        if isIPv4Mapped {
            var v4addr = in_addr()
            memcpy(&v4addr, &bytes[12], 4)
            return isPrivateOrReservedIPv4(v4addr)
        }

        // Unique Local Address (fc00::/7)
        if (bytes[0] & 0xFE) == 0xFC { return true }

        // Link-Local Unicast (fe80::/10)
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true }

        // Site-Local (fec0::/10)
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0xC0 { return true }

        // Multicast (ff00::/8)
        if bytes[0] == 0xFF { return true }

        // Documentation (2001:db8::/32)
        if bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0D && bytes[3] == 0xB8 { return true }

        return false
    }

    /// Resolves hostname via DNS and verifies that NO resolved address belongs to private or reserved IP ranges.
    public static func validateHostNotPrivate(_ host: String) -> Bool {
        let cleanHost = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        var hints = addrinfo(
            ai_flags: AI_DEFAULT,
            ai_family: AF_UNSPEC,
            ai_socktype: SOCK_STREAM,
            ai_protocol: IPPROTO_TCP,
            ai_addrlen: 0,
            ai_canonname: nil,
            ai_addr: nil,
            ai_next: nil
        )

        var res: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(cleanHost, nil, &hints, &res)
        guard status == 0, let resHead = res else {
            return false // Invalid or unresolvable hostname
        }
        defer { freeaddrinfo(resHead) }

        var ptr: UnsafeMutablePointer<addrinfo>? = resHead
        while let current = ptr {
            let family = current.pointee.ai_family
            if family == AF_INET {
                let sockAddrIn = current.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                if isPrivateOrReservedIPv4(sockAddrIn.sin_addr) {
                    return false
                }
            } else if family == AF_INET6 {
                let sockAddrIn6 = current.pointee.ai_addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
                if isPrivateOrReservedIPv6(sockAddrIn6.sin6_addr) {
                    return false
                }
            }
            ptr = current.pointee.ai_next
        }

        return true
    }

    /// Validates URL against SSRF, credential stuffing, invalid encodings, and private destination networks.
    public static func isSafeRemoteURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), (scheme == "https" || scheme == "http") else {
            return false
        }
        // Reject user-info embedded credentials (e.g. http://user:pass@host/)
        guard url.user == nil && url.password == nil else {
            return false
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }

        // Reject percent-encoded host representations (e.g. %31%32%37.0.0.1)
        if host.contains("%") {
            return false
        }

        // Reject octal notation (e.g. 0177.0.0.1) or hex IP notation (0x7f000001)
        let parts = host.split(separator: ".")
        if parts.count == 4 {
            for p in parts {
                if p.hasPrefix("0x") || (p.count > 1 && p.hasPrefix("0")) {
                    return false
                }
            }
        }

        // Common literal shortcuts: localhost, local domains, link-local metadata
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") {
            return false
        }

        // DNS resolution check: validates all returned IPv4 and IPv6 addresses against private/reserved ranges
        return validateHostNotPrivate(host)
    }

    // MARK: - Safe URL Importer
    public static func fetchTracksFromURL(_ urlString: String) async throws -> (title: String, tracks: [(title: String, artist: String, duration: TimeInterval)]) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = URL(string: trimmed)?.host?.lowercased() ?? ""
        if trimmed.lowercased().hasPrefix("spotify:") || host == "spotify.com" || host.hasSuffix(".spotify.com") || host == "spotify.link" {
            throw HawkError.networkError("Spotify link imports are unavailable. Choose an M3U or HAWK JSON file.")
        }

        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https" else {
            throw HawkError.networkError("Invalid or restricted remote playlist URL. Only public HTTP/HTTPS playlists are supported.")
        }

        let data = try await PinnedPlaylistFetcher.fetch(url)

        if let stringContent = String(data: data, encoding: .utf8) {
            if isHLSManifest(content: stringContent) {
                throw HawkError.decodeError("HLS video/audio stream manifests cannot be imported as playlists")
            }
            if stringContent.contains("#EXTM3U") {
                return parseM3U(content: stringContent)
            }
        }

        if let playlist = try? parseJSON(data: data) {
            let trackList = playlist.songs.map { ($0.title, $0.artist, $0.duration) }
            return (playlist.title, trackList)
        }

        throw HawkError.decodeError("Unsupported playlist format at URL")
    }

    // MARK: - Universal Resolver
    public static func matchAndImport(
        tracks: [(title: String, artist: String, duration: TimeInterval)],
        playlistTitle: String
    ) async throws -> PlaylistImportResult {
        guard !tracks.isEmpty, tracks.count <= 10_000 else { throw HawkError.decodeError("Choose 1 to 10,000 tracks") }
        let local = await LocalLibrarySource().scanLocalTracks()
        let saved = await DownloadManager.shared.getDownloadedSongs()
        return try matchLocal(tracks, title: playlistTitle, catalog: local + saved)
    }

    static func matchLocal(_ tracks: [(title: String, artist: String, duration: TimeInterval)],
                           title: String, catalog: [Song]) throws -> PlaylistImportResult {
        func key(_ value: String) -> String {
            value.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }
        let byTitle = Dictionary(grouping: catalog, by: { key($0.title) })
        let exact = Dictionary(grouping: catalog, by: { [key($0.title), key($0.artist)] })
        let entries = try tracks.enumerated().map { index, track -> ImportedTrackItem in
            try Task.checkCancellation()
            let name = key(track.title)
            guard !name.isEmpty, track.title.count < 4096, track.artist.count < 4096,
                  track.duration.isFinite, (0...315_576_000).contains(track.duration) else {
                throw HawkError.decodeError("Invalid track at row \(index + 1)")
            }
            let candidates = exact[[name, key(track.artist)]]
            let song = candidates?.first ?? byTitle[name]?.first
            let close = song.map { track.duration == 0 || $0.duration == 0 || abs($0.duration - track.duration) <= 3 } ?? false
            return ImportedTrackItem(id: index, title: track.title, artist: track.artist, duration: track.duration,
                matchedSong: song, matchConfidence: song == nil ? 0 : (candidates?.count == 1 && close ? 1 : 0.5))
        }
        return PlaylistImportResult(playlistTitle: title, orderedTracks: entries)
    }
}
