# Build 7 regression results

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
