# HAWK 1.4.0 Build 7 UI audit

Base commit `8abf1bc1b068884c23711c8b55958b55aec23278`. Build 7 includes the local worktree on top of that commit. Line references describe that worktree.

| Priority | Finding | Build 7 change and evidence |
| --- | --- | --- |
| P1 | The old mini-player overlay assumed a fixed tab bar height. Screenshots show content beneath the navigation chrome. | Each tab reserves space through a bottom safe-area inset. See `Packages/HawkUI/Sources/HawkUI/MainTabView.swift:46`. |
| P1 | The player required a vertical scroll to reach bottom actions. | The player uses the available height, reduces artwork first, and keeps the control stack together. Lyrics retain their own scrolling and the queue remains a sheet. See `Packages/HawkUI/Sources/HawkUI/NowPlayingView.swift:55`. |
| P1 | Clear Downloads was immediately destructive. | Added a confirmation dialog and disabled the action when storage is empty. See `Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:659`. |
| P2 | Library rows had narrow tap areas and inconsistent icon colors. | Row labels cover the whole rectangle and match the title and icon foreground. See `Packages/HawkUI/Sources/HawkUI/MainTabView.swift:913`. |
| P2 | Generic content filled personalized shelves. | Jump Back In uses listening history. Album cards group tracks with album metadata from listening history, likes, and playlists, with a separately named discovery fallback. Artist cards use library signals when available. See `Packages/HawkUI/Sources/HawkUI/MainTabView.swift:215`. Album contents reflect the tracks available to HAWK for that shelf. |
| P2 | Idle Search was empty and provider errors could appear as zero results. | Added saved recent queries, genre shortcuts, cancellation-aware debounce, and partial or failed search states. See `Packages/HawkUI/Sources/HawkUI/MainTabView.swift:659` and `Packages/HawkUI/Sources/HawkUI/MainTabView.swift:726`. |
| P2 | YouTube metadata assumed the first subtitle entry was the artist and the last entry was duration. | Prefer artist navigation metadata, read album metadata and fixed duration columns, and suppress unknown durations in song rows. See `Packages/HawkSources/Sources/HawkSources/YouTubeSource.swift:218` and `Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:917`. |
| P2 | Settings implied a guaranteed streaming bitrate and gave no crossfade versus gapless guidance. | Quality now states an upper bound and Settings explains the 0-second gapless dependency. See `Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:545` and `Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:575`. |
| P3 | About displayed a blank mark in screenshots and version text could drift. | Home and About use a visible symbol. About reads the bundle version and uses a short repository label. Google Settings displays the last sync or Never. The sync manager already reports counts and errors. See `Packages/HawkUI/Sources/HawkUI/LibraryViews.swift:746` and `Packages/HawkUI/Sources/HawkUI/GoogleYouTubeMusicSettingsView.swift:51`. |

## Verification

The arm64 iOS release build, application link, asset compilation, bundled plist validation, ZIP integrity check, and 36 macOS package tests passed. The payload has bundle ID `com.hawk.music` and a minimum OS version of iOS 17.0. SHA-256 `169a825d9196546afa64bf2587794b9f23dc82d2c026c89e75d3e7f42e6947a5`.

The IPA is packaged for SideStore signing. CoreSimulator was inaccessible in this session and the device listing returned no devices. Outstanding validation includes iPhone 12 and small-screen control fit, large Dynamic Type and VoiceOver, player and tab safe-area behavior during navigation, live OAuth and catalog sync, crossfade and gapless audio, and CarPlay. No peak-load performance measurements were collected. Prioritize repeated tab and track changes on device, a large imported library, and search during network loss.
