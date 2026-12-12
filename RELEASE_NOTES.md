# HAWK 1.6.0 Build 10 — Connected Libraries

Build 10 introduces a fresh Connected Libraries design. YouTube likes and accessible owned playlists can refresh after connection, on demand, when stale in the foreground, and opportunistically through iOS background refresh. Provider collections are read-only and remain separate from HAWK-owned playlists, favourites, history, downloads and playback state.

The shared engine stages complete paginated responses before atomic publication, preserves order, duplicate occurrences and unavailable entries, coalesces refreshes, isolates accounts, retains the last good snapshot on failure, and rejects late writes after disconnect. YouTube generated mixes are explicitly unsupported by the official API. Spotify account sync remains release-disabled until its use case and quota access are approved.

The Home screen gains on-device HAWK Recommendations using eligible local listening/library signals, artist diversity and persistent hide feedback.

[Validation](TEST_REPORT.md) covers 56 passing hosted tests and the verified unsigned IPA. Physical validation is blocked. At 1,000 raw likes the whole refresh is withheld, including playlists. An initial import may remain empty. No official release approved.
