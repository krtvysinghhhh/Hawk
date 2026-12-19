# Install HAWK 1.6.1 with SideStore

1. Open the successful **HAWK CI** run for the release commit and download `HAWK-1.6.1-build.11-unsigned` from **Artifacts**.
2. Unzip the artifact and verify `HAWK-1.6.1-build.11-unsigned.ipa` against its `.sha256` file.
3. Move the IPA to Files on the iPhone. Open SideStore, enable its LocalDevVPN, tap **My Apps → +**, and select the IPA.
4. SideStore signs the unsigned app with your Apple Account. Install over the same bundle identifier and signing account after backing up important data. Upgrade preservation needs device verification.
5. Open **Library → Settings → About HAWK** and verify **1.6.1 (Build 11)**.

If iOS reports **Untrusted Developer**, open **Settings → General → VPN & Device Management**, select the developer profile created for your Apple Account and trust it. Enable Developer Mode under **Settings → Privacy & Security** if requested. A missing keyring entry belongs to the SideStore/installer credential setup, not to the HAWK IPA; sign into that installer again and first confirm SideStore can refresh itself.

The CI IPA is deliberately unsigned. It contains no Apple signing credentials and is not an App Store archive.
