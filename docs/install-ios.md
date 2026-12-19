# Installing AimationCamera on iPhone

No agent types an Apple ID, a password, or a code. The lead builds, signs, and installs the `.ipa`.

## First install

1. Build the unsigned `.ipa` on GitHub Actions:
   ```
   gh workflow run ios.yml --repo Riztazz/AimationCamera --ref main
   ```
2. Find the finished run id with `gh run list --repo Riztazz/AimationCamera --workflow ios.yml --branch main --limit 1` and download the artifact:
   ```
   gh run download <id> --repo Riztazz/AimationCamera --name AimationCamera-unsigned.ipa --dir <folder>
   ```
3. Plug the iPhone into the PC, open Sideloadly, pick `AimationCamera-unsigned.ipa`, sign in with your free Apple ID, and click Start.
4. Turn on Developer Mode once on the iPhone: **Settings -> Privacy & Security -> Developer Mode**. This menu appears only after a sideloaded app is installed once. Confirm and let the iPhone restart.
5. Trust the developer certificate once on the iPhone: **Settings -> General -> VPN & Device Management**, tap your Apple ID profile, and tap **Trust**.
6. Open **AImation Camera** and scan the QR code in AImation Record.

## Weekly re-sign (7-day limit)

- A free Apple ID allows about **10 installs a week**, and the signed app expires **7 days** after install.
- Settings always shows the remaining days in its footer. The Pair screen and AImation warn when 3 days or fewer remain.
- **An expired app does not open** (iOS closes it at launch or says the app is no longer available).
- To renew, repeat step 3 in Sideloadly with the current `.ipa` (or let Sideloadly auto-refresh over Wi-Fi).
- **The saved pairing survives a re-install** as long as you do not delete the app first.
