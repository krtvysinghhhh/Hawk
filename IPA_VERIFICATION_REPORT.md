# HAWK 1.4.0 Build 7 verification

Checked 28 November 2026 on macOS with Xcode 27.2. The release asset is an unsigned IPA intended for signing with SideStore.

| Check | Result |
| --- | --- |
| Download identity | `HAWK.ipa`, 2,101,734 bytes. SHA-256 `169a825d9196546afa64bf2587794b9f23dc82d2c026c89e75d3e7f42e6947a5`. |
| Bundle and executable | `Payload/HAWK.app/HAWK` is an executable arm64 Mach-O for iOS with minimum version 17.0. Bundle ID `com.hawk.music`, app version 1.4.0, build 7. |
| Archive contents | ZIP integrity passed. Archive paths stayed under Payload, entries were unique, and the executable permission was set. The bundle includes compiled assets, icons, privacy manifest, license and third-party notices. |
| Source comparison | The bundled privacy manifest, notices, license and both logo PNGs matched the source bytes. The bundle metadata matched the project plist after build settings were resolved. |
| Compilation | The release payload was assembled from iOS release package objects, linked app entry points and compiled assets. Prepublication checks repeated the arm64 iOS package compilation from a clean build directory. |
| Host tests | All 36 XCTest cases passed across seven targets. [Test results](TEST_REPORT.md) |
| Static checks | Project and configuration plists parsed, shell scripts passed Bash syntax checks, and the Git diff passed whitespace checks. SwiftLint 0.65.1 default rules reported 83 errors and 436 warnings across App, Packages and Tests. Findings include complexity, naming, file size and forced tries in the legacy verification harness. |
| Local Xcode project build | Xcode package resolution failed because the sandbox denied a write to the SwiftPM manifest diagnostics cache. The repository workflow also builds the project on a GitHub-hosted Mac. |
| Signing and device testing | `codesign` confirmed the distributed app is unsigned. SideStore installation, accessibility and layout on physical devices, live OAuth, audio route recovery, peak-load performance, CarPlay, TestFlight and App Store validation remain open. |

## Verify a downloaded copy on macOS

Save the IPA and its checksum in the same directory. Run these commands before SideStore signs the app.

```sh
shasum -a 256 -c HAWK.ipa.sha256
unzip -tq HAWK.ipa
```

[SideStore installation guide](RELEASE_GUIDE.md) · [UI findings and source references](UI_AUDIT_BUILD7.md) · [Engineering remediation ledger](REMEDIATION_STATUS.md)
