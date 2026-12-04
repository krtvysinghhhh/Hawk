# HAWK 1.5.1 Build 9 verification

Build 9 is an unsigned arm64 iOS release candidate intended for signing by SideStore. It contains the Build 8 physical-device baseline plus typed provider-search diagnostics.

| Check | Status |
| --- | --- |
| Source version | 1.5.1 (Build 9), bundle `com.hawk.music`, minimum iOS 17.0 |
| Regression suite | Pending exact final-commit macOS CI |
| Generic arm64 Release build | Pending exact final-commit macOS CI |
| IPA packaging and integrity | Pending exact final-commit macOS CI |
| IPA SHA-256 | Pending generated artifact |
| Signing | Unsigned by design; SideStore must sign on device |
| Build 9 physical-device validation | Not tested; Build 8 core validation is recorded in `TEST_REPORT.md` |

The current Linux implementation workspace cannot run Swift, Xcode, Simulator, CoreDevice or Instruments. No Build 9 compiler, simulator, device or performance result is claimed until the corresponding gate completes.

## Verify a downloaded copy on macOS

```sh
shasum -a 256 -c HAWK-1.5.1-build.9-unsigned.ipa.sha256
unzip -tq HAWK-1.5.1-build.9-unsigned.ipa
```

[SideStore installation guide](SIDESTORE_GUIDE.md) · [Test status](TEST_REPORT.md) · [Release notes](RELEASE_NOTES.md)
