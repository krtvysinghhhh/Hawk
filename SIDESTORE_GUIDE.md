# Install HAWK 1.5 with SideStore

1. Open the successful **HAWK CI** run for the release commit and download `HAWK-1.5.0-build.8-unsigned` from **Artifacts**.
2. Unzip the artifact and optionally verify `HAWK-1.5.0-build.8-unsigned.ipa` against its `.sha256` file.
3. Move the IPA to Files on the iPhone. Open SideStore, enable its LocalDevVPN, tap **My Apps → +**, and select the IPA.
4. SideStore signs the unsigned app with your Apple Account. Install over the same bundle identifier to preserve Build 7 data.
5. Open **Library → Settings → About HAWK** and verify **1.5.0 (Build 8)**.

If iOS reports **Untrusted Developer**, open **Settings → General → VPN & Device Management**, select the developer profile created for your Apple Account and trust it. Enable Developer Mode under **Settings → Privacy & Security** if requested. A missing keyring entry belongs to the SideStore/installer credential setup, not to the HAWK IPA; sign into that installer again and first confirm SideStore can refresh itself.

The CI IPA is deliberately unsigned. It contains no Apple signing credentials and is not an App Store archive.
