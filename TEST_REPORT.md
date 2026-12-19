# HAWK 1.6.1 Build 11 · internal validation

[Hosted baseline](https://github.com/krtvysinghhhh/Hawk/actions/runs/49120993197) passed the Swift step before cancellation during subsequent build work. Check [draft PR](https://github.com/krtvysinghhhh/Hawk/pull/3) for exact candidate results. Swift fixtures exercise synthetic data only. Physical testing blocked. See [device checklist](SPOTIFY_SETUP.md).

## Historical record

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
