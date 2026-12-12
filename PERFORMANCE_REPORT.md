# Build 10 · 2026-12-12

**Blocked** for all iPhone measurements. Zero samples for cold/warm launch, first and incremental sync, local search, peak/steady memory, idle/play/search/sync CPU, energy, large-library responsiveness and 30-minute endurance. Record device OS, thermal state, network, workload size, intervals and repetitions with Instruments. Report timing in ms or s, memory in MiB, CPU in percent and energy using the recorded instrument scale.

Hosted XCTest reported 10.999 s for 56 tests, including 10.605 s for testQueueMutationInvariantsUnderLoad. This is host test duration only. [Evidence](TEST_REPORT.md)

---

# HAWK 1.5 Performance Report

## Build 10 design impact

- Provider pages are staged in memory and written once per complete authoritative account snapshot.
- Concurrent refreshes coalesce per account; stale writes are rejected after account changes.
- Foreground auto-sync is freshness-gated at six hours; iOS background refresh is opportunistic.
- HAWK recommendation ranking is on-device and bounded to the current local signal set.

Initial/import refresh time, request count, memory, CPU, launch/search latency and responsiveness while syncing remain **not tested** until the checksum-verified candidate runs on the physical iPhone 12 with valid Instruments access.

## Build 9 impact

Typed provider-error classification is constant-time and does not retain response bodies. Malformed payloads now fail immediately after bounded network collection instead of silently entering the empty-result UI. No new device timing, memory, CPU, energy or endurance measurement is claimed from the Linux implementation workspace.

## Implemented controls

- Playback UI sampling changes from 5 Hz while playing to 1 Hz while idle/paused.
- Playback snapshots are rate-limited and written at lifecycle boundaries using atomic replacement.
- Home publishes local history and saved albums before concurrent network requests and rejects superseded responses.
- Library aggregation is revision-cached; local metadata and embedded artwork use disk caches.
- Search publishes local results before its provider debounce and cancels stale work.
- Network bodies, downloads, playlist imports and metadata caches have explicit size bounds.

## Physical iPhone 12 observations — 4 December 2026

| Measurement | Result |
| --- | --- |
| Launch completion | Observed passed, exact duration not measured |
| Force-termination relaunch | Observed passed, exact duration not measured |
| Local search | Result rendered successfully; exact latency not measured |
| Large queue scrolling | Smooth in the observed queue; no crash or visible stall |
| Rapid control sequence | No crash or visible hang |
| Memory and CPU | Blocked — CoreDevice initialization timed out and terminal-phone was unavailable |
| Instruments trace | Blocked — device service unavailable |
| 30-minute endurance | Not tested — Mirroring session was interrupted by physical iPhone use |

The release targets remain: cold launch <2 s, warm launch <500 ms, 10,000-track local search <150 ms, local playback <300 ms and offline Home <500 ms on iPhone 12. This pass does not claim numeric compliance because no valid device timing or Instruments trace was captured.
