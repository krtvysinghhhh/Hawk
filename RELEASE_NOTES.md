# HAWK 1.5.1 — Search Diagnostics

Build 9 fixes a confirmed search-diagnostics defect: malformed provider responses could previously appear identical to a legitimate empty search. Provider failures are now classified as offline, timeout, authentication, server, parsing or unavailable, while successful local or remote results remain visible.

HAWK 1.5 makes the offline library dependable as the centre of the app. A relaunch restores the selected track, position, queue context, shuffle and repeat without starting audio unexpectedly. Search publishes imported, downloaded and saved tracks immediately, then merges cancellable provider responses.

Physical iPhone 12 validation on 4 December 2026 confirmed launch/relaunch, preserved user data, personalized Home shelves, Explore loading, local search, full-row Library navigation, the non-scrolling Now Playing layout, transport controls, lyrics, a populated large queue and restoration of the track at 0:58 with shuffle and repeat enabled after force termination. Settings reported Google / YouTube Music as connected.

Provider-only search returned no results for a known query, but the session did not expose a diagnostic sufficient to identify a reproducible source defect. Local import fixtures, full download-state coverage, airplane mode, accessibility variants, interruptions, Bluetooth/headphone route removal, Control Center/lock-screen commands, 30-minute endurance, Instruments metrics and CarPlay remain unverified or blocked. No source change was made from this pass.

Build: **1.5.1 (9)**. The new IPA remains unsigned for SideStore signing. Final commit, CI run and SHA-256 are recorded after hosted verification.

Release-readiness verdict: **promising physical-device candidate, not fully release-verified** until the remaining hardware, network, accessibility, endurance and performance gates are completed.
