# HAWK 1.6.0 · Build 10 · Connected Libraries

**Unsigned device candidate** for arm64 iPhones running iOS 17.0 or newer. Bundle ID `com.hawk.music`. This branch hosts the downloads. Development continues in [PR #2](https://github.com/krtvysinghhhh/Hawk/pull/2).

[Download ZIP with checksum](https://github.com/krtvysinghhhh/Hawk/raw/candidate-build-10/HAWK-Build10.zip) · [Download IPA](https://github.com/krtvysinghhhh/Hawk/raw/candidate-build-10/HAWK-1.6.0-build.10-unsigned.ipa) · [SHA-256](https://github.com/krtvysinghhhh/Hawk/raw/candidate-build-10/HAWK-1.6.0-build.10-unsigned.ipa.sha256)

| File | Bytes | SHA-256 |
|---|---:|---|
| IPA | 2,124,699 | `72b94dc9c01213537fd11574391c3c8c3303cec1d0f0c7ad22abbd6874c0f8bf` |
| ZIP | 2,106,473 | `7d5e17183a5de77d94d6f0f7897c073c6ff422e8d52a3c993256c21c222741a8` |

## Install with SideStore

1. Download the ZIP to Downloads and extract it once. Keep the IPA intact. In Terminal, open the extracted folder and run `shasum -a 256 -c HAWK-1.6.0-build.10-unsigned.ipa.sha256`. Proceed only if it reports OK.
2. Transfer the IPA to Files on the iPhone. In your configured SideStore installation, open My Apps → + and select the IPA. SideStore must sign it before installation.
3. For an upgrade, keep the same signing account and app identity. Back up important playlists first. Stop if prompted to delete the existing installation. In-place migration still needs device validation.
4. Check Library → Settings → About HAWK for 1.6.0 (Build 10). See the [setup guide](SIDESTORE_GUIDE.md).

## Changes and limits

Google imports now stage provider snapshots separately from personal favourites and playlists. Account filtering uses Google IDs. Malformed and looping pagination fail closed. At 1,000 raw likes the entire refresh is withheld to protect the previous snapshot. A first import can therefore remain empty. Legacy personal copies remain untouched.

Automatic refresh targets six-hour staleness and depends on iOS scheduling. Sync Now is available in Connected Libraries. On-device recommendations have deterministic tie ordering. Spotify account sync remains disabled pending approval. [Provider coverage](CONNECTED_LIBRARIES.md)

## Evidence

[Source commit](https://github.com/krtvysinghhhh/Hawk/commit/033ca00f65b78d16b5a9485120eda92b07585a14) · [Hosted CI](https://github.com/krtvysinghhhh/Hawk/actions/runs/48979852411)

56 tests passed, including mixed-account rollback and malformed cursor coverage. XcodeGen, generic iOS Release build, packaging and artifact upload passed. CoreData XPC errors appeared in test logs despite zero test failures. IPA ZIP integrity, metadata, arm64 executable, unsigned status and SHA-256 verified separately.

Pending checks include simulator accessibility, physical iPhone 12 upgrade, live OAuth and provider sync, background refresh, offline recovery, playback endurance, Instruments and CarPlay. No device performance numbers are claimed. This candidate has not been cleared for production distribution.
