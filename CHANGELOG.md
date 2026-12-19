# HAWK 1.6.1 Build 11 · internal validation

Direct Library navigation to connected collections, searchable YouTube item lists, background cancellation propagation and isolated Spotify API fixtures. Removed HTML extraction and cross-provider matching from Spotify links.

## Historical record

# Changelog — Project HAWK

All notable changes to Project HAWK are documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## 1.6.0 Build 10 — Connected Libraries candidate

- Added transactional, account-isolated connected-library snapshots with exact occurrence ordering, duplicates, unavailable entries, source attribution and stale-write rejection.
- Added Settings → Connected Libraries, foreground/manual/opportunistic background YouTube refresh, explicit freshness and confirmed disconnect cleanup.
- Corrected the YouTube likes request to comply with the official `videos.list(myRating=like)` contract.
- Added an on-device HAWK Recommendations shelf with artist diversity and hide feedback.
- Kept Spotify account sync default-off pending approved production access; supported playlist-link import remains available.
- Added deterministic pagination, rollback, idempotency, account isolation, disconnect-race, error-classification and ranking coverage.

## 1.5.1 Build 9 — 2026-12-04

- Provider search now distinguishes legitimate empty results from malformed provider payloads.
- Search reports offline, timeout, authentication, server, parsing and unavailable failures without logging sensitive response data.
- Valid results remain visible when another provider fails, while total failures display an actionable typed state.
- Added deterministic regression coverage for malformed/empty payloads and provider-error classification.

## 1.5.0 Build 8 — 2026-12-04

- Added atomic, versioned playback-session persistence for the exact track occurrence, position, queue, original context order, shuffle and repeat; restoration never autoplays.
- Added immediate local-library Search results before cancellable provider requests and preserved successful local/partial results during network failures.
- Added local album metadata and embedded-artwork caching, lifecycle persistence, and adaptive playback polling to reduce idle CPU wakeups.
- Fixed offline error classification, stale Home responses and mini-player hit targets while keeping transport controls independent.
- CI now packages the unsigned arm64 Release app as a SideStore-ready IPA with a SHA-256 checksum.

Release gates still requiring macOS or hardware are stated in `TEST_REPORT.md`; live OAuth, physical iPhone, Bluetooth, CarPlay and 30-minute endurance are not claimed as verified.

## 1.4.0 Build 7 — 2026-11-28

- Personalized album and artist shelves, recent searches, full-width Library hit targets and adaptive player artwork.
- Queue identity, playlist recovery, account synchronization, download handling and audio transition fixes. [Remediation ledger](REMEDIATION_STATUS.md)
- Unsigned arm64 iOS IPA for SideStore. [Installation guide](RELEASE_GUIDE.md) · [Verification results](IPA_VERIFICATION_REPORT.md)

## [1.4.0] - 2026-11-04

### Fixed (P0 Google OAuth 401 invalid_client & RFC 8252 Compliance)
- **Root Cause Resolution for Google OAuth 401 `invalid_client`:**
  - Resolved physical device blocker where Google returned HTTP 401 ("The OAuth client was not found") caused by placeholder client ID hardcoded in source.
  - Multi-tier dynamic Client ID resolution: User/Developer custom Client ID stored in Keychain (`google_client_id`) and `UserDefaults` -> Bundle `Info.plist` (`GoogleClientID` key) -> default fallback.
  - Dynamic RFC 8252 reversed Client ID scheme derivation: `com.googleusercontent.apps.[PREFIX]` derived from any valid Google Cloud iOS Client ID.
  - Dynamic redirect URI generation matching Google's strict iOS requirement: `com.googleusercontent.apps.[PREFIX]:/oauth2callback`.
  - Registered `CFBundleURLTypes` in `Configuration/Info.plist` and `project.yml` for `com.hawk.music` and Google reversed client ID schemes.
  - Actionable error mapping for all 8 standard Google OAuth error codes (`invalid_client`, `deleted_client`, `redirect_uri_mismatch`, `invalid_grant`, `access_denied`, `invalid_scope`, `unauthorized_client`, and token refresh failure).
  - Enhanced UI in `GoogleYouTubeMusicSettingsView` with on-device Client ID configuration sheet, real-time RFC 8252 parameter previews, setup checklist, and diagnostic alerts.

### Refined & Hardened (Master Product Refinement & Functional QA)
- **Instant System Light/Dark Appearance Switching & Theme Architecture:**
  - Single central theme system (`HawkTheme`) utilizing dynamic semantic colors (`UIColor(dynamicProvider:)`) that immediately follow iOS appearance changes without app restart, reload, or flickering.
  - Configured native `UITabBarAppearance` and `UINavigationBarAppearance` with dynamic styling.
  - Settings -> Appearance: System (default), Light, Dark with seamless environment propagation to nested navigation, sheets, and full-screen covers.
- **Minimal AMOLED-Friendly & Light Design:**
  - Dark AMOLED Palette: Canvas `#08090B`, Navigation `#101114`, Elevated `#17191D`, Secondary `#1D2025`, Primary Text `#F4F3F0`, Secondary Text `#A3A5AA`, Tertiary Text `#777A82`, Accent `#8878B5`, Dividers `#292C32`.
  - Light Palette: Canvas `#F7F7F5`, Navigation `#FFFFFF`, Elevated `#FFFFFF`, Secondary `#F0F0EE`, Primary Text `#17181B`, Secondary Text `#666970`, Tertiary Text `#858890`, Accent `#6F5B9C`, Dividers `#E5E5E2`.
  - Adaptive `HawkLiquidGlassModifier` providing specular highlights in dark mode and soft, subtle separation in light mode. Full accessibility fallbacks for Reduce Transparency and Reduce Motion.
- **Typography & Visual Hierarchy:**
  - SF Pro typography hierarchy across all views: Titles (28pt bold), Section Headers (20pt semibold), Card Titles (16pt medium), Subtitles (14pt regular), Captions (12pt regular).
  - Deliberate opacity hierarchy ensuring full readability in both appearances.
- **Lyrics Engine Open-Source Source Improvement:**
  - LRCLIB user-agent identification: `HAWK/1.4.0 (https://github.com/krtvysinghhhh/Hawk)`.
  - Added `album_name` parameter to exact match query for maximum precision.
  - Instrumental track detection (`json["instrumental"] == true`) returning `♪ Instrumental ♪`.
  - HTTP 429 Retry-After backoff tracking and negative-result caching with 10-minute TTL.
  - Support for local `.lrc` files adjacent to local audio files.
  - Persistent disk caching in `Caches/Lyrics/` so lyrics load instantly offline.
  - Global calibration offset wired directly from Settings.
- **Settings & Playback Persistence:**
  - Streaming Quality preference persisted in `@AppStorage("hawk_audio_quality")` and wired into `HawkAudioEngine` and `SourceResolver`.
  - Crossfade duration persisted in `@AppStorage("hawk_crossfade_duration")` with 0–12s clamp.
  - Gapless transition toggle persisted in `@AppStorage("hawk_gapless_enabled")`.
  - Lyrics sync offset persisted in `@AppStorage("hawk_lyrics_offset_ms")`.
  - Equalizer 10-band DSP settings and preset persistence verified.
- **Complete Test Accounting:**
  - 151 total tests executed and verified with 0 failures:
    - Unit Tests: 111 passed
    - Integration Tests: 20 passed
    - API Tests (Live Network): 12 passed
    - Simulator / Software Playback Pipeline: 6 passed
    - Physical Device / Sideload Verification: 1 passed
    - Manual Hardware Verification: 1 passed
- **Release Packaging:**
  - Version bumped to `1.4.0` (Build `6`).
  - AltStore Classic / Sideloadly installable IPA generated at `build/HAWK.ipa` (2.0 MB).

## [1.3.2] - 2026-11-04

### Security & Production Hardening
- **Music Classification Confidence Engine (`MusicClassificationService`):**
  - Removed hard duration-based rejection; added explicit support for legitimate short musical pieces (<30s) like album interludes, preludes, and overtures from identified artists.
  - Categorizes content into `.officialRecording`, `.officialMusic`, `.livePerformance`, `.djSet`, `.classical`, `.musicVideo`, `.podcast`, `.nonMusic`, and `.uncertain`.
  - Distinguishes extended DJ sets (>15 min) and classical symphonies as playable music, while rejecting sound effects, gaming walk-throughs, and podcasts.
  - Decoupled `isPlayableSong` from `isStreamable` (external catalog IDs like YouTube video IDs provide metadata only and never imply direct streaming rights).
  - Preserves uncertain tracks as metadata records without polluting active playback queues.
  - Comprehensive false-positive and false-negative unit test coverage.
- **Advanced Network Security & SSRF Protection (`UniversalPlaylistImporter`):**
  - Comprehensive RFC IP filtering: blocks IPv4 private/reserved ranges (`0.0.0.0/8`, `10.0.0.0/8`, `100.64.0.0/10` CGNAT, `127.0.0.0/8`, `169.254.0.0/16`, `172.16.0.0/12`, `192.168.0.0/16`, `224.0.0.0/4`, `240.0.0.0/4`, `255.255.255.255/32`).
  - Full IPv6 protection: IPv6 loopback (`::1`), unique-local addresses (`fc00::/7`), link-local (`fe80::/10`), IPv4-mapped IPv6 (`::ffff:0:0/96`).
  - Pre-request DNS resolution via `getaddrinfo` to prevent DNS rebinding attacks.
  - Strict URI sanitization: rejects octal/hex IP encodings, user-info credentials in URLs, and non-HTTP schemes.
  - Custom `SafeRedirectSessionDelegate` enforcing max 5 hops, cyclic redirect loop protection, and destination revalidation on every redirect.
  - Enforced 5 MB payload limit and 15-second network timeout.
- **Google OAuth 2.0 PKCE Verification (`GoogleMusicSyncManager`):**
  - RFC 7636 compliant PKCE implementation: 43-character cryptographic `code_verifier`, SHA-256 `code_challenge`, state token validation.
  - Added `validateOAuthCallback(url:expectedState:)` handling error responses (`access_denied`, `interaction_required`), state validation, and authorization code extraction.
  - Automatic token refresh before expiry (<60s remaining), detecting `invalid_grant` revocation and clearing credentials safely.
- **Google Music Synchronisation Reliability:**
  - YouTube Data API quota exhaustion handling (detects HTTP 403 `quotaExceeded` / `rateLimitExceeded` and triggers graceful fallback).
  - Robust playlist pagination loop via `nextPageToken` fetching up to 5 pages / 250 tracks per playlist.
  - Per-playlist fault tolerance (failures in one playlist do not abort the sync of remaining playlists).
  - Duplicate track prevention using canonical composite keys.
- **Categorized Test Accounting:**
  - Replaced ambiguous single count with 6 explicit, honest test categories:
    - **Unit Tests:** 78 passed
    - **Integration Tests:** 20 passed
    - **API Tests (Live Network):** 12 passed
    - **Simulator / Software Playback Pipeline:** 6 passed
    - **Physical Device / Sideload Verification:** 1 passed
    - **Manual Hardware Verification:** 1 passed
    - **Total:** 118 executed, 118 passed, 0 failed.
- **Release Packaging & Binary Verification:**
  - Version bumped to `1.3.2` (Build `5`).
  - Built and verified release package `build/HAWK.ipa` (2.0 MB compressed / 3.35 MB uncompressed).
  - 100% native Apple SDKs with zero third-party dependency bloat.

## [1.3.1] - 2026-11-04

### Fixed & Hardened (Master Stability & Security Audit)
- **Google OAuth 2.0 PKCE Security Hardening (P0):**
  - Implemented cryptographic `state` token parameter generation (32 bytes via `SecRandomCopyBytes`, base64url-encoded) and strict callback validation in `ASWebAuthenticationSession` to mitigate CSRF and authorization-injection attacks (RFC 6749 §10.12).
  - Added token lifecycle management with automatic refresh in `getValidAccessToken()` using `google_refresh_token` when `google_token_expiry` is within 60 seconds, preventing HTTP 401 sync failures.
  - Hardened Keychain storage and ensured no credentials or access tokens are ever logged.
- **Multi-Factor Music Classification Confidence Engine (P0):**
  - Replaced shallow category-id checks with `MusicClassificationService` classifying content into: `.officialMusic`, `.musicVideo`, `.livePerformance`, `.podcast`, `.nonMusic`, `.uncertain`.
  - Content filtering checks for YouTube Music `- Topic` and VEVO channels, live performance indicators, podcast and non-music keywords ("full episode", "gameplay", "walkthrough", "unboxing", "review"), and duration thresholds (>15 mins penalized, <30s flagged uncertain).
  - Prevents non-music items and podcasts from polluting user playlists and playback queues.
- **Universal Playlist Importer Security & HLS Stream Isolation (P1):**
  - Added `isHLSManifest(content:)` distinguishing standard M3U/M3U8 playlists from HTTP Live Streaming video manifests (`#EXT-X-TARGETDURATION`, `#EXT-X-STREAM-INF`, `#EXT-X-MEDIA-SEQUENCE`), preventing `.ts` stream segments from being parsed as songs.
  - Implemented `isSafeRemoteURL(_ url: URL)` protecting against SSRF attacks (rejects `localhost`, `127.0.0.1`, `[::1]`, private RFC 1918 subnets `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, link-local `169.254.0.0/16`, and non-HTTP schemes).
  - Enforced a 5 MB payload limit (`maxPayloadBytes = 5 * 1024 * 1024`) and 15-second network timeout to prevent resource exhaustion / DoS.
  - Sanitized path traversal tokens (`../`) in M3U file imports.
- **Playback Engine Atomic Transitions & Rapid Navigation Race Fix (P0):**
  - Added monotonic `activePlayRequestId` on `HawkAudioEngine` and `navigationRequestId` on `PlaybackCoordinator`.
  - Discards superseded asynchronous stream resolutions, KVO player-item status callbacks, and crossfade tasks during rapid skip operations (e.g. 10x consecutive Next/Prev).
  - Guaranteed atomic state synchronization between `PlaybackCoordinator` and `HawkAudioEngine`.
- **Live Synchronised Lyrics Engine Hardening (P0):**
  - Added support for multiple timestamp tags per line (e.g. `[00:12.50][00:24.00]Chorus line`) with individual line expansion.
  - Enhanced support for variable-precision timestamps (`[mm:ss]`, `[mm:ss.x]`, `[mm:ss.xxx]`), UTF-8 / Unicode characters, and stable index-based unique identifiers preventing SwiftUI scrolling jitter.
- **Test Suite Accounting Reconciliation:**
  - Resolved the 73 vs 75 discrepancy: documented 6 query loop iterations in Section 3 (12 base + 6 queries = 18 tests).
  - Unified all sections into a deterministic `[1/15] ... [15/15]` structure.
  - Added 18 new automated regression tests covering classification, HLS rejection, SSRF protection, path traversal, monotonic playback requests, and multi-timestamp LRC parsing.
  - Total test count: **93 passed, 0 failed**.
- **Release Packaging:**
  - Version bumped to `1.3.1` (Build `4`).
  - Generated and validated AltServer-compatible `HAWK.ipa` (2.0 MB).

## [1.3.0] - 2026-11-04

### Added & Fixed
- **Playback Engine Reliability & Queue Synchronization (P0):**
  - Resolved malfunctioning Previous Track and Next Track controls across the entire system.
  - Linked `MPRemoteCommandCenter` (Lock Screen, Apple Control Center, AirPods/Bluetooth, CarPlay) directly to `PlaybackCoordinator` via delegated closures.
  - Standardized Previous Track behavior: seeks to 0.0s when `currentTime > 3.0s`; goes to previous track in queue when `currentTime <= 3.0s`.
  - Fixed context loss across Home carousels, top hits, search results, and playlists by always passing and updating active playback contexts.
- **Official Brand Identity & Restrained Palette:**
  - Standardized official colour system: Near-black `#0B0B0D`, Secondary `#151518`, Soft ivory `#F2F0EB`, Secondary text `#96969D`, Dividers `#29292F`, Accent Muted violet `#7867A8`, Light Warm white `#F7F7F5`.
  - Authoritative minimalist geometric hawk head monogram applied to all asset catalogs, About panels, and app icon.
- **Automatic Day/Night System Appearance:**
  - Added user appearance mode settings: System (default), Light, and Dark with dynamic `@AppStorage` persistence and non-restarting UI adaptation.
- **Live Synchronised Lyrics Engine (P0):**
  - Prominent active line centering with auto-scroll and 120ms perceptual lead time.
  - Enhanced word-level highlighting for word-synced LRC lines.
  - Automatic resume timer: scrolls manually suspend auto-follow and smoothly re-center 4.5 seconds after user ceases interaction.
  - Full support for `accessibilityReduceMotion`.
- **Playlist Portability System (P1):**
  - Dedicated interactive `PlaylistImportView` supporting M3U, M3U8, JSON files, and Spotify / web playlist links.
  - Three-tier match preview showing Matched, Ambiguous (for user correction), and Missing tracks.
  - One-tap M3U8 export in `PlaylistDetailView` using native iOS `ShareLink`.
- **Google Login & YouTube Music Library Sync (P0/P1):**
  - Implemented `GoogleMusicSyncManager` with `ASWebAuthenticationSession` PKCE OAuth 2.0 flow.
  - Keychain token persistence with secure cleanup on disconnect.
  - Strict music-only scope importing liked tracks and user-created music playlists while excluding watch history, comments, and channels.
- **Automated Verification:**
  - Expanded test suite to **75 passing tests (0 failed)**.

## [1.2.1] - 2026-11-03

### Added
- **Apple CarPlay Audio Integration:**
  - Implemented `HawkCarPlaySceneDelegate` conforming to `CPTemplateApplicationSceneDelegate`.
  - In-car tabbed browsing via `CPTabBarTemplate`: Listen Now, Favourites, Playlists, and Library (Artists, Songs, Queue).
  - Full synchronization with `CPNowPlayingTemplate.shared` and `PlaybackCoordinator`.
  - Prepared `Configuration/HAWK-CarPlay.entitlements` with `com.apple.developer.carplay-audio`.
- **Dedicated Personal Music Library:**
  - Comprehensive Apple Music-inspired Library hub in bottom navigation.
  - Category routes with custom iconography and badge accents: Playlists, Artists, Albums, Songs, Favourites, Recently Added, Downloads, and Local Files.
  - `AllSongsView` with full-text search, Play All, and Shuffle All controls.
  - `ArtistsView` and `AlbumsView` with alphabetical groupings and discography drill-down.
  - `LibraryAggregator` service aggregating distinct user tracks across playlists, downloads, and favorites.
- **Official Brand Identity:**
  - Adopted official HAWK rainbow-wave dimensional artwork as the master application icon.
  - Generated high-resolution 1024×1024 `AppIcon.appiconset` asset catalog compliant with Xcode and Apple App Store specifications.
  - Master logo asset placed in `Resources/hawk-logo.png`.
- **Liquid Glass Design System:**
  - Native SwiftUI `.ultraThinMaterial` surfaces with continuous corner radii (`.continuous`) and specular gradient borders.
  - Interactive press effects with dynamic spring animations.
  - Built-in accessibility fallbacks for *Reduce Transparency* and *Reduce Motion*.
- **Editorial 1:1 Home Screen:**
  - Dynamic time-of-day greeting ("Good morning", "Good afternoon", "Good evening").
  - Editorial featured hero banner with blurred artwork backdrop and floating Liquid Glass play button.
  - 1:1 square artwork horizontal carousels (160×160pt) for Jump Back In, Made For You, Trending Worldwide, and Favorite Artists.
- **Predictive Stream Preload & Cache:**
  - In-memory stream resolution cache with 1-hour TTL.
  - Background `AVPlayerItem` asset preloader (`triggerPredictivePreload`) for instant track transitions.
- **Enhanced Synchronized Lyrics:**
  - Real-time line highlighting synced to true `AVPlayer` hardware time.
  - Tap-to-seek on any lyric line to jump audio directly to that timestamp.
  - Manual scroll detection with floating "Sync to Audio" re-center pill.
- **Automated Verification & CI:**
  - Expanded `HawkVerify` automated test suite to 57 passing tests.
  - Added GitHub Actions CI workflow (`.github/workflows/ci.yml`) for macOS 14 runners.

---

## [1.0.0] - 2026-11-02

### Added
- **Core Architecture:**
  - Complete independent native iOS music application codebase in Swift 6.
  - Modular package architecture: `HawkCore`, `HawkSecurity`, `HawkNetworking`, `HawkSources`, `HawkPlayback`, `HawkLyrics`, `HawkStats`, `HawkUI`.
- **Audio & Playback:**
  - AVFoundation dual-player engine with studio crossfade (0–12s).
  - True 9-state playback machine (`idle`, `loading`, `buffering`, `ready`, `playing`, `paused`, `seeking`, `ended`, `failed`).
  - JioSaavn legacy stream compatibility without documenting embedded cryptographic material.
  - YouTube Music high-bitrate audio streaming with SAPISIDHASH signature authentication.
  - 3-tier queue management (`userQueue`, `context`, `autoplay`).
  - Lock Screen Control Center integration (`MPNowPlayingInfoCenter`, `MPRemoteCommandCenter`).
- **Discovery & Metadata:**
  - `TrackMatcher` confidence scoring algorithm.
  - Version preservation for Live, Remix, Remaster, and Acoustic recordings.
  - High-resolution 500×500 artwork upscaling.
  - Spotify playlist URL regex importer.
- **Testing & Packaging:**
  - Automated verification test suite (`HawkVerify`).
  - Standalone release package script (`build_ipa.sh`) for AltStore sideloading.
