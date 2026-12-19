# Build 11 security boundaries

No live Spotify transport, callback registration, credentials or connection UI. The isolated request builder uses fresh verifier/state, S256, exact callback validation and one-use consumption. Synthetic tests use an in-memory KeychainStore. The app's device vault uses AfterFirstUnlockThisDeviceOnly. No password, embedded client secret, web cookies or cross-provider playback mapping. Links are rejected before the generic playlist fetcher. File imports remain independent.

Before enabling any live access, verify account identity and granted scopes, bind a dedicated callback to the foreground session, prohibit redirects that forward credentials, review branding and expiry, and test combined cancellation, token removal, provider purge and revocation. Never include raw payloads or credentials in diagnostics. No Spotify data goes to recommendations.
