# Spotify setup · unavailable in Build 11

No account setup is required. Do not enter a Spotify password or paste a token into HAWK. Use local M3U/M3U8 or HAWK JSON files for independent playlists.

## Engineering prerequisites

1. Confirm written permission for this mixed-service use, recurring metadata refresh, caching and display. Verify the tier, allowed users, scopes and retention obligations separately. See [matrix](PROVIDER_CAPABILITIES.md).
2. Only after approval, configure a dedicated public client ID and exact native callback. Use a separate test registration with the callback scheme registered in the app. Do not change the existing Google callback or Apple signing. Never embed a client secret.
3. Run the synthetic regression suite with swift test --filter Spotify. No real credentials are required.
4. Activation requires separate review and device verification. A client ID alone cannot enable Build 11.

## Physical checklist · last

Record Mac, Xcode, device, trust, iOS and installed build privately. Verify SHA-256 before signing. Preserve the original installation and account. Verify migration, cold/warm launches, offline Library, connected collection navigation, duplicate order, link rejection, Google refresh cancellation, file imports, accessibility sizes, VoiceOver, appearances and Reduce Motion. Capture redacted Console output and performance traces.

Blocked until live authorization is cleared and implemented: consent and callback, first import, compare counts, edit approved disposable items, rename/reorder, cancellation at page boundaries, network loss/recovery, restart, foreground/background expiration, revoke, disconnect, switch and reconnect. Ask before account or data changes. Never infer audible playback from Mirroring. Use Instruments for latency, memory, CPU and energy. Only run Spotify playback endurance if separately permitted.
