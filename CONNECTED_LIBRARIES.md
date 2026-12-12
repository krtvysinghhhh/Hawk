# Connected Libraries capability contract

This document defines what HAWK imports through official provider APIs. Imported provider collections are read-only snapshots. HAWK-owned playlists, favourites, history, downloads and playback state remain independent.

## YouTube / YouTube Music

| Capability | Release behavior |
| --- | --- |
| OAuth | Native authorization-code flow with PKCE, state validation, `userinfo.email` and `youtube.readonly`; credentials remain in Keychain. |
| Likes | Imports videos returned by `videos.list(myRating=like)`, then retains music-classified entries. Google caps this listing at 1,000 items. |
| Playlists | Imports playlists returned by `playlists.list(mine=true)` and all accessible `playlistItems`; public, unlisted and private owned playlists are supported through OAuth. |
| Order/duplicates | Stored as independent occurrence records with provider position; duplicates and unavailable occurrences are retained by the connected-library model. |
| YouTube Music-only collections | Saved third-party albums/playlists, collaborative visibility beyond YouTube Data API results, history, Supermix, Discover Mix and other generated feeds are not exposed by the official API and are labelled unavailable. |
| Native recommendations | Not exposed. HAWK recommendations are generated on-device from eligible HAWK-native signals. |
| Refresh | On connect, manual Sync Now, foreground when six hours stale, and opportunistic `BGAppRefreshTask`; iOS decides background execution time. |
| Disconnect | Credentials and provider snapshot are purged after confirmation. HAWK-owned data is retained. |

YouTube list calls generally cost one quota unit and projects normally receive 10,000 units/day. The client uses a 100-page safety ceiling and never replaces the last good snapshot with a failed, malformed, partial or capped fetch.

## Spotify

| Capability | Release behavior |
| --- | --- |
| Account connection | **Default off** until HAWK has an approved use case and appropriate quota mode. |
| Development mode | Requires Premium for the app owner, permits up to five allowlisted users, and is unsuitable as a public production dependency. |
| Saved tracks | `GET /me/tracks` with `user-library-read` is technically available when approved. |
| Playlist discovery | `GET /me/playlists` with `playlist-read-private` returns owned/followed playlist metadata. |
| Playlist contents | Under the 2026 development-mode rules, item access is limited to playlists the user owns or collaborates on; followed playlists may expose metadata only. |
| Recommendations | New integrations do not receive Spotify Recommendations, Audio Features or Spotify editorial/algorithmic feeds. |
| Existing import | User-supplied Spotify playlist-link import remains separate and available. It is not account synchronization. |

The fixture adapter and shared sync engine cover pagination, atomic publication, account isolation, cancellation, stale-response rejection, disconnect cleanup, order and duplicate preservation without enabling unapproved production access.

## Storage and refresh guarantees

- Provider/account/collection/track/occurrence identities are separate.
- A complete authoritative staged fetch replaces one account snapshot atomically.
- Errors and cancellation preserve the last good snapshot.
- Concurrent refresh calls coalesce per account.
- Disconnect increments an account generation and cancels in-flight work so late responses cannot restore deleted data.
- No access token, refresh token, cookie or response payload is logged.
- Provider source URLs and attribution are retained; playback entitlement is evaluated separately from metadata import.

## Verification boundary

Automated fixtures can validate sync semantics without provider credentials. Live OAuth, provider approval, upstream mutations, background scheduling, physical-device accessibility, performance and network recovery require the signed candidate on an authorized iPhone and are reported separately.

### Build 10 verification notes

Google account snapshots use the authenticated Google user ID. Existing credentials lacking that ID require a successful online identity lookup on the first refresh. Legacy personal playlist copies remain untouched because their ownership cannot be inferred safely. A response reaching 1,000 raw likes is treated as ambiguous even if exactly complete. This blocks publication of the entire refresh, including playlists, until coverage can be established. The previous snapshot remains visible if available.

Pending live validation includes OAuth migration, background scheduling and expiration, account switching, provider quota and retention behavior, and the iPhone 12 upgrade. Spotify stays disabled pending independent approval.
