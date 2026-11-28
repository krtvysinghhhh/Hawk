# Audit baseline and remediation record

The findings below describe commit `8abf1bc1b068884c23711c8b55958b55aec23278`. Application source was subsequently changed at the user's request. Do not interpret the baseline findings as a fresh audit of the modified worktree. The remediation ledger at the end records implementation and unverified gates.

# HAWK — senior iOS engineering audit

**Audited commit:** `8abf1bc1b068884c23711c8b55958b55aec23278` (local `main`, commit date 2026-11-04 10:42:36 +05:30).
**Repository:** https://github.com/krtvysinghhhh/Hawk
**Audit date:** 2026-11-27, Asia/Kolkata.
**Disposition:** **Not ready for release sign-off.** Source review and host probes found reproducible correctness failures, ineffective advertised features and release configuration gaps. Full app/device/CarPlay verification remains outstanding.

This replaces the earlier blocked-intake report: the user supplied an authenticated clone, which made source inspection possible. All **96 tracked files** were inventoried; all **54 tracked Swift files** (application, modules, harness, XCTest files and icon script) were reviewed, together with build/configuration/CI/docs. Binary PNGs received metadata inspection; the app icon was visually inspected. No AGENTS.md exists in the checked-out repository. Proposal/roadmap documents were treated as historical design context, not proof of implemented behavior or fresh approval requirements.

**Application source and tracked build/configuration files were not modified.** Initial Git status was clean. The final intended repository addition is this report only. No commit, push, publication, signing or device installation was performed. Audit-only probes/logs/build outputs are in the sibling `work/` directory, outside the repository.

## Executive findings

49 findings: **21 High, 27 Medium, 1 Low; no Critical finding established.** High means a major flow, data integrity, exploitable resource-exhaustion surface or release gate is affected. Medium means bounded functionality/security design/performance/usability defects; Low means tooling/maintenance risk. Severity is not a CVSS score. “Static” findings establish the code path but do not assert a device reproduction. Reproduced probes are explicitly marked.

Most urgent: queue identity/order errors; non-finite duration crashes; silent persistence/import loss; sync duplication and account-generation races; malformed/unbounded import handling; absent real EQ/gapless integration; 20 Hz full statistics writes; and missing privacy/distribution configuration. Actor isolation does not make operations atomic across awaits or make application behavior correct.

No unauthorized content, private network targets, real Google account, production provider load test or secrets scan of Git history was used. No remote-code-execution, sandbox escape or credential-exfiltration exploit was demonstrated. Public OAuth client IDs and the provider DES compatibility key are not classified here as leaked user credentials.

## Architecture and end-to-end behavior

| Layer | Actual implementation and boundaries |
|---|---|
| App | SwiftUI WindowGroup creates MainTabView; engine singleton activated during init. Incoming URL callback is discarded. CarPlay has a separate scene delegate. |
| UI/state | MainActor @Observable PlaybackCoordinator maintains its own song/state/queue, launches navigation Tasks and polls engine at 20 Hz. View models mostly use singleton stores and unstructured Tasks. |
| Queue | QueueManager actor stores user/context/autoplay arrays plus a global integer cursor and original shuffle snapshot; no durable restoration. |
| Resolution | SourceResolver actor has canonical-metadata/quality cache and per-key in-flight Tasks. Tries local, designated provider, Jio shortcut, then generic provider sequence. |
| Providers | Jio direct DES URL/search-first fallback; YouTube private client search/player JSON; LocalLibrary serial AVAsset scan. Spotify is public embed metadata only. Google OAuth library sync is separate from playback authentication. |
| Audio | Two AVPlayers; one item status observer and stall/end notifications; crossfade task changes player volume. Remote commands and Now Playing metadata bridge system controls. EQ is separate unconnected buffer-processing code. |
| Storage | PlaylistStore serializes the entire library with temporary write/verification/backup. Downloads and stats have separate whole-file JSON indexes; credentials use KeychainStore. |
| Lyrics | Memory/disk/local-LRC lookup then LRCLIB exact/search. SwiftUI displays line/word highlighting from polled currentTime. |
| CarPlay | Four static tab templates read shared data; track actions call the same coordinator. Helper aggregations are not a complete bidirectional template synchronization system. |
| Quality pipeline | Custom executable HawkVerify is CI’s test command; seven XCTest directories are unregistered. CI then regenerates project and performs unsigned Release compilation. |

Typical play flow: UI sets desired song → queue is replaced/jumped → favorites lookup → engine resolves URL → item observer is installed → active item replaced/play called → coordinator polls engine/time/stats. End notification calls coordinator.next → QueueManager advances → coordinator re-finds song by ID. Findings F01–F09 explain why these independently maintained identities and asynchronous transitions can disagree.

## Build, tests and static checks — actual results

Host: Darwin/macOS 27.2 arm64; Xcode **27.2 (27B52)**; Apple Swift **6.4.2**; iPhoneOS SDK **27.2**; SwiftLint **0.65.1**. Runtime access is sandbox-restricted. This is an actual macOS/Xcode host, not Linux.

| Check | Result | Evidence / limits |
|---|---|---|
| Git identity/status/diff | PASS | SHA above; clean before inspection; `git diff --exit-code` and `git diff --check` pass after checks. |
| Default `swift run --scratch-path ../work/spm HawkVerify` | BLOCKED | Default clang cache outside writable roots; log `verify.log`. |
| Workspace-cache `swift run --disable-sandbox --scratch-path ../work/spm HawkVerify` | COMPILED; RUN INCOMPLETE | Debug build succeeded. Captured log has 99 PASS lines, 1 FAIL (public hostname acceptance, DNS unavailable). Harness did not produce a final summary and was interrupted, exit 130. Output buffering prevents locating the exact suspended call. This is not a 99/100 final suite result. |
| `swift test --disable-sandbox --scratch-path ../work/spm` | FAIL | Build completes then “no tests found”; `swift-test.log`. |
| `swift build --disable-sandbox --scratch-path ../work/spm -c release` | ENVIRONMENT FAILURE AFTER COMPILE/LINK | Reached HawkVerify executable; GenerateDSYMFile/dsymutil failed “Operation not permitted”; `swift-release.log`. Not a passing all-products Release build. |
| iOS package Debug `--target HawkUI` | PASS with warnings | All transitive package targets compiled for arm64-apple-ios17.0 / SDK 27.2; 27 source diagnostics including main-actor appearance calls and deprecated allowBluetooth; `ios-package.log`. |
| iOS package Release `--target HawkUI` | PASS with warnings | `ios-package-release.log`; package compilation only, no app bundle/resources/signing. |
| Standalone iOS app `swiftc -typecheck -swift-version 6` | PASS with CarPlay warning | Both App files type-check against compiled iOS modules; disconnect selector warning; `app-typecheck.log`. |
| Xcode `-list` / unsigned app Release build | BLOCKED | Retries relocated DerivedData/packages/module caches. Remaining manifest diagnostics-cache restrictions and then sandbox-exec sandbox_apply denial; `xcode-list.log`, `ios-release.log`, `ios-release-cache-retry.log`, `ios-release-home-retry.log`. An intermediate retry used unsupported `-disablePackageManifestCaching` (exit 64), corrected in the next attempt. No successful app link/archive claimed. |
| Simulator enumeration | BLOCKED | CoreSimulatorService connection invalid/refused and log access denied. No simulator launch/tests. |
| Default SwiftLint `lint --quiet --no-cache Hawk` | FAIL (unconfigured baseline) | 389 diagnostics: 74 error-level and 315 warning-level, predominantly style/size/naming; `swiftlint.log`. No repo lint configuration; these are not 389 independently validated product defects. No autofix. |
| `bash -n` on all four shell scripts | PASS | Syntax only; release/configure/icon generators not executed because they mutate tracked inputs/assets or user destinations. |
| `plutil -lint` Info.plist, entitlements, pbxproj | PASS | Structural syntax only, not semantics/signing readiness. |
| PNG header and sips | PASS dimensions; alpha risk | All three PNGs 1024×1024 RGBA; F39 below (see finding title if IDs shift). |
| Audit-only Release-linked module probes | PASS execution; defects reproduced | Queue, persistence, cache, artwork, duration and scaling probes; logs listed below. |
| XCTest single-file diagnostic probe | NOT A TEST RUN | Standalone type-check finds missing `try`; additional XCTest assertion import/overlay errors are tool-context limitations, not assigned application defects. |
| Xcode analyzer / UI automation / TSan / Instruments | NOT RUN | Full app build/runtime unavailable; no equivalent success inferred from lint/type-check. |

Important test side effect: the tracked harness itself calls GoogleMusicSyncManager.shared.connectWithToken/disconnect, PlaylistStore.shared and writes UserDefaults (main.swift:346–432, 497–532). Its execution can attempt changes to local test-machine account/settings state; no real-account network test was requested or performed, and successful Keychain mutation was not confirmed. Future harness runs must use injected temporary stores. Application source remains unchanged.

### Reproduction commands

Run from repository root unless stated otherwise. The exact flags below describe this host, not a portable CI requirement:

```sh
# Keep outputs out of source; absolute versions of these paths were used where required.
export CLANG_MODULE_CACHE_PATH="$PWD/../work/cache"
export SWIFT_MODULECACHE_PATH="$PWD/../work/cache"
swift run --disable-sandbox --scratch-path ../work/spm HawkVerify
swift test --disable-sandbox --scratch-path ../work/spm
swift build --disable-sandbox --scratch-path ../work/spm -c release
swift build --disable-sandbox --scratch-path ../work/spm-ios \
  --triple arm64-apple-ios17.0 \
  --sdk /Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk \
  --target HawkUI
# Same iOS package command with -c release also succeeded.
xcodebuild -project HAWK.xcodeproj -scheme HAWK -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/../work/DerivedData" \
  -clonedSourcePackagesDirPath "$PWD/../work/SourcePackages" \
  -packageCachePath "$PWD/../work/packageCache" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build
```

The final Xcode retry also set `SWIFTPM_MODULECACHE_OVERRIDE` and `CFFIXED_USER_HOME` to task-local writable directories; manifest sandbox application remained denied. No filesystem approval was sought or bypassed. The SwiftPM disable-sandbox flag is the supported package-build option used to run local trusted package compilation under the outer session sandbox.

Audit sources `../work/AuditProbes.swift` and `../work/ResolverProbe.swift` link the unmodified Release static libraries. Example from the parent workspace:

```sh
swiftc -parse-as-library -O -target arm64-apple-macosx14.0 \
  -module-cache-path work/cache -I work/spm/out/Products/Release \
  -L work/spm/out/Products/Release -lHawkCore -lHawkPlayback -lHawkSources \
  -lHawkStats -lHawkNetworking -lHawkSecurity \
  work/AuditProbes.swift -o work/AuditProbes
./work/AuditProbes "$PWD/work/probe-data"
```

## Detailed findings

Evidence links below point to the exact audited commit. Ranges identify the relevant implementation, not an assertion that every line in the range is defective.

### F01 — High: Queue insertion changes the current track and skips the requested next track

**Evidence:** [`Packages/HawkPlayback/Sources/HawkPlayback/QueueManager.swift:27-60`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/QueueManager.swift#L27-L60)
**Validation:** Reproduced against compiled Release modules.

`fullTimeline` concatenates the entire user tier before context. `playNext` inserts at index 0 while playback is in context, without rebasing `currentIndex`. Probe: context [A,B,C], start B → insert U → queue current becomes A; next returns B rather than U. `addToQueue` similarly changes A to U before any navigation.

**Impact:** Audio, displayed track and queue cursor diverge; normal queue actions replay or skip songs.

**Remediation:** Keep current entry identity independently of storage offsets. Insert user requests after the active entry and define consumption order. Assert active identity and next identity after each mutation.

### F02 — High: Shuffle changes the active entry and resurrects deleted songs

**Evidence:** [`Packages/HawkPlayback/Sources/HawkPlayback/QueueManager.swift:149-159`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/QueueManager.swift#L149-L159); [`Packages/HawkPlayback/Sources/HawkPlayback/QueueManager.swift:174-205`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/QueueManager.swift#L174-L205)
**Validation:** Deletion restoration reproduced; cursor issue static.

Shuffle replaces context without remapping the current entry. Removal changes only `contextQueue`, leaving `originalContextQueue` intact. Probe deletes B, enables/disables shuffle, and B returns. User-tier reorder also leaves cursor identity unchanged; destination lacks a lower-bound guard.

**Impact:** An ongoing track no longer agrees with subsequent navigation, and deleted tracks reappear.

**Remediation:** Apply edits to one canonical queue model; shuffle a permutation of entry IDs and preserve active entry through edits. Clamp public reorder arguments.

### F03 — High: Duplicate tracks cannot advance reliably because navigation switches back to the first song ID

**Evidence:** [`Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift:133-143`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift#L133-L143); [`Packages/HawkPlayback/Sources/HawkPlayback/QueueManager.swift:135-146`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/QueueManager.swift#L135-L146); [`Packages/HawkUI/Sources/HawkUI/NowPlayingView.swift:562-589`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/NowPlayingView.swift#L562-L589)
**Validation:** Static; high confidence.

`next()` advances an entry, then coordinator `play(context:nil)` searches by `song.id` and jumps to its first occurrence. Queue UI also identifies rows by Song.id rather than queueEntryId.

**Impact:** A queue [A,A,B] can repeatedly jump back to the first A. Duplicate row identity makes deletion/highlighting ambiguous.

**Remediation:** Carry queueEntryId through next/previous/play and use it for queue UI identity. Test repeated tracks across and within tiers.

### F04 — Medium: Removing the active queue entry does not reconcile the audio engine

**Evidence:** [`Packages/HawkPlayback/Sources/HawkPlayback/QueueManager.swift:174-192`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/QueueManager.swift#L174-L192); [`Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift:259-263`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift#L259-L263)
**Validation:** Static; high confidence.

Removal deletes the entry and clamps the integer cursor, but coordinator only refreshes its array; it does not stop, advance or preserve an explicit playing entry.

**Impact:** Audio continues for a removed entry while next navigation operates on another entry, potentially skipping the following song.

**Remediation:** Define active-removal semantics and make queue/player reconciliation one coordinated operation.

### F05 — High: Natural crossfade begins after the track ends; gapless setting has no playback consumer

**Evidence:** [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:221-245`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L221-L245); [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:106-119`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L106-L119); [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:316-351`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L316-L351); [`Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:502-505`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/LibraryViews.swift#L502-L505)
**Validation:** Static; high confidence.

Auto-advance is triggered only by `AVPlayerItemDidPlayToEndTime`; there is no boundary observer at duration-minus-fade. At end, the active rate normally fails the >0 crossfade gate. If it passes, the outgoing audio has already ended. `hawk_gapless_enabled` is only stored in Settings/harness; no AVQueuePlayer pipeline exists.

**Impact:** The advertised overlapping crossfade and gapless guarantees are not implemented by the normal end-of-track path.

**Remediation:** Schedule the transition before end using the player clock and a readiness-aware standby item; implement and test a real gapless path or remove its control. Measure waveform continuity on device.

### F06 — High: Playback state can remain buffering or falsely report playing

**Evidence:** [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:161-218`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L161-L218); [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:249-285`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L249-L285); [`Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift:79-114`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift#L79-L114); [`Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift:165-175`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift#L165-L175)
**Validation:** Static; high confidence.

Only item status is observed. A stall sets `.buffering`, but resumption of `timeControlStatus`/rate is not observed, so readyToPlay need not fire again. Conversely resume unconditionally sets `.playing` even without a ready/advancing item. Coordinator repeats that optimistic state.

**Impact:** Spinners can remain indefinitely, controls disagree with audio, and listening time may be miscounted.

**Remediation:** Derive state from AVPlayer timeControlStatus, waiting reason, item status and user intent. Test stall/recovery, resume-before-ready, seek failure and end-of-queue.

### F07 — High: Pause during source resolution does not prevent later automatic playback

**Evidence:** [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:80-117`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L80-L117); [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:249-263`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L249-L263); [`Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift:118-161`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift#L118-L161)
**Validation:** Static; high confidence.

Play awaits a resolver while the old item can continue. Pause does not invalidate the request or record a paused intent; when resolution completes, play replaces the item and starts it. Request IDs only change on another play. Coordinator also performs awaits after its cancellation check before invoking engine play.

**Impact:** Late results can start audio after a user pause or supersede newer navigation; failed new selection may leave old audio playing under new metadata.

**Remediation:** Introduce a transport-intent generation covering pause/stop/selection; recheck cancellation after every awaited prerequisite and before committing a player item.

### F08 — Medium: Crossfade cancellation and pause control only part of the two-player lifecycle

**Evidence:** [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:108-117`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L108-L117); [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:249-250`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L249-L250); [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:317-350`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L317-L350)
**Validation:** Static; high confidence.

Only another executeCrossfade cancels the fade task. Manual selection does not; pause touches only activePlayer. The old ramp captures both AVPlayers, and cancellation breaks the loop but still runs cleanup on those instances.

**Impact:** During a fade, pause may leave the outgoing player audible; rapid skips can have volume/item state changed by stale cleanup. Hardware reproduction pending.

**Remediation:** Cancel and join transitions on every transport action; validate a generation in each ramp/cleanup and pause both players.

### F09 — Medium: Now Playing artwork and rate updates are not tied to a playback generation

**Evidence:** [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:488-520`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L488-L520); [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:293-297`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L293-L297); [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:113-116`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L113-L116)
**Validation:** Static; high confidence.

Artwork fetch for A can complete after B and write A artwork into current B info. Initial metadata always uses playbackSpeed, even when item-ready state is paused/ready. Manual play sets rate then calls play(), which can reset non-default rate; speed changes do not update lock-screen rate.

**Impact:** Wrong artwork and elapsed-time/rate presentation across lock screen and CarPlay; inconsistent speed behavior.

**Remediation:** Bind metadata tasks to entry/generation, cancel stale fetches, publish actual duration/rate, and use a rate-preserving play API.

### F10 — High: Equalizer controls do not affect playback audio

**Evidence:** [`Packages/HawkPlayback/Sources/HawkPlayback/EqualizerManager.swift:148-163`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/EqualizerManager.swift#L148-L163); [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:11-12`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L11-L12); [`Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:508-562`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/LibraryViews.swift#L508-L562)
**Validation:** Static; high confidence.

The DSP processor exists, but no application playback code calls `process(buffer:)` or attaches an audio processing tap/audio unit to AVPlayer. The only processing invocation is in HawkVerify.

**Impact:** Preset/slider changes persist visually while actual streamed/local playback bypasses DSP.

**Remediation:** Integrate a supported PCM/audio-mix processing path, with separate filter state per channel and real-time-safe configuration; verify output spectra. Until then label the feature unavailable.

### F11 — High: Resolver cache aliases local, remote and different-provider recordings

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/SourceResolver.swift:142-179`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/SourceResolver.swift#L142-L179); [`Packages/HawkSources/Sources/HawkSources/SourceResolver.swift:187-192`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/SourceResolver.swift#L187-L192); [`Packages/HawkCore/Sources/HawkCore/Song.swift:128-150`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkCore/Sources/HawkCore/Song.swift#L128-L150)
**Validation:** Reproduced with injected deterministic provider.

Cache key is canonical title/artist/version plus quality and is checked before local-file handling. A probe cached a remote song then requested a local song with the same metadata; the local request returned the remote URL with no local validation. Missing local files also throw before fallback once a cache miss reaches local handling.

**Impact:** Offline playback can unexpectedly require network; different recordings/providers can play each other’s cached streams.

**Remediation:** Prioritize validated local resources before remote cache; key by stable recording/provider/local resource identity, validate cached resources and define missing-download fallback.

### F12 — High: JioSaavn fallback accepts the first search result without matching

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/JioSaavnSource.swift:44-58`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/JioSaavnSource.swift#L44-L58); [`Packages/HawkSources/Sources/HawkSources/SourceResolver.swift:195-217`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/SourceResolver.swift#L195-L217); [`Packages/HawkSources/Sources/HawkSources/YouTubeSource.swift:78`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/YouTubeSource.swift#L78)
**Validation:** Static; high confidence.

Jio resolution picks `results.first` and decrypts it without TrackMatcher. Resolver accepts that return as success. YouTube fallback always sends song.id as videoId and ignores providerIdentifiers["youtube"].

**Impact:** Failed primary resolution can silently play a cover/remix/unrelated result; merged provider metadata does not produce reliable fallback.

**Remediation:** Use provider-specific IDs and enforce version/artist/duration/ISRC match thresholds before accepting substitution. Test mismatched first result and merged identifiers.

### F13 — Medium: Rapid selection leaves unbounded resolver work and caches

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/SourceResolver.swift:129-183`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/SourceResolver.swift#L129-L183); [`Packages/HawkSources/Sources/HawkSources/SourceResolver.swift:195-217`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/SourceResolver.swift#L195-L217); [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:139-152`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L139-L152)
**Validation:** Static; high confidence.

Resolver creates unstructured Tasks and awaits their values without cancellation propagation. Different-song requests have no concurrency limit; expired cache entries are retained. Failed designated providers can be retried again in subsequent branches and the generic loop.

**Impact:** Rapid skips/preloads can accumulate network work and memory, with long latency during provider failures. No peak-resource measurement was made.

**Remediation:** Add bounded work scheduling, waiter-aware cancellation, deadline budgets and bounded TTL/LRU caches. Attempt each provider once per resolution.

### F14 — High: Download ownership races allow duplicate writers and stale state

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/DownloadManager.swift:90-175`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/DownloadManager.swift#L90-L175); [`Packages/HawkSources/Sources/HawkSources/DownloadManager.swift:188-210`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/DownloadManager.swift#L188-L210)
**Validation:** Static; high confidence.

Only completed downloads are deduplicated. Two calls for one ID start two tasks and overwrite the task dictionary. Completion of either removes the other handle. Pause cancels the child, while the awaiting parent checks its own Task.isCancelled, which can be false; it then overwrites paused/cancelled with failed.

**Impact:** Pause/retry/delete under load can race with writes, lose cancellation handles, redownload data and misreport status.

**Remediation:** Use one job per resource with a generation and explicit terminal-state ownership. Handle CancellationError from the child, guard every state commit and preserve real resume data.

### F15 — High: Downloaded-file validation and naming can corrupt the offline library

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/DownloadManager.swift:106-131`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/DownloadManager.swift#L106-L131); [`Packages/HawkSources/Sources/HawkSources/DownloadManager.swift:182-185`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/DownloadManager.swift#L182-L185); [`Packages/HawkSources/Sources/HawkSources/DownloadManager.swift:247-250`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/DownloadManager.swift#L247-L250)
**Validation:** Static; high confidence.

Sanitized IDs such as `a/b` and `a?b` collide as `a_b`. Existing destination is removed before replacement. Any HTTP 2xx body >1024 bytes counts as valid audio, including HTML or an HLS manifest; index-write errors are swallowed.

**Impact:** Two distinct tracks can overwrite each other; corrupt or non-self-contained downloads appear complete and may be lost on relaunch.

**Remediation:** Use collision-resistant resource hashes, stage then atomically replace, validate media/container/content type and durable index writes. Handle HLS as a separate asset-download pipeline.

### F16 — Medium: Offline-download feature is not wired into a complete user/background flow

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/DownloadManager.swift:110-111`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/DownloadManager.swift#L110-L111); [`Packages/HawkSources/Sources/HawkSources/DownloadManager.swift:188-198`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/DownloadManager.swift#L188-L198); [`Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:242-308`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/LibraryViews.swift#L242-L308); [`Packages/HawkUI/Sources/HawkUI/NowPlayingView.swift:80-92`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/NowPlayingView.swift#L80-L92)
**Validation:** Static; high confidence.

No application caller invokes DownloadManager.download (repository-wide search). DownloadsView only lists completed tracks; pause has no resume data and shared default URLSession is not a background transfer session.

**Impact:** The user cannot initiate the advertised offline download flow from the current UI; suspended transfers and progress are unsupported. Progress values are fixed phase markers, not bytes received.

**Remediation:** Add explicit download actions/status and a bounded persistent background session lifecycle, or accurately scope the product to local-file import.

### F17 — High: Local-file import deletes the existing song before confirming a replacement

**Evidence:** [`Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:379-397`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/LibraryViews.swift#L379-L397)
**Validation:** Static; high confidence.

Files are copied by lastPathComponent, with unconditional removeItem at the destination and `try?` on both removal and copy. No collision UI, staging, quota or copy failure reporting exists.

**Impact:** Importing another file with the same name can destroy a saved song if the new copy fails; large/iCloud copies can block the UI callback.

**Remediation:** Copy to a unique staged file off the main actor, verify success and atomically commit; preserve originals on error and surface conflict/failure decisions.

### F18 — High: Playlist-file access ends before the asynchronous read

**Evidence:** [`Packages/HawkUI/Sources/HawkUI/PlaylistImportView.swift:307-351`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/PlaylistImportView.swift#L307-L351)
**Validation:** Static; high confidence.

`stopAccessingSecurityScopedResource()` runs in the callback defer, but Data(contentsOf:) runs later in an unstructured Task. The read and parsing are synchronous inside the UI task and have no local size limit.

**Impact:** External/iCloud playlist files can fail permission checks; large files can freeze the UI or exhaust memory.

**Remediation:** Keep the security scope active for the actual read or copy into a controlled staging area first; perform bounded parsing off the main actor and connect cancellation to dismissal.

### F19 — High: Remote import payload cap applies after allocation

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift:342-370`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift#L342-L370); [`Packages/HawkSources/Sources/HawkSources/SpotifyImporter.swift:54-98`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/SpotifyImporter.swift#L54-L98)
**Validation:** Static; high confidence.

`session.data(for:)` buffers the entire response before checking maxPayloadBytes. Spotify is routed before the safe importer and uses HawkHttpClient without the 5 MB cap.

**Impact:** A user-opened adversarial playlist server can cause excessive allocation/bandwidth before rejection. The 15-second deadline is not a memory limit.

**Remediation:** Enforce a streaming byte budget while receiving, cancel when exceeded, bound decoded track count/depth/string lengths, and apply equivalent limits to every import path.

### F20 — Medium: DNS validation does not bind the actual connection address

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift:263-301`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift#L263-L301); [`Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift:337-364`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift#L337-L364); [`Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift:69-76`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift#L69-L76)
**Validation:** Static security design gap; exploitability requires network validation.

getaddrinfo validates one resolution, then URLSession independently resolves/connects to the hostname. Redirect validation repeats this check but does not pin or validate the connected peer. Synchronous DNS also has no explicit cancellation deadline.

**Impact:** DNS rebinding remains a potential private-network request path, despite documentation claiming protection. This is a client-side request surface, not a server compromise; no exploit was executed.

**Remediation:** Use an enforceable destination policy at the connection layer or restrict to approved HTTPS import origins. Test rebinding and redirects in an isolated network fixture.

### F21 — Medium: Import silently approves ambiguous matches and drops missing tracks

**Evidence:** [`Packages/HawkUI/Sources/HawkUI/PlaylistImportView.swift:212-247`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/PlaylistImportView.swift#L212-L247); [`Packages/HawkUI/Sources/HawkUI/PlaylistImportView.swift:358-372`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/PlaylistImportView.swift#L358-L372); [`Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift:400-429`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift#L400-L429)
**Validation:** Static; high confidence.

Preview has no selection/approval controls, yet commit appends every ambiguous candidate. Missing tracks shown as “Retained as Metadata” are never saved. Matched and ambiguous arrays are concatenated, losing original order; resolver parameter is unused and matching is Jio-only.

**Impact:** Users get wrong songs, reordered playlists and lost entries while UI suggests review and retention.

**Remediation:** Preserve ordered source entries with explicit unresolved/approved status, add per-track choices, retain missing metadata, and honor the injected provider resolver.

### F22 — Medium: M3U export/import is not a playable round trip

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift:87-101`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift#L87-L101); [`Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift:121-168`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift#L121-L168); [`Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:229-235`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/LibraryViews.swift#L229-L235); [`Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:595-610`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/LibraryViews.swift#L595-L610)
**Validation:** Static; high confidence.

Jio mediaUri is encrypted text but exported as if playable. Fallback `hawk://track/` has no registered handler; local absolute paths are device-specific. Parser discards every URL/path and returns metadata for rematching. Settings export only computes a string and shows an alert, without sharing/saving it.

**Impact:** Exports cannot reliably be played or restored on another device; Settings claims an export that produces no artifact.

**Remediation:** Define separate faithful JSON backup and interoperable M3U export; preserve supported authorized URIs, escape newline metadata, share an actual file and clearly report unresolved entries.

### F23 — High: Non-finite durations can crash the process

**Evidence:** [`Packages/HawkCore/Sources/HawkCore/Song.swift:153-156`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkCore/Sources/HawkCore/Song.swift#L153-L156); [`Packages/HawkSources/Sources/HawkSources/JioSaavnSource.swift:108-109`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/JioSaavnSource.swift#L108-L109); [`Packages/HawkSources/Sources/HawkSources/LocalLibrarySource.swift:80-82`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/LocalLibrarySource.swift#L80-L82); [`Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift:91`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift#L91); [`Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift:144-145`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift#L144-L145)
**Validation:** Trap reproduced; individual remote/asset delivery paths not executed.

formatDuration excludes NaN but accepts positive infinity/values beyond Int range before `Int(duration)`. Probe of Song.formatDuration(.infinity) terminated with signal 5. M3U parser accepts `#EXTINF:inf`; remote numeric strings and AVAsset durations also enter models without finite/range validation.

**Impact:** Malformed metadata or a non-finite duration can terminate the application rather than show a recoverable error.

**Remediation:** Require isFinite and a safe upper bound at every trust boundary; keep formatting/export conversions checked. Add NaN, ±infinity, huge exponents and indefinite-asset tests.

### F24 — High: Google sync duplicates existing playlists on every run

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift:624-635`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift#L624-L635); [`Packages/HawkCore/Sources/HawkCore/PlaylistStore.swift:110-114`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkCore/Sources/HawkCore/PlaylistStore.swift#L110-L114)
**Validation:** Call-path confirmed; create behavior reproduced without Google network.

When a title match exists, sync merges its songs and still calls createPlaylist. That API always allocates a new UUID. Probe confirms two same-title creates remain separate; the sync call path supplies exactly this operation.

**Impact:** Every successful resync grows duplicate playlists; title collisions can mix distinct remote playlists and make storage growth progressively worse.

**Remediation:** Persist remote account/provider playlist IDs and update a stable local record transactionally; define deletion and user-addition merge policy. Test two identical syncs for idempotence.

### F25 — Medium: Sync truncation and HTTP failures can be reported as complete

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift:614-620`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift#L614-L620); [`Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift:661-708`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift#L661-L708); [`Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift:711-790`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift#L711-L790); [`Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift:793-868`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift#L793-L868)
**Validation:** Static; high confidence.

Pagination is capped at five pages in each endpoint. Multiple HTTP/decoding errors break and return partial/empty results; per-playlist failures are skipped. Sync then writes lastSyncDate and “Sync complete”. Both playlist and liked songs hardcode duration 210, even though contentDetails is requested.

**Impact:** Libraries above 250 tracks/playlists are silently incomplete; invalid/expired responses can advance success timestamps and wrong durations affect matching, display and play thresholds.

**Remediation:** Return explicit complete/partial/failure results, surface limits and retryable failures, refresh expired tokens, parse actual video duration and persist a resumable cursor.

### F26 — Medium: OAuth session startup and cancellation can leave the UI awaiting forever

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift:348-401`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift#L348-L401); [`Packages/HawkUI/Sources/HawkUI/GoogleYouTubeMusicSettingsView.swift:491-502`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/GoogleYouTubeMusicSettingsView.swift#L491-L502)
**Validation:** Static; start-failure path confirmed, framework lifetime behavior unmeasured.

ASWebAuthenticationSession is local to a continuation closure, start() return value is ignored, and there is no retained session/cancellation handler or sign-in deadline.

**Impact:** If startup is refused without a callback, the continuation remains unresolved and isSigningIn stays true. Session lifetime and user cancellation behavior require device validation.

**Remediation:** Retain the session, handle start false, resume the continuation exactly once, and cancel it when the requesting task/view is cancelled.

### F27 — High: Account disconnect/change is not a generation barrier for in-flight work

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift:405-437`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift#L405-L437); [`Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift:440-512`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift#L440-L512); [`Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift:590-658`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift#L590-L658)
**Validation:** Static; high confidence.

Sync/refresh hold tokens across awaits and can write playlists or new tokens after disconnect. Disconnect does not cancel jobs. connectWithToken leaves an old refresh token in place when a new connection supplies nil; credential fields are written separately with awaits.

**Impact:** Old-account results can reappear after disconnect or be associated with a new account; a stale refresh token can outlive an account switch. No token values were inspected or exposed.

**Remediation:** Use an account generation checked after every await, cancel sync/auth/refresh on disconnect, serialize refresh and atomically replace a complete account credential envelope.

### F28 — Medium: Query and OAuth form encoding use an unsafe character set

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift:480-481`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift#L480-L481); [`Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift:542-543`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift#L542-L543); [`Packages/HawkSources/Sources/HawkSources/JioSaavnSource.swift:22-23`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/JioSaavnSource.swift#L22-L23); [`Packages/HawkLyrics/Sources/HawkLyrics/LyricsEngine.swift:99-110`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkLyrics/Sources/HawkLyrics/LyricsEngine.swift#L99-L110)
**Validation:** Static; high confidence.

urlQueryAllowed is applied to a single value; it permits delimiters such as `&`, `=` and `+` inappropriate for a form value. The same pattern builds search/lyrics query strings.

**Impact:** Legitimate names with ampersands or token/code characters can change parameter interpretation and cause incorrect search/auth requests. This is request-parameter corruption, not proof of credential theft.

**Remediation:** Build URL query strings with URLComponents/queryItems, and use a real application/x-www-form-urlencoded encoder for POST bodies. Test reserved characters and Unicode.

### F29 — Medium: Credential updates use delete-then-add and ignore deletion status

**Evidence:** [`Packages/HawkSecurity/Sources/HawkSecurity/KeychainStore.swift:25-45`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSecurity/Sources/HawkSecurity/KeychainStore.swift#L25-L45); [`Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift:424-429`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift#L424-L429)
**Validation:** Static; high confidence.

Save passes value/accessibility fields in the deletion query, ignores its status and then adds. Even successful delete followed by failed add loses the old value. Disconnect suppresses every deletion error then marks UI disconnected.

**Impact:** Credentials can be lost on write failure or remain stored after an apparently successful disconnect. Real Keychain update behavior could not be validated in this sandbox; in-memory tests do not cover it.

**Remediation:** Use SecItemUpdate with an identity-only match query and add-on-not-found. Handle errors, keep account changes transactional and test locked/unavailable Keychain behavior on device.

### F30 — High: 20 Hz statistics polling rewrites the full monthly database on every sample

**Evidence:** [`Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift:79-114`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift#L79-L114); [`Packages/HawkStats/Sources/HawkStats/ListeningStatsRecorder.swift:111-145`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkStats/Sources/HawkStats/ListeningStatsRecorder.swift#L111-L145); [`Packages/HawkStats/Sources/HawkStats/ListeningStatsRecorder.swift:155-168`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkStats/Sources/HawkStats/ListeningStatsRecorder.swift#L155-L168)
**Validation:** Source path confirmed and host scaling measured; device energy unmeasured.

Every valid sample creates a DateFormatter, updates the whole bucket, JSON-encodes it and writes atomically. With active playback that is nominally 20 full writes/second, up to 72,000/hour. Probe at 5,000 tracks took ~1.27 seconds for 100 samples; see measured table.

**Impact:** CPU, allocation and storage churn grow with history and continue during playback; actor wait time also delays the UI polling loop.

**Remediation:** Accumulate in memory, flush on a bounded interval/lifecycle event with recoverable checkpoints, reuse calendar/formatter, and profile sustained playback energy.

### F31 — Medium: Monthly statistics never rotate while the recorder remains alive

**Evidence:** [`Packages/HawkStats/Sources/HawkStats/ListeningStatsRecorder.swift:111-114`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkStats/Sources/HawkStats/ListeningStatsRecorder.swift#L111-L114); [`Packages/HawkStats/Sources/HawkStats/ListeningStatsRecorder.swift:142-168`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkStats/Sources/HawkStats/ListeningStatsRecorder.swift#L142-L168)
**Validation:** Static; high confidence.

`activeBucket ?? loadBucket(currentMonth)` reuses the prior month’s bucket without checking its monthKey. It is then saved to the old month file.

**Impact:** Playback across a month/time-zone boundary puts new listening into the wrong month and day-of-month slots.

**Remediation:** Compare month identity on every sample boundary, flush/rotate atomically and inject a clock/calendar for month-change tests.

### F32 — Medium: Recently Played records tracks that never played

**Evidence:** [`Packages/HawkStats/Sources/HawkStats/ListeningStatsRecorder.swift:53-69`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkStats/Sources/HawkStats/ListeningStatsRecorder.swift#L53-L69); [`Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift:110-113`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift#L110-L113)
**Validation:** Paused-history failure reproduced; repeat-one issue static.

The new-song branch records history before checking isPlaying. Probe sends only a paused sample and the track immediately appears. Repeating the same song ID never resets playCountRegistered, so repeat-one can count only one play across successive cycles.

**Impact:** Loading/failed/paused selections pollute history and repeated listens are undercounted.

**Remediation:** Start listening sessions from verified playback advancement, track queue/playback session identity and qualify history/play count using actual rendered time.

### F33 — Medium: Search responses can overwrite newer queries or source selections

**Evidence:** [`Packages/HawkUI/Sources/HawkUI/MainTabView.swift:668-696`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/MainTabView.swift#L668-L696)
**Validation:** Static; high confidence.

Debounce checks the query only before network awaits. Results are committed without checking query/source/request generation afterwards, and old Tasks are not cancelled.

**Impact:** A slow response for an old query can replace the current results or repopulate a cleared search field; repeated typing generates abandoned work.

**Remediation:** Use a cancellable task keyed by normalized query plus source and validate the key at result commit; surface transport errors separately from no results.

### F34 — Medium: Lyrics calibration, backoff and cache lifecycle are incomplete

**Evidence:** [`Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:565-576`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/LibraryViews.swift#L565-L576); [`Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:716-720`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/LibraryViews.swift#L716-L720); [`Packages/HawkLyrics/Sources/HawkLyrics/LyricsEngine.swift:35-95`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkLyrics/Sources/HawkLyrics/LyricsEngine.swift#L35-L95); [`Packages/HawkLyrics/Sources/HawkLyrics/LyricsEngine.swift:165-172`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkLyrics/Sources/HawkLyrics/LyricsEngine.swift#L165-L172); [`Packages/HawkLyrics/Sources/HawkLyrics/LyricsEngine.swift:243-268`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkLyrics/Sources/HawkLyrics/LyricsEngine.swift#L243-L268)
**Validation:** Static; high confidence.

Global offset is applied only when Settings first runs its task, with no onChange for the slider or app-start restore. Existing displayed lyrics are not recalculated on changes. Direct fetch can set rate-limit backoff then immediately issue fallback search. Memory/negative caches and disk cache have no capacity/eviction limits; simultaneous fetches are not deduplicated.

**Impact:** Offsets can appear ineffective until a later visit/refetch; retries and long-term cache growth waste resources.

**Remediation:** Centralize persisted offset state and render-time calibration; stop fallback during backoff, coalesce requests and implement bounded caches.

### F35 — Medium: Artwork upgrading and metadata matching contain reproducible false results

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/ArtworkResolver.swift:30-44`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/ArtworkResolver.swift#L30-L44); [`Packages/HawkCore/Sources/HawkCore/Song.swift:116-124`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkCore/Sources/HawkCore/Song.swift#L116-L124); [`Packages/HawkSources/Sources/HawkSources/SourceResolver.swift:38-76`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/SourceResolver.swift#L38-L76); [`Packages/HawkSources/Sources/HawkSources/SpotifyImporter.swift:132-133`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/SpotifyImporter.swift#L132-L133)
**Validation:** Artwork/version/empty-match probes reproduced.

Upgrading hqdefault.jpg first replaces the substring default.jpg, producing hqhqdefault.jpg, then yields hqmaxresdefault.jpg. Probe confirms that malformed filename. extractVersion("Deliver") returns Live. Empty title/artist against empty title/artist scores 0.9; Spotify accepts >=0.5 despite the shared 0.70 confidence threshold.

**Impact:** Broken artwork and false track/version matches; weak metadata can be labeled confident.

**Remediation:** Match exact URL path components, use token/boundary-aware version extraction, reject missing identifying metadata and unify validated match thresholds.

### F36 — Medium: CarPlay disconnect delegate uses the wrong Swift selector

**Evidence:** [`App/HawkCarPlaySceneDelegate.swift:22-27`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/App/HawkCarPlaySceneDelegate.swift#L22-L27)
**Validation:** Compiler warning and exact selector type-check confirmed.

Standalone iOS type-check warns didDisconnect nearly matches an optional protocol requirement. A selector probe confirms the actual disconnect API imports as templateApplicationScene(_:didDisconnectInterfaceController:), while connect imports as didConnect.

**Impact:** The intended cleanup method is not the actual disconnect callback, leaving a stale interfaceController reference across disconnect/reconnect.

**Remediation:** Implement the exact SDK protocol method and test selector invocation, cleanup and reconnection. The app type-check alone is not runtime proof.

### F37 — Medium: CarPlay lists are static, unbounded snapshots and auxiliary buttons have no handlers

**Evidence:** [`App/HawkCarPlaySceneDelegate.swift:101-159`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/App/HawkCarPlaySceneDelegate.swift#L101-L159); [`App/HawkCarPlaySceneDelegate.swift:200-219`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/App/HawkCarPlaySceneDelegate.swift#L200-L219); [`App/HawkCarPlaySceneDelegate.swift:249-303`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/App/HawkCarPlaySceneDelegate.swift#L249-L303); [`Packages/HawkPlayback/Sources/HawkPlayback/CarPlaySyncManager.swift:84-96`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/CarPlaySyncManager.swift#L84-L96)
**Validation:** Static; high confidence.

Favorites/playlists load once per root construction. Every track is eagerly converted to a CPListItem; there is no paging to template limits. Now Playing enables Up Next and Album Artist buttons without registering an observer. Artist aggregation adds Favorites twice and substring matching mixes artists; queue selection rebuilds all tiers as context.

**Impact:** Long libraries waste main-thread work, phone edits remain stale, buttons have no implemented action, and CarPlay navigation loses queue semantics.

**Remediation:** Observe library generations, bound/page templates using platform limits, register/remove Now Playing observers, use artist/queue entry IDs and test thousands of entries on hardware.

### F38 — High: App Store privacy declarations and an in-app privacy policy are missing

**Evidence:** [`App/HawkApp.swift:8`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/App/HawkApp.swift#L8); [`Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:407-738`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/LibraryViews.swift#L407-L738); [`project.yml:19-21`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/project.yml#L19-L21)
**Validation:** Static; high confidence.

Tracked-file inventory has no PrivacyInfo.xcprivacy; code uses UserDefaults/AppStorage and file metadata APIs. Settings offers a repository link but no accessible privacy-policy link. This is a source finding; the final archive and App Store Connect metadata were not available.

**Impact:** Privacy submission readiness is blocked pending accurate declarations and built-bundle verification. “Zero telemetry” does not remove privacy-policy or required-reason obligations.

**Remediation:** Add a bundled app privacy manifest with justified approved reasons, review actual external data flows and add the privacy policy in-app and in submission metadata. Validate the archive privacy report. See Apple sources A1–A3.

### F39 — High: Current release configuration cannot establish a signed App Store/CarPlay distribution

**Evidence:** [`project.yml:6-10`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/project.yml#L6-L10); [`project.yml:59-64`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/project.yml#L59-L64); [`Configuration/HAWK-CarPlay.entitlements:5-6`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Configuration/HAWK-CarPlay.entitlements#L5-L6); [`Scripts/build_ipa.sh:75-100`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Scripts/build_ipa.sh#L75-L100)
**Validation:** Static; high confidence.

Signing is disabled in project and archive commands. The reference CarPlay entitlement file is not wired via CODE_SIGN_ENTITLEMENTS in either project.yml or project.pbxproj. The script zips an unsigned app instead of a distribution export.

**Impact:** An unsigned sideloading package is not App Store readiness or approved CarPlay capability. Account entitlement approval and provisioning remain unknown.

**Remediation:** Create explicit development/sideload/App Store configurations, wire authorized entitlements and profiles, archive/export with distribution signing and validate the result. See A4.

### F40 — Medium: App icon contains an alpha channel and needs distribution validation

**Evidence:** [`Resources/Assets.xcassets/AppIcon.appiconset/Contents.json:1-10`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json#L1-L10); [`Scripts/generate_icon.swift:98-106`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Scripts/generate_icon.swift#L98-L106)
**Validation:** Asset metadata measured; submission rejection not tested.

sips and PNG header inspection identify a 1024×1024 RGBA PNG (color type 6) for AppIcon. The generator uses premultipliedLast for the master icon, although the visual background looks opaque.

**Impact:** Icon packaging can fail App Store asset validation; this audit did not obtain a compiled distribution asset or upload rejection.

**Remediation:** Export a true opaque RGB master icon, regenerate assets and run archive/App Store validation. Preserve alpha only for the separate in-app glyph.

### F41 — High: Test wiring and assertions do not substantiate product readiness

**Evidence:** [`Package.swift:22-85`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Package.swift#L22-L85); [`Tests/HawkSecurityTests/HawkSecurityTests.swift:35`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Tests/HawkSecurityTests/HawkSecurityTests.swift#L35); [`Tests/HawkVerify/main.swift:478-491`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Tests/HawkVerify/main.swift#L478-L491); [`Tests/HawkVerify/main.swift:613-620`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Tests/HawkVerify/main.swift#L613-L620); [`Tests/HawkVerify/main.swift:756-757`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Tests/HawkVerify/main.swift#L756-L757)
**Validation:** Static; high confidence.

No testTarget exists; swift test reports no tests found. Security XCTest omits try for throwing delete (standalone type-check confirms). Harness asserts a hardcoded drift number, unconditional true hardware configuration and count >= 0 for CarPlay. Keychain unit check uses inMemoryOnly; later Google checks touch the shared store and suppress errors.

**Impact:** Green harness assertions can coexist with broken audio, CarPlay, persistence and Keychain behavior. Tests are not isolated from local settings/shared stores.

**Remediation:** Register XCTest targets, fix compile diagnostics, inject isolated stores/clock/network, replace tautologies with observed invariants, separate live/device suites and publish actual result bundles. Never run shared-account tests against real user credentials.

### F42 — Medium: Documentation overstates implementation and verification

**Evidence:** [`README.md:15-16`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/README.md#L15-L16); [`README.md:48-67`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/README.md#L48-L67); [`README.md:113-124`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/README.md#L113-L124); [`CHANGELOG.md:49-60`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/CHANGELOG.md#L49-L60); [`TEST_REPORT.md:3-8`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/TEST_REPORT.md#L3-L8); [`IPA_VERIFICATION_REPORT.md:15-22`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/IPA_VERIFICATION_REPORT.md#L15-L22)
**Validation:** Static; high confidence.

Counts differ between README badge (151), README expected output (64), old test report and current harness. Claims of real EQ, true gapless, authenticated YouTube streams and hardware verification exceed the implemented paths/evidence. Existing reports refer to earlier environments and artifacts.

**Impact:** Maintainers/users can mistake historical or synthetic checks for current release assurance.

**Remediation:** Rewrite feature status from current code and link each release claim to immutable commit, command, result bundle and actual device evidence. Keep planned features explicitly separate from implemented ones.

### F43 — Medium: Accessibility and layout support are partial

**Evidence:** [`Packages/HawkUI/Sources/HawkUI/NowPlayingView.swift:130`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/NowPlayingView.swift#L130); [`Packages/HawkUI/Sources/HawkUI/NowPlayingView.swift:205-264`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/NowPlayingView.swift#L205-L264); [`Packages/HawkUI/Sources/HawkUI/NowPlayingView.swift:508-520`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/NowPlayingView.swift#L508-L520); [`Packages/HawkUI/Sources/HawkUI/MiniPlayerView.swift:79-89`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/MiniPlayerView.swift#L79-L89); [`Packages/HawkUI/Sources/HawkUI/ArtworkMeshGradient.swift:37-43`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/ArtworkMeshGradient.swift#L37-L43); [`Packages/HawkUI/Sources/HawkUI/HawkColors.swift:289-312`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/HawkColors.swift#L289-L312)
**Validation:** Static; high confidence.

Core text uses fixed point sizes; artwork is fixed 320×320; word-synced lyrics use a nonwrapping HStack. Several mini-player controls are 32×32 and the ambient animation repeats without Reduce Motion handling. Transport labels exist, but shuffle/repeat/favorite state is not exposed as a value.

**Impact:** Large accessibility text, smaller screens and long lyric lines risk clipping; motion/touch/accessibility usability remains below the advertised full support.

**Remediation:** Use scalable fonts and adaptive geometry/wrapping, larger accessible hit areas, semantic values and full Reduce Motion coverage. Validate VoiceOver, largest text sizes, contrast and iPad layouts on device.

### F44 — Medium: Library aggregation repeatedly rescans files and changes metadata identity

**Evidence:** [`Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:812-823`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/LibraryViews.swift#L812-L823); [`Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:1088-1102`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/LibraryViews.swift#L1088-L1102); [`Packages/HawkSources/Sources/HawkSources/LocalLibrarySource.swift:25-48`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/LocalLibrarySource.swift#L25-L48); [`Packages/HawkCore/Sources/HawkCore/TrackDeduplicator.swift:48-69`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkCore/Sources/HawkCore/TrackDeduplicator.swift#L48-L69)
**Validation:** Static; high confidence.

Each library route requests a complete scan and serial AVAsset metadata extraction with no persistent index or cancellation checks. Favorites are appended separately and again via all playlists before dedup. Merge omits dateAdded so it defaults to now; albums group only by title, merging unrelated albums with identical names.

**Impact:** Large libraries have repeated slow scans and inconsistent Recently Added/album grouping.

**Remediation:** Build an incremental metadata index keyed by stable file/recording identity, cache scan results, preserve dateAdded in merges, and group albums by provider album ID plus artist.

### F45 — Medium: Quality ceilings and source format support are not enforced end-to-end

**Evidence:** [`Packages/HawkSources/Sources/HawkSources/YouTubeSource.swift:114-150`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/YouTubeSource.swift#L114-L150); [`Packages/HawkSources/Sources/HawkSources/JioSaavnSource.swift:65-81`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/JioSaavnSource.swift#L65-L81); [`Packages/HawkSources/Sources/HawkSources/LocalLibrarySource.swift:60-70`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/LocalLibrarySource.swift#L60-L70); [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:62-68`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L62-L68); [`Packages/HawkNetworking/Sources/HawkNetworking/NetworkMonitor.swift:39-45`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkNetworking/Sources/HawkNetworking/NetworkMonitor.swift#L39-L45)
**Validation:** Static; high confidence.

YouTube fallback chooses highest bitrate even when none fits the ceiling and does not restrict formats to platform-playable codecs. Jio leaves the decrypted bitrate URL unchanged on lower ceilings. Local files are always labeled lossless, even MP3. NetworkMonitor has no playback caller. SourceStream headers are ignored by both AVPlayer and downloader.

**Impact:** Data-saver/network expectations and quality labels can be wrong, and a future authenticated/custom-header source cannot work correctly.

**Remediation:** Enforce actual codec/bitrate capability selection, surface unavailable ceilings, use network policy deliberately, label technical quality truthfully and propagate authorized headers safely.

### F46 — Medium: Playback restoration and audio-session reset recovery are absent

**Evidence:** [`App/HawkApp.swift:10-30`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/App/HawkApp.swift#L10-L30); [`Packages/HawkPlayback/Sources/HawkPlayback/QueueManager.swift:207-214`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/QueueManager.swift#L207-L214); [`Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift:354-420`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift#L354-L420)
**Validation:** Static; high confidence.

Queue/current position are in memory only; there is no scene-phase snapshot/restore. Session is activated at engine initialization, not just before playback; interruption-ended resume does not explicitly reactivate it, and no media-services-reset handling is registered. Notification tokens/remote handlers have no lifecycle teardown for public non-singleton engine instances.

**Impact:** Relaunch loses listening context; session reset/interruption behavior is fragile and additional engine instances register duplicate global callbacks.

**Remediation:** Persist queue/position with explicit restoration intent, own notification/command tokens, reactivate/rebuild the session when needed and test calls/Siri/routes/media reset. Do not auto-resume after a user pause.

### F47 — Medium: Errors are hidden from users and import/provider capabilities are overstated

**Evidence:** [`Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift:19`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift#L19); [`Packages/HawkUI/Sources/HawkUI/MainTabView.swift:21-112`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/MainTabView.swift#L21-L112); [`Packages/HawkUI/Sources/HawkUI/MainTabView.swift:360-389`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/MainTabView.swift#L360-L389); [`Packages/HawkUI/Sources/HawkUI/PlaylistImportView.swift:83-85`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/PlaylistImportView.swift#L83-L85); [`Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift:342-387`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift#L342-L387); [`Packages/HawkSources/Sources/HawkSources/YouTubeSource.swift:23-59`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkSources/Sources/HawkSources/YouTubeSource.swift#L23-L59)
**Validation:** Static; high confidence.

Coordinator errorMessage has no rendered consumer in the application. Discovery uses try? and presents empty results on failures. Playlist UI advertises public YouTube Music lists, but fetchTracksFromURL has Spotify/M3U/JSON paths only; it cannot parse YouTube HTML. Search filters/capabilities advertise album/artist detail that the protocol does not implement.

**Impact:** Playback fails without actionable feedback and users encounter unsupported flows presented as supported.

**Remediation:** Add observable error/retry UX and distinguish empty data from failure; implement the promised provider-specific imports/details or remove those claims.

### F48 — Medium: The tracked GPL license is incomplete

**Evidence:** [`LICENSE:154-179`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/LICENSE#L154-L179); [`Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:695-700`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Packages/HawkUI/Sources/HawkUI/LibraryViews.swift#L695-L700)
**Validation:** Static; high confidence.

The file stops partway through section 2 and substitutes “[Full GPLv3 Terms apply to the HAWK codebase]” for the remaining terms. App About only displays the license name; notices are not linked there.

**Impact:** Distribution lacks the complete license text represented by project documentation. This is a packaging/provenance finding, not a legal determination of ownership or compatibility.

**Remediation:** Include the complete unmodified chosen license and accessible third-party notices, then review distribution/service permissions with the rights holder before submission.

### F49 — Low: Build/release tooling is mutable and not fully reproducible

**Evidence:** [`Scripts/build_ipa.sh:65-71`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Scripts/build_ipa.sh#L65-L71); [`Scripts/build_ipa.sh:89-92`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Scripts/build_ipa.sh#L89-L92); [`Scripts/build_ipa.sh:121-124`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Scripts/build_ipa.sh#L121-L124); [`.github/workflows/ci.yml:19-39`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/.github/workflows/ci.yml#L19-L39); [`Scripts/generate_icon.swift:11-14`](https://github.com/krtvysinghhhh/Hawk/blob/8abf1bc1b068884c23711c8b55958b55aec23278/Scripts/generate_icon.swift#L11-L14)
**Validation:** Static; high confidence.

IPA build rewrites tracked OAuth configuration/project through configure_oauth, updates an existing ZIP without first removing it, and copies outputs into user folders. CI installs unpinned XcodeGen, selects Xcode opportunistically, and actions use mutable major tags. Icon generator prefers a developer-specific external path and otherwise reprocesses its own generated logo.

**Impact:** Builds can dirty the source, retain stale ZIP members or produce tool/version-dependent artifacts; icon regeneration is not a reproducible source pipeline.

**Remediation:** Generate build inputs outside source, recreate archives from clean staging, parameterize output destinations, pin tooling/actions and retain a canonical checked-in source asset.



---

# Remediation execution status

Baseline commit: `8abf1bc1b068884c23711c8b55958b55aec23278`.
Work is uncommitted. Updated 27 November 2026. This is an implementation and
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

## Baseline performance evidence and limits

Host probes at the baseline commit measured 1,000 sequential next operations at 280.6 ms, 10,000 at 2,525.6 ms, and 50,000 at 12,731.5 ms. Recording 100 immediate samples with prepopulated buckets of 100, 1,000 and 5,000 tracks took 105.1, 314.2 and 1,270.2 ms respectively. These are synthetic macOS host probes, not iPhone latency, FPS, energy or maximum capacity results. The new queue uses direct timeline indexing and statistics batch disk writes; rerun controlled device benchmarks before asserting a performance improvement or a maximum supported library size.

## Official release references

- A1: [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) — privacy disclosures, accurate functionality and third-party content authorization require release review.
- A2: [Privacy manifest files](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files).
- A3: [Approved required-reason API purposes](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons).
- A4: [Preparing an iOS app for CarPlay development](https://developer.apple.com/documentation/carplay/preparing-your-ios-app-for-carplay-development).

## Baseline tracked-file coverage ledger

This inventory records all 96 tracked files at the baseline commit. Text/source/configuration files were reviewed; PNGs received metadata inspection and the app icon was visually inspected. Binary line counts are not meaningful. A reviewed file is not proof of correctness. Hashes describe the baseline, not the modified worktree.

| Path | Text lines | SHA-256 |
|---|---:|---|
| `.github/workflows/ci.yml` | 51 | `7ac23b1c44dd92f0bbd7a97ab7adcfe46586cf19b57635d45c891d4d83860d0b` |
| `.gitignore` | 37 | `cf8aafad90e4ad017fec8c9ec1cb96b713d1a8d13fb3a2153c024e2122ad722b` |
| `ARCHITECTURE.md` | 208 | `bd04b604e65fe1fba6eb0b097e6e8d3bdb99a1c04bc8e124bc9dd697b3c8dccd` |
| `ARCHITECTURE_DECISIONS.md` | 100 | `0526cc883c18a41929ce04b61dfd7bb64703d56d02305c27ef3e14bce7a9c705` |
| `ATTRIBUTIONS.md` | 20 | `7e04467e9f5aad469be0f0031254c0bf5314b08a4b1a9072586e85abec927ac4` |
| `App/HawkApp.swift` | 32 | `ca326dd3dd43979b9902f2cea77ce966bca56c2effd5adf3514f9418b59e43c1` |
| `App/HawkCarPlaySceneDelegate.swift` | 305 | `4a112d3c67b7b8a74a8a91347378275a21f7ea4f20dec642eb788adddabdb7f2` |
| `BUILD_GUIDE.md` | 45 | `2872f125aa760c1572c76c4dcf5ab340a6e48b3daa8197a70197cafd313152c6` |
| `CHANGELOG.md` | 219 | `d58e888f4a0a727c29655d46122904795e166065c96f9ccf1c0ac79b1fa19723` |
| `CONTRIBUTING.md` | 49 | `7c414b02a70022e92d0c78e87fe3e6f2cd64e2c0eb1c45812ccc107c0876377e` |
| `Configuration/GoogleOAuth.xcconfig` | 3 | `97e96931561f1e89f6e383a8929971b811c4bdc424a854a7461769655e847607` |
| `Configuration/HAWK-CarPlay.entitlements` | 8 | `e1d7e8ce16d6710b583ab41e58be6cd25453a234de8ea9cb68b2aa0a7eb14c0a` |
| `Configuration/Info.plist` | 91 | `35cd5d2301c2999b6f78f0caf8f10f35a15a63063f239ea4302fc910f0789c92` |
| `DEPENDENCIES.md` | 37 | `96aa08a69f11b3f4f687fc7d7473fb7b1493c2b2e00f668a5947cbf1586366df` |
| `DEPENDENCY_AUDIT.md` | 47 | `1179ce1ee55744030560ba52b2448c88452adce78107b5f0155013a5e89ba735` |
| `DEVELOPMENT.md` | 73 | `511f002f505ad729c854c2bc4ee4813abb0290df56bfe8be7252d5e706d75fab` |
| `FEATURE_INVENTORY.md` | 67 | `21a275b7e030ad98f22163be3ab7fe183f9b151e8660232aa148d70cbb76b419` |
| `HAWK.xcodeproj/project.pbxproj` | 415 | `c96f035cc5aa6111195a671c4d7efffae220232f740911786e0c63e40225b715` |
| `HAWK.xcodeproj/project.xcworkspace/contents.xcworkspacedata` | 7 | `7f3b00b5c3fdb45242d7b87e1e5c4e25d1fa8129a16c94295ecc4e8ea2235c5f` |
| `HAWK.xcworkspace/contents.xcworkspacedata` | 7 | `b07d7c6e2086d96f9cbff7577b6127e1239ec3b728eb33d60f0cf8bbacb0b81b` |
| `IOS_FEATURE_MAPPING.md` | 88 | `b6722d21363d636d8780f56e0c1f34afdcdeebfa07fbd030f5bfb87a4e10860b` |
| `IPA_VERIFICATION_REPORT.md` | 54 | `1b19de4c2697d2cce93b443a16ac7a635ec01b568453aae4b2038d45b2188540` |
| `LICENSE` | 179 | `d71f893217258371360c73c4c15ad1500059efc0721808ce1f47abf70a1aebcd` |
| `LICENSE_AUDIT.md` | 72 | `2dcbc482d110a41bccebf597f8e4c94816a38262a4f7f7b461fd9eccd6e78589` |
| `MIGRATION_PLAN.md` | 82 | `71c8cd145058b31295cc2b3f5ae0b5c551cb581fe866bcae7273a17ab889c239` |
| `PROJECT_STATUS.md` | 89 | `6a16cb3325fddd4a1303d18ef4797b51bdab6111e030fe3fb75b424adaf282b0` |
| `Package.swift` | 85 | `2dcce70aadd65b98a3bb2153fc80b83a3d6ba15ad8123adf73c465e9e51db1c5` |
| `Packages/HawkCore/Sources/HawkCore/ArtistRef.swift` | 13 | `65e4be3627a39d1d11443a690a5f3bbe6c7da6623da0606dffcd9e6fdfb844b5` |
| `Packages/HawkCore/Sources/HawkCore/AudioQuality.swift` | 31 | `6cde9e9eb3bbb4a5aefdae4f56714bd38ec2eecc82007245885b74c0d695cddc` |
| `Packages/HawkCore/Sources/HawkCore/HawkError.swift` | 40 | `c8321e2af15d5a0c69c25e62c4a616c995bdb436968e5a7211ddc72865fcad9f` |
| `Packages/HawkCore/Sources/HawkCore/PlaybackState.swift` | 55 | `de1dc178b47eb5738c6fb982a80f7053121d941c391388e6954023ef836837e1` |
| `Packages/HawkCore/Sources/HawkCore/Playlist.swift` | 38 | `3e9462098de203b1a441f6304bf5a9ac0f5a3ce96ca068c216df8597eb58d56e` |
| `Packages/HawkCore/Sources/HawkCore/PlaylistStore.swift` | 192 | `78a81bd8b2109e017b36a3f96533c5c1259a76737f9542591bbdd3866681641c` |
| `Packages/HawkCore/Sources/HawkCore/QueueTier.swift` | 23 | `c11ca9842f6bf408709d1b83bf001c851984ceb38097b60f8c4d99634bfd43e4` |
| `Packages/HawkCore/Sources/HawkCore/SearchResult.swift` | 83 | `19950e279f7b834b28ccba561246235334b19e24101e929e7b8a10c671c071c1` |
| `Packages/HawkCore/Sources/HawkCore/Song.swift` | 170 | `83a4087a9f38a5f5f5ee893d9ab9bf94fd5a48e7682f009058d4ef57b5bf1564` |
| `Packages/HawkCore/Sources/HawkCore/TrackDeduplicator.swift` | 72 | `ffd6893c369514a5adb76b22776af6e82fe5396b2b606e283b861df4757538ed` |
| `Packages/HawkLyrics/Sources/HawkLyrics/LyricLine.swift` | 163 | `4def772664da641e9eca034f398c851ce0d65748d03309d50061ea160fb2e6b7` |
| `Packages/HawkLyrics/Sources/HawkLyrics/LyricsEngine.swift` | 270 | `97a465ba90e388c11a020cff2a0c161d3d14b900989f3d6c3588f220a76e4a79` |
| `Packages/HawkNetworking/Sources/HawkNetworking/HawkHttpClient.swift` | 105 | `c3a15db64207e15e7c10fa0d9611b6195586a7049143cb1e31bf061dd0cecf09` |
| `Packages/HawkNetworking/Sources/HawkNetworking/NetworkMonitor.swift` | 47 | `b4879398999abf694fd5e62c32d7193509d4a55a835dba07bf18b97558768d64` |
| `Packages/HawkPlayback/Sources/HawkPlayback/CarPlaySyncManager.swift` | 110 | `914f1d0949c6bac3c4d55e7113ed9048b45b5aad5bb0e11fecaf151b7f129b88` |
| `Packages/HawkPlayback/Sources/HawkPlayback/EqualizerManager.swift` | 165 | `568a6dfa06216e3c865bcd5a7b39e1e5e13ca48839c9766e764b71eec475e5fa` |
| `Packages/HawkPlayback/Sources/HawkPlayback/HawkAudioEngine.swift` | 522 | `abcf869d09094b415ecb65a25003e5455e7bd1f5e5cb86888a83dbcac35fc11c` |
| `Packages/HawkPlayback/Sources/HawkPlayback/QueueManager.swift` | 215 | `e5aaa9e984fe75446a216e60e872233c53a201fb5fe743ac1c29a1a020256eb5` |
| `Packages/HawkSecurity/Sources/HawkSecurity/CryptoUtils.swift` | 73 | `2a889af88ed2b490db30c5f7d4b171becbecab96606a7ca1bb81f4d3621deda6` |
| `Packages/HawkSecurity/Sources/HawkSecurity/KeychainStore.swift` | 106 | `e59dff57d20349db619671a37654308cc5054bf9cd90ffb2812d339d257b9e90` |
| `Packages/HawkSources/Sources/HawkSources/ArtworkResolver.swift` | 54 | `889adcf0241626245dc6882722df69038da2bc94623c1827c92117537a99d537` |
| `Packages/HawkSources/Sources/HawkSources/DownloadManager.swift` | 252 | `3b0e58c9eb335eb1c148c05010e6eddb6579016a6ababc5961c6a67b0760bd09` |
| `Packages/HawkSources/Sources/HawkSources/GoogleMusicSyncManager.swift` | 895 | `7da318ca7e468fc105e00f01e1bc2a144448aad409143a0ae32d6d65991b0e12` |
| `Packages/HawkSources/Sources/HawkSources/JioSaavnSource.swift` | 177 | `2d31bd273c2f1198270a072a4a5335d4366b69895b6ca31e4839df1e83d33653` |
| `Packages/HawkSources/Sources/HawkSources/LocalLibrarySource.swift` | 107 | `a1ca684ade8b92436f7dc72b854fb9250ef829df0848d24b4ae019ac4613e495` |
| `Packages/HawkSources/Sources/HawkSources/MusicClassificationService.swift` | 219 | `3255f08ecd87d51d063a89ac69725b45b22ffe639cfe06afe1719e0f728fe9b7` |
| `Packages/HawkSources/Sources/HawkSources/MusicSource.swift` | 47 | `f45e668e5994fa3d1eddcc8022ca37fdba3d5b59a90a0d11a105ce4af3c54599` |
| `Packages/HawkSources/Sources/HawkSources/SourceResolver.swift` | 232 | `62aff15cbffffbf9b95e83e426f12328d542e1694014eb8ad3b6335250c576fb` |
| `Packages/HawkSources/Sources/HawkSources/SpotifyImporter.swift` | 139 | `40296114689f9ddf132c31179fbb8f8e3788422f944115de39f0f2010c9fdea2` |
| `Packages/HawkSources/Sources/HawkSources/UniversalPlaylistImporter.swift` | 441 | `17ce3295988b8129b2ebd3405193a6850f0fa57417cc1b50728cf7451138e799` |
| `Packages/HawkSources/Sources/HawkSources/YouTubeSource.swift` | 267 | `64bf7a6b272bc16cc4d32d849ad2fc903c7dc1877d439774564d2c731c310ee1` |
| `Packages/HawkStats/Sources/HawkStats/ListeningStatsRecorder.swift` | 176 | `65c8b46a8cd03de5cf9dcbd266102576adfa27913dab7e7871b3d742dd649669` |
| `Packages/HawkStats/Sources/HawkStats/MonthlyStats.swift` | 57 | `ec3c609f09e75556fa3ac31bd40c3e43e3594e9424d3e5b360a1c53b790ba4f9` |
| `Packages/HawkUI/Sources/HawkUI/ArtworkMeshGradient.swift` | 46 | `5e3112783080d2daa0c62794889db1e2eb68cf30256c5b652774dc4d984b0db0` |
| `Packages/HawkUI/Sources/HawkUI/GoogleYouTubeMusicSettingsView.swift` | 504 | `c889a8d29f76df5615e93612aa0e25506fdc945911b09d9005aed12e0ef33ab5` |
| `Packages/HawkUI/Sources/HawkUI/HawkColors.swift` | 314 | `74ef4a5cabfb10baf9380f8010bf06ca3f032e9d938dc183585f05f3e3bc4146` |
| `Packages/HawkUI/Sources/HawkUI/LibraryViews.swift` | 1244 | `2b43d3bb6dbfdfbe435a5ddc41f2a9334d5429aebc6c17d1d1a6b101af29b9c8` |
| `Packages/HawkUI/Sources/HawkUI/MainTabView.swift` | 886 | `5e180224ce401d4d2ea1e5b2bd958bbefcc9345ef5c50642c7e176eb88495fc7` |
| `Packages/HawkUI/Sources/HawkUI/MiniPlayerView.swift` | 100 | `96c0091105e4826aece0f0ef939e4c8cd5b406c73a8675605d43ccc495ed38b6` |
| `Packages/HawkUI/Sources/HawkUI/NowPlayingView.swift` | 607 | `c54d0ba5858c27661a1bfad09b7378ade951a3463d38de4b9377e5976ddf86d2` |
| `Packages/HawkUI/Sources/HawkUI/PlaybackCoordinator.swift` | 265 | `4d3c9d12e4bf656d0a6f304afed50b60dbd5d7ab4b27b4258879679d2844e63f` |
| `Packages/HawkUI/Sources/HawkUI/PlaylistImportView.swift` | 375 | `12f9381ca045e09a40f7eae799bc30d714ce120f1b75f250fb9b764bad855004` |
| `README.md` | 148 | `dd50599d37e94f48d6f37aa8b1135aca5d44b9173913333baed20ad152925ed2` |
| `REFERENCE_AUDIT.md` | 121 | `44d72175fc023ad09993e7ab6c6c7f691cde8e583372431fdd90473744ea218b` |
| `RELEASE_GUIDE.md` | 35 | `8f73a81cc706d7f5977afdcc236308bde585d541e7fcb6c0d8c5b5a89f3caac0` |
| `Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` | binary | `18668f9cd44798638adee77ca428dd89ac96985938ac56e45277f7df2b437b4b` |
| `Resources/Assets.xcassets/AppIcon.appiconset/Contents.json` | 14 | `d4d68195680c470551b17485719dcfae11622782439edc8b2412af1e5d35e9cd` |
| `Resources/Assets.xcassets/Contents.json` | 6 | `0fd49ba3c3585c709678e0046a821c3c60685ec7063720d30d3a3448be3a208b` |
| `Resources/hawk-glyph.png` | binary | `20ea6a9ffc501c3decfce0596dbcbdd5f764af6b881d9a9ee5b408bcc16d57ce` |
| `Resources/hawk-logo.png` | binary | `18668f9cd44798638adee77ca428dd89ac96985938ac56e45277f7df2b437b4b` |
| `SECURITY.md` | 33 | `909e2dde533f1d923bd4ddfb0db369c05909564eba5d12c370f527a7d44bf5ed` |
| `SECURITY_AUDIT.md` | 96 | `c2d4414d512df449eea62570b9c4279f8a22a63639720dc90f1c457b60322da3` |
| `Scripts/build.sh` | 22 | `2984a0a0c0afb75a0d8b7b7eda25833a12339d4e930728f99048ced26ce80885` |
| `Scripts/build_ipa.sh` | 124 | `7e07798468ee0d80ff24df223ef8395f45da8ad7ed97931a0ad67faf558fc70d` |
| `Scripts/configure_oauth.sh` | 215 | `32342088417772ead5dc6e13e679a084abc1019aca5ea7057aef57743325e8bf` |
| `Scripts/generate_icon.swift` | 189 | `dcf36a62db396e208b2f575f446e0ee25f033291bdf85efa4b1a5e3692cfe5b5` |
| `Scripts/verify.sh` | 15 | `fe889a23f8c39b8baecd9ed57239c100806885b9d15d5080bb09353436b13958` |
| `TEST_REPORT.md` | 114 | `070569dfc9d25b16fd9e18c58d12bf0c941bdf8909d1407a2c85fefd4bd1d638` |
| `THIRD_PARTY_NOTICES.md` | 47 | `2d85531a416400699e307e7aa343310bba634a35ae35e04c0a672c488b5e7fc6` |
| `Tests/HawkCoreTests/HawkCoreTests.swift` | 46 | `e6fe56598d34447192067fa701b9feb743b82b0c039cc301b81c24886fb298bc` |
| `Tests/HawkLyricsTests/HawkLyricsTests.swift` | 38 | `a4bf5211df91d48b55a125dd6569faa640af6909f63a3192e09ace8b05e1e8d4` |
| `Tests/HawkNetworkingTests/HawkNetworkingTests.swift` | 18 | `7d75cae0eca49dfe94bd4ad06f1da7f99f7dadcd937e1b07add4220a84ba502e` |
| `Tests/HawkPlaybackTests/HawkPlaybackTests.swift` | 50 | `5b3f7b2fd039f891b7595464f321f9c2490d0c03f89e1b218873c0d720ed0659` |
| `Tests/HawkSecurityTests/HawkSecurityTests.swift` | 39 | `a1b54812e0abc1c6e0197420e7dac08517ddce86fd852089114cecb5f2a07d1d` |
| `Tests/HawkSourcesTests/HawkSourcesTests.swift` | 36 | `84bf87bf9fa3ae3a9ed58656ebd110ba9b95e6fe449446c31bc8cf190aaf102b` |
| `Tests/HawkStatsTests/HawkStatsTests.swift` | 40 | `dbe3dfbe729dc8da7bda5b3ecb8c9caece7704909b514a81d57eeb33e9806b30` |
| `Tests/HawkVerify/main.swift` | 799 | `58dac55488d7a5012bf8732b6fbe20a814354bbdfa83394b79c8bc13169d2e22` |
| `project.yml` | 81 | `d4d7558dd4aa8034b831a33938fcdb2bba5209e828089af71f714dbec6badf10` |
| `requirements-build.txt` | 2 | `45b758b9a5d41453dd3a68fe142c5dfda9ac6c9d6835fb0b475152ae04c27b7b` |
