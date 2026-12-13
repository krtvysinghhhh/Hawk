# HAWK 1.6.1 Build 11 · internal validation

Delay. Legacy link import reached open.spotify.com/embed and parsed __NEXT_DATA__ even with account sync disabled. Reproduce by tracing UniversalPlaylistImporter.fetchTracksFromURL for a playlist link on Build 10. Build 11 rejects those links before network access. No claim of live OAuth or device verification.

## Historical record

# Remediation execution status

Baseline commit: `8abf1bc1b068884c23711c8b55958b55aec23278`.
Implementation ledger recorded on 27 November 2026. See [Build 7 verification](IPA_VERIFICATION_REPORT.md) for the release checks. This is an implementation and
validation ledger, not a claim of a production-ready or App Store-approved build.

| # | Requested work | Implementation and remaining validation |
|---|---|---|
| 1 | Queue identity | One ordered timeline; independent occurrence UUIDs; insertion/shuffle/removal preserve identity. Queue mutation regression includes 10,000 entries. |
| 2 | Playback intent | Resolution cancellation/generation checks, prepared-item identity, buffering reconciliation, pause/resume observer refresh. Device/network race tests remain. |
| 3 | Duration safety | Reject non-finite values in construction, formatting, imports and lyrics conversion; bound integer formatting. Malformed duration regression passes. |
| 4 | Persistence | Throwing transactional playlist writes, verification, previous-good backup, unsupported schema write protection. Storage failure rollback test passes; broader crash injection remains. |
| 5 | Local imports | Copy to a unique staging filename before final move; retain security-scoped access through copy; perform I/O off MainActor. Files/iCloud device tests remain. |
| 6 | OAuth | Entropy failures throw; exact redirect identity; duplicate parameters rejected; retained session, startup check, timeout/cancellation; credential envelope; atomic Keychain update. Live Google sign-in and Keychain entitlement tests remain. |
| 7 | Google sync | Stable provider playlist ID and legacy migration; explicit pagination ceiling errors; HTTP failures propagate; account generation barriers. Real account pagination and migration fixtures remain. |
| 8 | Downloads | Deduplicated workers, generation ownership, hashed filenames, bounded transfers, MIME/size/playability validation, transactional index, background handoff and resume-data storage. Real suspension/relaunch/resume/range-response tests remain. |
| 9 | Network budgets | Bounded HTTP response streaming and playlist/file reads; download byte cap and three-worker limit. Provider payload and slow-server integration fixtures remain. |
| 10 | SSRF | Playlist HTTPS transport validates every resolved address, connects to that numeric address, verifies TLS for original host, and repeats validation per redirect. Private/translation IPv6 forms rejected. Chunk framing tests pass; live TLS/rebinding lab remains. |
| 11 | Playlist matching | Ordered import records, explicit ambiguous approval, unavailable metadata retention. JSON export/import preserves original songs. Broader UI import fixtures remain. |
| 12 | Equalizer | MTAudioProcessingTap attached to AVPlayer audio mix, independent channel filters, UI parameter snapshots. Signal gain/channel-isolation test passes. Audible, route, CPU and device render validation remain. |
| 13 | Gapless/crossfade | AVQueuePlayer schedules next item when crossfade is off; early fade boundary when enabled; transition ownership and cancellation. Sample-level continuity, rapid seek/skip, and device route tests remain. |
| 14 | Source resolution | Provider/local/quality-specific hashed identity; bounded cache and in-flight requests; matching threshold; provider IDs; supported audio codec filtering; no above-ceiling YouTube fallback. Live provider URLs remain unverified. |
| 15 | Statistics | Batched writes and in-place actor-owned dictionary updates, lifecycle flush, month rotation, rendered-audio history threshold and repeat detection. Pause and failed-write/month-boundary regression tests pass. Device energy and sustained-load validation remain. |
| 16 | Library indexing | Persisted, bounded local metadata index; revision-aware aggregate caching; distinct album identity and exact artist matching; merged dateAdded preserved. The 100,000-track device benchmark remains. |
| 17 | Async ownership | Search cancellation and identity guards; resolver subscriber ownership cancels work when its last caller leaves; bounded caches/in-flight work; lyric deduplication/backoff and offset refresh; artwork generation guard, 5 MB byte cap and 512-pixel decoding. Further multi-caller lyrics cancellation/fault tests remain. |
| 18 | Privacy | Manifest for app-only defaults and file metadata, in-app disclosure and PRIVACY.md. Publication and App Store privacy declarations require owner verification. |
| 19 | Signing | Automatic signing/CarPlay entitlement reference, signed archive/export script and ExportOptions. Team credentials, provisioning, signed archive and TestFlight verification remain. |
| 20 | CarPlay | Correct disconnect selector, observer cleanup/refresh, bounded lists, exact artist matching, queue occurrence navigation; unsupported auxiliary buttons disabled. Simulator and wired/wireless hardware tests remain. |
| 21 | Claims/licenses | Full GPLv3 and notices bundled with in-app readers; privacy policy added; provider claims narrowed; historical reports marked superseded. Third-party notice accuracy, provider authorization and published policy remain owner release gates. |
| 22 | Executable tests | Seven SwiftPM XCTest targets; real Keychain mutations removed from verification harness; missing try fixed; CI and verification script run isolated tests. Some legacy assertions remain shallow. |
| 23 | Regression suites | Queue load/identity, storage failure, malformed duration, OAuth identity, provider cache isolation, chunk framing, EQ signal and existing module tests. Device/UI/network fault-injection coverage is not complete. |

## Verification evidence

Logs are in the sibling `work` directory: `remediation-tests.log`,
`remediation-build.log`, `remediation-ios-release.log`, and
`remediation-app-typecheck.log`. A successful package build does not prove that
the complete signed application archives, installs, or operates correctly.

Final completed local checks: **36 XCTest cases passed with zero failures**;
iOS arm64 Release HawkUI package compilation passed; latest app and CarPlay entry
points type-checked without diagnostics; shell syntax, plists and git diff
whitespace checks passed. Xcode full-app build was attempted and failed during
package resolution with `sandbox-exec: sandbox_apply: Operation not permitted`.
No complete signed application archive was produced.

## External release gates

No real Google account synchronization, physical iPhone/iPad playback, Bluetooth
or AirPlay route recovery, CarPlay simulator/hardware, Instruments/energy profiling,
signed App Store archive, TestFlight installation, or App Store Connect validation
has been completed. No provider content authorization or approved CarPlay
entitlement has been verified. A privacy policy file in a local worktree is not a
published policy URL. These gates cannot be closed by source inspection alone.

## Current worktree evidence

- [Packages/HawkCore/Sources/HawkCore/PlaylistStore.swift:178](Packages/HawkCore/Sources/HawkCore/PlaylistStore.swift#L178) — `private func commit(_ candidate: [String: Playlist]) throws {`
- [Packages/HawkStats/Sources/HawkStats/ListeningStatsRecorder.swift:126](Packages/HawkStats/Sources/HawkStats/ListeningStatsRecorder.swift#L126) — `private func recordListening(song: Song, seconds: Double, countPlay: Bool, timestamp: Date) {`
- [Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:724](Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L724) — `private static func loadBoundedArtwork(_ url: URL) async throws -> Data {`
- [Packages/HawkPlayback/Sources/HawkPlayback/EqualizerAudioTap.swift:77](Packages/HawkPlayback/Sources/HawkPlayback/EqualizerAudioTap.swift#L77) — `static func makeMix(for track: AVAssetTrack) throws -> AVAudioMix {`
- [Packages/HawkSources/Sources/HawkSources/BackgroundDownloadSession.swift:37](Packages/HawkSources/Sources/HawkSources/BackgroundDownloadSession.swift#L37) — `func hasTransfer(songId: String) async -> Bool {`
- [Packages/HawkSources/Sources/HawkSources/DownloadManager.swift:108](Packages/HawkSources/Sources/HawkSources/DownloadManager.swift#L108) — `public func download(song: Song) async throws {`
- [Packages/HawkSources/Sources/HawkSources/DownloadManager.swift:339](Packages/HawkSources/Sources/HawkSources/DownloadManager.swift#L339) — `public func clearAllDownloads() throws {`
- [Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift:360](Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift#L360) — `public func startGoogleSignIn() async throws {`
- [Packages/HawkSources/Sources/HawkSources/SourceResolver.swift:169](Packages/HawkSources/Sources/HawkSources/SourceResolver.swift#L169) — `public func resolve(song: Song, qualityCeiling: AudioQuality = .high) async throws -> SourceStream {`
