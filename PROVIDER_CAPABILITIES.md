# Spotify · 13 December 2026 · Build 11

[Policy III](https://developer.spotify.com/policy) restricts integration with other services' streams and content, analysis and transfers. The limited personal-data or own-playlist transfer exception does not establish permission for continuous aggregation in HAWK. No written clearance, authorized test app or approved retention period was supplied. No live data processing in this build. The table describes endpoint potential, never a grant.

| Capability | Officially supported | Scope | HAWK behavior | Limitation |
|---|---|---|---|---|
| Current profile | Yes | user-read-private for private fields | Account ID only in fixtures | No email scope |
| Saved tracks and albums | Yes | user-library-read | Stage separately | Page to completion |
| Current playlists | Yes | playlist-read-private, playlist-read-collaborative | Read inventory | Ownership, collaboration and following differ |
| Playlist items | Conditional | playlist-read-private for private | Preserve occurrences | Discovery does not guarantee access. Visibility and authorization matter even for followed lists |
| Followed artists | Yes | user-follow-read | Cursor pages | No implicit artist following |
| Recently played | Conditional | user-read-recently-played | Optional fixture only | Limited history |
| Top tracks and artists | Conditional | user-top-read | Optional fixture only | Never score or train from this data |
| Recommendations | Restricted | tier dependent | HAWK local ranking only | No assumed entitlement |
| Playback and remote control | Conditional | user-read-playback-state, user-modify-playback-state as required | No playback scopes, matching or downloads | Only approved handoff to Spotify |
| Account sync in mixed player | Unverified | none granted | Off | Requires policy clearance independently of quota |

[Access tiers](https://developer.spotify.com/business/documentation/web-api/concepts/access-tiers) and [December correction](https://developer.spotify.com/business/documentation/web-api/references/changes/december-2026) supersede older development mode guidance. Personal requires Premium owner and at most five users. Confirm allowlist in dashboard. Public integrations require registered business verification and approval. Do not assume owner-only playlist reads or editorial access.

[PKCE](https://developer.spotify.com/personal/documentation/web-api/concepts/authorization-code-pkce-flow), [redirects](https://developer.spotify.com/personal/documentation/web-api/concepts/redirect_uri), [scopes](https://developer.spotify.com/personal/documentation/web-api/concepts/scopes), [limits](https://developer.spotify.com/personal/documentation/web-api/concepts/rate-limits-personal). Honor Retry-After, stop on quota exhaustion. Use snapshot_id for playlist revisions. No assumed change feed or guaranteed iOS scheduling. Require approved attribution, unmodified artwork and links back to Spotify before display. Minimize storage, purge immediately on disconnect and stop processing within policy's five-day limit.
