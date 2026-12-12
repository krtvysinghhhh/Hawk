# Build 10 IPA verification

**Automated test passed** · [Download unsigned IPA](https://github.com/krtvysinghhhh/Hawk/raw/7866d2a92b00f44786e467db6cf9816a68ea10b4/HAWK-1.6.0-build.10-unsigned.ipa)

- 2,124,699 bytes. SHA-256 `72b94dc9c01213537fd11574391c3c8c3303cec1d0f0c7ad22abbd6874c0f8bf` matches tracked checksum.
- IPA ZIP CRC and outer ZIP validation passed. Extracted IPA bytes match the standalone file.
- Info.plist confirms com.hawk.music, 1.6.0 (10), minimum iOS 17.0. Mach-O CPU 0x0100000c (arm64), no LC_CODE_SIGNATURE. Requires signing.
- [Source CI and device gates](TEST_REPORT.md). Installation blocked. No binary replacement.
