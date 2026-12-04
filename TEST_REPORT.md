# HAWK 1.5 verification status

The Build 8 suite contains 39 deterministic XCTest cases across seven targets. New coverage verifies playback-session round trips, corrupt-session rejection and offline network classification. GitHub Actions run [#40](https://github.com/krtvysinghhhh/Hawk/actions/runs/47270573423) is the authoritative macOS/Xcode execution record because the implementation workspace is Linux and has neither Swift nor Xcode installed.

| Gate | Result |
| --- | --- |
| Source diff and whitespace validation | Passed |
| Swift package tests (39) | Passed — macOS CI |
| XcodeGen project generation | Passed — macOS CI |
| Unsigned arm64 iOS Release compilation | Passed — macOS CI |
| IPA packaging, checksum and artifact upload | Passed — macOS CI; artifact `15810488524` |
| Simulator UI | Not tested |
| Signed archive | Blocked: no Apple signing identity in CI workspace |
| Physical iPhone 12 / upgrade from Build 7 | Not tested |
| Live Google OAuth | Not tested |
| Bluetooth/interruption/endurance | Not tested |
| CarPlay | Not tested |

The CI workflow ran `swift test`, regenerated the project with XcodeGen, performed an unsigned generic iOS Release build, then packaged the exact app as a SideStore-ready unsigned IPA and checksum. The downloaded 2.0 MB IPA passed its recorded SHA-256 check and `unzip -t` integrity validation.

| Build 8 XCTest target | Passed |
| --- | ---: |
| HawkCoreTests | 6 |
| HawkSecurityTests | 3 |
| HawkNetworkingTests | 6 |
| HawkSourcesTests | 9 |
| HawkPlaybackTests | 10 |
| HawkLyricsTests | 2 |
| HawkStatsTests | 3 |
| **Total** | **39** |

## Build 7 baseline

On 28 November 2026 the Swift package tests ran on macOS. All seven XCTest targets passed.

| XCTest target | Passed |
| --- | ---: |
| HawkCoreTests | 6 |
| HawkSecurityTests | 3 |
| HawkNetworkingTests | 5 |
| HawkSourcesTests | 9 |
| HawkPlaybackTests | 8 |
| HawkLyricsTests | 2 |
| HawkStatsTests | 3 |
| **Total** | **36** |

Run `swift test` from the repository root. The tests include repeated queue entries, 10,000-entry queue mutation, playlist write rollback, malformed duration handling, OAuth redirect identity, HTTP failure handling, audio filtering and listening statistics. The host suite uses fixtures and isolated state. Live provider behavior, device UI, signing, CarPlay and sustained performance require separate checks. [IPA verification](IPA_VERIFICATION_REPORT.md) · [Outstanding validation by subsystem](REMEDIATION_STATUS.md)
