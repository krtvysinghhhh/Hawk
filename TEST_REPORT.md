# HAWK 1.6.0 Build 10 validation · 2026-12-12

**Delay release.** No physical or simulator tests executed. Each status applies to every check in its row. Prior reports below are historical only.

[PR #2](https://github.com/krtvysinghhhh/Hawk/pull/2) source 033ca00f65b78d16b5a9485120eda92b07585a14. Clean candidate-build-10 worktree at 7866d2a92b00f44786e467db6cf9816a68ea10b4 before documentation edits. The distribution adds only README, IPA, checksum and ZIP. [Source CI job](https://github.com/krtvysinghhhh/Hawk/actions/runs/48979852411/job/150649901239) used Xcode 26.6 (17F113), Apple Swift 6.3.3 targeting arm64 macOS. CI evidence was reviewed, not rerun on the distribution commit.

| Checks | Status | Evidence or prerequisite |
|---|---|---|
| Candidate parent, IPA hash, ZIP integrity, embedded version, bundle, architecture and unsigned executable | Automated test passed | [Binary verification](IPA_VERIFICATION_REPORT.md) |
| Swift package tests, XcodeGen, generic iOS Release, packaging and artifact upload | Automated test passed | 56/56, zero failures. Connected Libraries 13, other Sources 13, HTTP failure 4, Core 6, lyrics 2, networking 2, playback 10, security 3, stats 3 |
| Fixture pagination, cursor loop, malformed cursor, partial rollback, mixed-account rejection, ordering, duplicates, unavailable entries, repeat import, account isolation, disconnect cleanup, late response, request construction, error classification and ranking | Automated test passed | ConnectedLibrariesTests in the job above. No live account evidence |
| Local Mac model, OS, Xcode, Swift, Console, Instruments, Mirroring and terminal-phone | Blocked | Linux x86_64 workspace. No Mac bridge, Apple toolchain or executable terminal-phone. Source checkout alone requires Apple silicon and Xcode |
| iPhone 12 identity, iOS, trust, Developer Mode, battery, storage and installed HAWK version | Blocked | No device bridge, USB bus or usbmuxd socket. Recheck IPA on receiving Mac before signing |
| Debug build, simulator build and simulator tests | Blocked | Apple SDK unavailable locally. Hosted Release is separate |
| In-place upgrade, local files, playlist order, downloads, position, queue, shuffle, repeat, search history and account preservation | Blocked | Need existing installation and matching signing identity |
| Fresh install | Not tested | No disposable target. Do not uninstall existing app |
| Cold, warm and repeat launches, termination and restoration without autoplay | Blocked | Physical target unavailable |
| Live Google consent, identity, likes, owned playlists, source counts, pagination, duplicates, order, 1,000+ likes, manual refresh and upstream addition/removal | Blocked | No authorized live session. See [coverage limits](CONNECTED_LIBRARIES.md) |
| Token refresh, relaunch, termination, reconnect, disconnect, Keychain/cache purge, local data protection, switch A to B | Blocked | Requires authorized accounts and approval before destructive checks |
| Wi-Fi loss, Airplane Mode, offline launch, browsing, search, local playback and network recovery | Blocked | Requires reachable phone and setting confirmation |
| Early/middle/final cancellation, concurrent refresh, foreground staleness, background scheduling, execution and expiration | Blocked | App/HawkApp.swift lines 20–33 register and submit a request. No explicit expiration handler there. Observe completion and cancellation on device |
| Live provider timeout, malformed payload, authentication failure and transaction protection | Blocked | Requires controlled provider conditions. Fixture classification alone is insufficient |
| Home, Explore, Search, Library, Settings, personalized/cache/fallback shelves, hide feedback, search cancellation, provider failures and full-row taps | Blocked | Device UI unavailable |
| Local audio, JSON/M3U preview, import, order, export, download progress/pause/resume/retry/cancel/removal | Blocked | Requires disposable device fixtures and permission before removal |
| Player fit without scrolling, transport, seek, shuffle, repeat, queue, lyrics, EQ, crossfade, gapless, rapid input and large queues | Blocked | Physical playback unavailable |
| Background/locked playback, lock screen and Control Center commands, interruptions, headphone/Bluetooth removal and 30-minute endurance | Blocked | Requires phone and audio hardware |
| VoiceOver labels/navigation, Dynamic Type range, both appearances, contrast, Reduce Motion, target sizes, truncation, overlap and screenshots | Blocked | Requires accessible iPhone 12 and reversible settings changes |
| Launch, sync, search, memory, CPU, energy and large-library responsiveness | Blocked | [Performance evidence](PERFORMANCE_REPORT.md) |
| CarPlay | Blocked | No authorized target |
| Spotify live integration | Not applicable | Disabled pending approval |
| Build 11 and corrected-device retest | Not applicable | No binary change |

## Physical validation retry · 2026-12-12

The owner reported a connected iPhone. Device discovery remains **Blocked** in this session. Linux x86_64 has no exposed USB bus, usbmuxd socket, Apple tools or Mac control bridge. The terminal-phone source checkout is present but cannot run here. No launch, installation, authentication, profiling or device setting changes occurred. No performance samples were collected.

**Automated test passed** for repeat `sha256sum -c *.sha256`, `unzip -tq *.ipa` and comparison of App, Packages, Tests, Configuration and project.yml against 033ca00f. No new Swift test run.

Run this read-only discovery check in the Mac session before installation. Only the count is displayed. A successful count still requires confirming device model, pairing and installed build locally.

```bash
(
  set -eo pipefail
  test "$(uname -s)" = Darwin || exit 1
  xcodebuild -version
  xcrun devicectl list devices --json-output - --quiet |
    python3 -c 'import json,sys; print("Devices listed:", len(json.load(sys.stdin)["result"]["devices"]))'
)
```

## Core Data investigation

The hosted job emitted ten instances of `CoreData: error: Failed to create NSXPCConnection`, five `CoreData: XPC: sendMessage: failed #0` through `#4` attempts and `CoreData: XPC: Unable to sendMessage: to server`. The xctest timestamps span 13:29:59.906–13:30:09.099. This starts before the first suite finishes and overlaps the queue stress test. Buffered output cannot identify a causal test. [Earlier job](https://github.com/krtvysinghhhh/Hawk/actions/runs/47403087197/job/145286635534) also logged ten connection failures with 54 passing tests.

No direct CoreData imports, NSPersistent references or SwiftData use found in tracked Swift. ConnectedLibraries.swift lines 166–179 persist snapshots by atomic file write. Session round-trip and corruption rejection passed. No crash, failed save, migration failure, corruption or thread violation identified in the reviewed output. Host/framework noise is plausible, origin unproven. Repeat isolated suites under Xcode with Console process attribution and compare actual device saves after termination before closing. No source fix justified by these messages.

---

# HAWK 1.5 verification status

## Build 10 Connected Libraries candidate

Deterministic Connected Libraries tests were added for multi-page publication, rollback after partial failure, duplicate/order retention, idempotency, account isolation, scoped disconnect cleanup, late-response rejection, non-authoritative/cursor-loop rejection, unavailable-entry persistence, valid YouTube likes parameters, typed HTTP/offline failures and recommendation diversity/hiding. Exact compiled totals remain pending candidate CI.

Physical-device, simulator, live OAuth, upstream mutation, background scheduling, accessibility and performance checks are not claimed in this implementation environment.

## Build 9 change verification

Source inspection confirmed that malformed HTTP-200 provider payloads were returned as empty arrays by both search parsers. This suppressed parsing failures and made them indistinguishable from valid no-result responses. Build 9 changes the parsers to throw typed decode failures and presents classified provider errors without logging payloads, credentials or tokens.

Four deterministic source-search tests were added: valid-empty versus malformed provider payloads, typed failure classification/priority, partial-result preservation with total failure, and stale-result rejection. The existing network cancellation regression remains active. The complete **43/43** suite passed on hosted macOS CI [run 46](https://github.com/krtvysinghhhh/Hawk/actions/runs/47311959075), followed by XcodeGen, generic arm64 iOS Release compilation, IPA packaging and artifact upload.

| Build 9 XCTest target | Passed |
| --- | ---: |
| HawkCoreTests | 6 |
| HawkSecurityTests | 3 |
| HawkNetworkingTests | 6 |
| HawkSourcesTests | 13 |
| HawkPlaybackTests | 10 |
| HawkLyricsTests | 2 |
| HawkStatsTests | 3 |
| **Total** | **43** |

## Build 8 baseline

The Build 8 suite contains 39 deterministic XCTest cases across seven targets. GitHub Actions run [#40](https://github.com/krtvysinghhhh/Hawk/actions/runs/47270573423) is the authoritative automated execution record.

| Gate | Result |
| --- | --- |
| Source diff and whitespace validation | Automated test passed |
| Swift package tests | Automated test passed — 39/39, macOS CI |
| XcodeGen project generation | Automated test passed — macOS CI |
| Unsigned arm64 iOS Release compilation | Automated test passed — macOS CI |
| IPA packaging and checksum | Automated test passed — artifact `15810488524` |
| Simulator UI | Not tested |
| Signed archive | Blocked — no Apple signing identity |
| CarPlay | Not tested — no authorized target available |

## Physical iPhone 12 validation — 4 December 2026

Tested through iPhone Mirroring against installed HAWK 1.5.0 (8). The exact IPA is unsigned (`com.hawk.music`, arm64, minimum iOS 17.0) with SHA-256 `32d9cd5d750a7d7c6e747068b01d05ea9d48f1afbba7379e41e935f43fa42f1b`.

| Check | Classification | Evidence / limitation |
| --- | --- | --- |
| Mirroring connection and installed app access | Physical device passed | HAWK located with Spotlight and launched on the mirrored iPhone |
| Fresh relaunch | Physical device passed | App reached Home after force termination; no crash |
| Upgrade/data preservation | Physical device passed | Existing favorite, history, personalized shelves and queue remained present |
| Home and personalized shelves | Physical device passed | Featured Track, Jump Back In and Albums For You rendered |
| Explore and genre detail | Physical device passed | Pop Hits loaded a populated remote track list |
| Local search | Physical device passed | `Wake up` returned the saved local track under All |
| Provider-only search | Blocked | `Believer` returned no results for both provider filters; error details were not surfaced, so provider/configuration failure could not be distinguished from a source defect |
| Library main rows | Physical device passed | Center-of-row tap on Playlists navigated, confirming full-row touch target |
| Playlist import entry points | Physical device passed | URL and .m3u/.json file controls rendered |
| Playlist parsing, preview, export and ordering | Not tested | No disposable import fixture was available on the device |
| Local audio import | Not tested | No disposable local audio fixture was available |
| Downloads: progress/pause/resume/retry/cancel/remove | Not tested | No disposable download was initiated |
| Now Playing at default text size | Physical device passed | Artwork, metadata, seek bar, transport, shuffle/repeat, lyrics, route and queue controls fit without scrolling |
| Play and pause | Physical device passed | Playback advanced from restored 0:51 to 0:58; pause stopped advancement |
| Previous/next | Physical device passed | Next advanced from Wake Up to Wake Up Sid!; Previous correctly restarted when over three seconds and returned to the preceding queue entry when invoked under three seconds |
| Shuffle and repeat | Physical device passed | Both toggled active and remained active after force termination/relaunch |
| Seek | Physical device passed | Dragging the seek thumb moved Wake Up from 0:58 to the 2:46 endpoint and updated the displayed position |
| Lyrics | Physical device passed | Timed lyrics view rendered for Wake Up |
| Queue and large-queue scrolling | Physical device passed | Populated queue scrolled through more than ten entries without crash |
| Playback restoration after force termination | Physical device passed | Track restored paused at 0:58 without autoplay |
| Queue position, shuffle and repeat restoration | Physical device passed | Position and modes restored; visible queue remained populated |
| Background playback | Blocked | App entered background, but audible continuity could not be proven through Mirroring |
| Lock-screen / Control Center commands | Blocked | Control Center gesture was not exposed reliably through Mirroring |
| Google OAuth state | Physical device passed | Settings displayed Google / YouTube Music as Connected |
| Live OAuth sign-in and synchronization | Not tested | Existing account state was preserved; reauthentication was intentionally not triggered |
| Rapid controls | Physical device passed | Pause/shuffle/repeat sequence produced no crash or hang |
| Airplane mode | Not tested | Network/system setting changes were not performed |
| HAWK light/dark appearance | Physical device passed | Light appearance rendered correctly and the original System appearance was restored |
| Dynamic Type, VoiceOver and reduced motion | Not tested | These require temporary system accessibility-setting changes |
| Interruption and route removal | Not tested | No safe call, headphone or Bluetooth fixture was available |
| Network loss and recovery | Not tested | No safe network-toggle fixture was used |
| 30-minute playback | Not tested | Session was interrupted by physical iPhone use before the endurance window |
| Device memory, CPU and Instruments | Blocked | CoreDevice failed to initialize and terminal-phone was not installed/discoverable |
| Device model and iOS build from tooling | Blocked | `devicectl` timed out; Settings/About capture was interrupted by physical phone use |

No reproducible source defect was confirmed in this pass, so no application source was modified and no regression-test or fix commit was created.

## Automated test counts

| Target | Passed |
| --- | ---: |
| HawkCoreTests | 6 |
| HawkSecurityTests | 3 |
| HawkNetworkingTests | 6 |
| HawkSourcesTests | 9 |
| HawkPlaybackTests | 10 |
| HawkLyricsTests | 2 |
| HawkStatsTests | 3 |
| **Total** | **39** |

The local Mac checkout at the start of this pass was stale at `8abf1bc1b068884c23711c8b55958b55aec23278` and contained a pre-existing uncommitted Xcode project change. The Build 8 release commit on GitHub is `dfbfb9e582345c46e5f071732b6560cb1563a128`; the user-owned local change was not overwritten.
