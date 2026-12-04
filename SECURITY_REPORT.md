# HAWK 1.5 Security and Privacy Report

## Controls reviewed

- OAuth uses PKCE and state validation; credentials remain in Keychain and are not exported in playlists.
- App Transport Security disallows arbitrary loads.
- Remote playlist fetches reject unsafe schemes, credentials, private/reserved addresses, DNS rebinding and unsafe redirects; payloads are capped at 5 MB.
- Imported playlists and audio are copied into managed storage with staging files and generated filenames.
- Downloads validate response status, MIME type, maximum size and AVFoundation playability before atomic promotion.
- Playback and playlist persistence use versioned Codable envelopes and atomic writes; corrupt state is ignored or recovered without resetting unrelated user data.
- Listening history stays on device and can be cleared in Settings. No analytics or tracking service was added.

No credentials, signing identities or private user data are present in the changeset. Dependency risk is limited because the application uses Apple SDKs and has no third-party Swift package dependency. Live OAuth and external-provider behaviour still require on-device verification.
