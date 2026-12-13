# HAWK 1.6.1 Build 11 · internal validation

Internal candidate. Spotify account sync and Spotify link imports are unavailable. Existing independent file imports remain. No approval to distribute. Check [limitations](PROVIDER_CAPABILITIES.md).

## Historical record

# HAWK 1.6.0 Build 10 — Connected Libraries

Build 10 introduces a fresh Connected Libraries design. YouTube likes and accessible owned playlists can refresh after connection, on demand, when stale in the foreground, and opportunistically through iOS background refresh. Provider collections are read-only and remain separate from HAWK-owned playlists, favourites, history, downloads and playback state.

The shared engine stages complete paginated responses before atomic publication, preserves order, duplicate occurrences and unavailable entries, coalesces refreshes, isolates accounts, retains the last good snapshot on failure, and rejects late writes after disconnect. YouTube generated mixes are explicitly unsupported by the official API. Spotify account sync remains release-disabled until its use case and quota access are approved.

The Home screen gains on-device HAWK Recommendations using eligible local listening/library signals, artist diversity and persistent hide feedback.

Candidate status: automated macOS/Xcode verification, exact commit, IPA checksum and physical-device evidence must be recorded before release publication.
