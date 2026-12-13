# HAWK

HAWK is a SwiftUI music player for iPhone and iPad running iOS 17 or later. It brings local music, playlists, online search and playback into one library. Google account sync is optional.

## HAWK 1.6.1 release candidate

Build 11 adds searchable YouTube collection details and removes Spotify HTML imports. Use local M3U/M3U8 or HAWK JSON files. [Spotify availability](SPOTIFY_SETUP.md). Spotify account sync remains disabled pending provider approval. CI produces an unsigned SideStore-ready IPA after every verified commit. [Connected Libraries contract](CONNECTED_LIBRARIES.md) · [Release notes](RELEASE_NOTES.md) · [SideStore guide](SIDESTORE_GUIDE.md)

## Major features

- Durable playback-session recovery with corruption rejection and bounded disk writes.
- Managed local-file import with metadata, embedded artwork caching, albums and artists.
- Background downloads with progress, pause/resume, cancellation, retry and integrity checks.
- Local-first Home and Search plus versioned JSON and M3U/M3U8 playlist portability.
- Adaptive iPhone 12 Now Playing layout and full-width Library/mini-player interactions.

## Development and validation

The app entry points are in `App/`. The eight Swift modules under `Packages/` cover models and storage, networking, credentials, sources, playback, lyrics, statistics and UI. Run `swift test` for the package regression suite. Open `HAWK.xcodeproj` to build the iOS app. [Build guide](BUILD_GUIDE.md)

The macOS CI gate runs the complete Swift package tests, regenerates the Xcode project and compiles an unsigned arm64 iOS Release build. Physical-device upgrade, endurance, live OAuth and CarPlay remain separate release gates. [Test report](TEST_REPORT.md) · [Performance report](PERFORMANCE_REPORT.md) · [Security report](SECURITY_REPORT.md)

[Changelog](CHANGELOG.md) · [Privacy](PRIVACY.md) · [GPLv3 license](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)
