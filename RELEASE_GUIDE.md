# Install HAWK with SideStore

## Get the IPA

Use an iPhone or iPad running iOS 17 or later. In Safari, download **HAWK.ipa** from the release assets and save it in Files. If you download it on a Mac, AirDrop it to Files on the device. The release also includes a SHA-256 checksum for the original download. [HAWK 1.4.0 Build 7](https://github.com/krtvysinghhhh/Hawk/releases/tag/v1.4.0-build.7)

## Prepare SideStore

If SideStore already opens and refreshes itself on this device, go straight to installation. For initial setup, follow SideStore’s instructions for your computer and iOS version. They cover installing SideStore, device pairing, Developer Mode, Apple Account sign-in and a first refresh. [Prerequisites](https://docs.sidestore.io/docs/installation/prerequisites.html) · [Official installation guide](https://docs.sidestore.io/docs/installation/install.html)

## Install or update HAWK

1. Connect the device to Wi-Fi and connect LocalDevVPN.
2. Open SideStore → **My Apps**. Tap **+** and choose **HAWK.ipa** from Files.
3. Let SideStore sign and install HAWK. For an update, use the same Apple Account and install over the existing app to preserve its local data.
4. Launch HAWK and check **Library → Settings → About HAWK → Version** for **1.4.0 (Build 7)**.
5. Check the expiry counter in SideStore → **My Apps** and refresh before it expires. Free-account provisioning normally lasts seven days. [SideStore FAQ](https://docs.sidestore.io/docs/faq.html)

## Troubleshooting

| Symptom | What to do |
| --- | --- |
| iOS shows “Untrusted Developer” | Open Settings → General → VPN & Device Management → Developer App. Select your own signing account, trust it, and follow the restart prompt if shown. |
| Developer Mode is required | Open Settings → Privacy & Security → Developer Mode, enable it, restart and confirm on the device. |
| Installation or refresh cannot reach the device | Check Wi-Fi and LocalDevVPN, then try refreshing SideStore itself. If that also fails, use the official troubleshooting guide before retrying HAWK. |
| The installer reports a missing keyring entry | Record which installer showed it and at which step. If it was during SideStore setup, complete account sign-in in that installer and verify SideStore can refresh itself. The message alone does not identify a HAWK code error. |
| HAWK still shows Build 6 | Check the downloaded filename and download source, then import the Build 7 asset again using the same SideStore account. |

[Official install and trust steps](https://docs.sidestore.io/docs/installation/install.html) · [SideStore troubleshooting](https://docs.sidestore.io/docs/troubleshooting/common-issues.html)

## Test the installation

Play a local track, open Now Playing, reach Queue and Lyrics, and tap the center of a Library row. Then try online Search and Google sync separately. When reporting a failure, include the HAWK build, iOS version, device model and exact action. Redact account details from screenshots. Apple-approved CarPlay provisioning and signed App Store distribution are separate validation steps. [Verification results](IPA_VERIFICATION_REPORT.md)
