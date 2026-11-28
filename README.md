# HAWK

HAWK is a SwiftUI music player for iPhone and iPad running iOS 17 or later. It brings local music, playlists, online search and playback into one library. Google account sync is optional.

## Install Build 7

Download **HAWK.ipa** from the **Assets** section of the 1.4.0 Build 7 release. SideStore signs this test build on your device. After installation, open **Library → Settings → About HAWK** and check for **1.4.0 (Build 7)**. [Download the IPA](https://github.com/krtvysinghhhh/Hawk/releases/download/v1.4.0-build.7/HAWK.ipa) · [SideStore setup, installation and troubleshooting](RELEASE_GUIDE.md)

## Changes in this build

- Home uses listening history and saved music to populate album and artist shelves. Search offers recent queries and genre shortcuts.
- Library rows respond across their full width. Now Playing adjusts artwork to the available height so transport controls and bottom actions share one screen.
- Playback, queue ordering, playlist persistence, downloads, account sync and imported playlist handling include fixes documented in the remediation ledger.

## Development and validation

The app entry points are in `App/`. The eight Swift modules under `Packages/` cover models and storage, networking, credentials, sources, playback, lyrics, statistics and UI. Run `swift test` for the package regression suite. Open `HAWK.xcodeproj` to build the iOS app. [Build guide](BUILD_GUIDE.md)

Build 7 passed 36 host tests and release compilation for arm64 iOS. Physical-device installation, playback under load, live OAuth, CarPlay and App Store distribution remain unverified. [IPA verification](IPA_VERIFICATION_REPORT.md) · [UI review](UI_AUDIT_BUILD7.md) · [Baseline audit](AUDIT_REPORT.md) · [Remediation and remaining checks](REMEDIATION_STATUS.md)

[Changelog](CHANGELOG.md) · [Privacy](PRIVACY.md) · [GPLv3 license](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)
