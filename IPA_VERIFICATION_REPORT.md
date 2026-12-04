# HAWK 1.5.1 Build 9 verification

Build 9 is an unsigned arm64 iOS release candidate intended for signing by SideStore. It contains the Build 8 physical-device baseline plus typed provider-search diagnostics.

| Check | Status |
| --- | --- |
| Source version | 1.5.1 (Build 9), bundle `com.hawk.music`, minimum iOS 17.0 |
| Regression suite | Automated test passed — 43/43 on macOS CI run 46 |
| Generic arm64 Release build | Automated test passed — unsigned iOS Release build |
| IPA packaging and integrity | Automated test passed; downloaded ZIP and nested IPA both passed integrity checks |
| IPA identity | `HAWK-1.5.1-build.9-unsigned.ipa`, 2,019,350 bytes |
| IPA SHA-256 | `06e0624817912dec6395331ce3a056de1afcbc00eeb28b81051dfa06f5da7336` |
| Signing | Unsigned by design; SideStore must sign on device |
| Build 9 physical-device validation | Not tested; Build 8 core validation is recorded in `TEST_REPORT.md` |

The current Linux implementation workspace cannot run Simulator, CoreDevice or Instruments. Compilation and packaging evidence comes from [GitHub Actions run 46](https://github.com/krtvysinghhhh/Hawk/actions/runs/47311959075); no Build 9 simulator, physical-device or performance result is claimed.

## Verify a downloaded copy on macOS

```sh
shasum -a 256 -c HAWK-1.5.1-build.9-unsigned.ipa.sha256
unzip -tq HAWK-1.5.1-build.9-unsigned.ipa
```

[SideStore installation guide](SIDESTORE_GUIDE.md) · [Test status](TEST_REPORT.md) · [Release notes](RELEASE_NOTES.md)
