import Foundation

/// Parse links locally. Never retrieve Spotify HTML or match its catalog to another service.
public enum SpotifyImporter {
    public static func extractPlaylistId(from input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "spotify:playlist:"
        let id: String
        if text.hasPrefix(prefix) {
            id = String(text.dropFirst(prefix.count))
        } else {
            guard let url = URL(string: text), url.scheme == "https",
                  url.host == "open.spotify.com", url.user == nil, url.port == nil,
                  url.pathComponents.count == 3, url.pathComponents[1] == "playlist" else { return nil }
            id = url.lastPathComponent
        }
        guard id.utf8.count == 22, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return id
    }
}
