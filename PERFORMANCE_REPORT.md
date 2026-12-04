# HAWK 1.5 Performance Report

## Implemented controls

- Playback UI sampling changed from a fixed 20 Hz loop to 5 Hz while playing and 1 Hz while idle/paused.
- Playback snapshots are written at most once per five seconds and at lifecycle boundaries using atomic replacement.
- Home publishes local history and saved albums before concurrent network requests and rejects superseded responses.
- Library aggregation is revision-cached; local metadata and embedded artwork use disk caches.
- Search publishes local results before its 350 ms provider debounce and cancels stale work.
- Network bodies, downloads, playlist imports and metadata caches have explicit size bounds.

## Measurement status

The release targets remain: cold launch <2 s, warm launch <500 ms, 10,000-track local search <150 ms, local playback <300 ms and offline Home <500 ms on iPhone 12. No device measurements are reported from this Linux workspace. Instruments, XCTest metrics, memory-growth inspection, 60 FPS inspection and the 30-minute playback gate require macOS/Xcode and a physical iPhone 12.
