> **Installed Windows 3.0.9:** full-app transfer progress and real cancellation. See [TRANSFER-PROGRESS-AND-CANCEL.md](TRANSFER-PROGRESS-AND-CANCEL.md). Windows update is installed; macOS changes are source-only in both requested folders. Android remains 3.0.8. No push performed.

> **Installed latest timeout build:** Windows/Android 3.0.8 (Android code 16). Both rebuilt and installed; see [TIMEOUT-RELEASE-3.0.8.json](TIMEOUT-RELEASE-3.0.8.json). Includes the latest imported transfer timeouts. Mac sender must also be rebuilt from the updated macOS source for its timeout changes. No push performed.

> **Latest local test build:** Windows/Android 3.0.7 (Android code 15). See [HIGH-TRANSFER-MERGE.md](HIGH-TRANSFER-MERGE.md) for imported features, installed packages, verification and pending phone pairing. Changes are not pushed.

> **Installed callback update:** [CALLBACK-SETUP.md](CALLBACK-SETUP.md) covers Windows 3.0.3 / Android 3.0.6 (code 14). Both are installed, callback permissions are enabled, and a Windows-to-phone preview passed without placing a call. Android's callback page now matches NearBind's dark UI. Earlier deployment notes below describe previous versions.

> **Latest imported-project build:** see [BUILD-UPDATED.md](BUILD-UPDATED.md). Windows 3.0.2 and signed Android 3.0.4 (code 12) were built from this folder and deployed. The earlier notes below are historical.

# NearBind Phase 3 test candidate

Workspace: `E:\NearBind\phase-3`. Local branch: `phase-3`, based on the latest `phase-2` commit `9a15360`. Reference: `dev` at `09546ba0`. Source updates belong to the `phase-3` branch only: https://github.com/chandradeepkumar16/ClipShare/tree/phase-3. Phase 1 and Phase 2 workspaces are unchanged by this work.

**Android update:** 3.0.3 / code 11 improves notification consent and off-state controls. The signed release APK and AAB have now been built with the existing upload key; APK signature verification passed and its certificate matches 3.0.0. Use `artifacts/Nearbind-Phase3-3.0.3.apk` for local testing and the matching `.aab` for Play upload. Earlier outputs marked unsigned are verification artifacts only. The 3.0.3 update also fixes a cold-start crash by initializing the service settings store before building its notification. See [installation warning and Play update instructions](docs/PHASE-3-PLAY-PROTECT.md). Retaining notification sync means a rebuild alone cannot guarantee removal of Google's internet-sideload warning.

## Test packages

| Platform | File in artifacts | Status |
|---|---|---|
| Windows x64 | Nearbind-Setup-3.0.1.exe | Built; packaged API/browser and native notch checks passed. |
| Microsoft Store | Nearbind-Phase3-Store-x64.msix | Built and structurally validated; unsigned for Store ingestion. Not submitted. |
| Android | Nearbind-Phase3-3.0.3.apk | Signed release, verified APK v2 signature with the same upload certificate as 3.0.0. Installed on the connected Android 16 Realme phone; startup/service checks recorded below. |
| Google Play | Nearbind-Phase3-3.0.3.aab | Signed release bundle; JAR signature verified. Not uploaded. |
| Chromium browsers | Nearbind-Media-Bridge-Chromium.zip and unpacked folder | Packaged from the existing media extension; install manually for testing. |
| Firefox | Nearbind-Media-Bridge-Firefox.zip and unpacked folder | Packaged with Firefox manifest; temporary addon testing required. |
| Website | Nearbind-Website-Preview.zip | Static production build with current Windows/APK downloads. Not published. |
| macOS and iOS | Nearbind-Apple-SOURCE-BUILD-KIT.zip | SOURCE ONLY. No DMG/PKG/IPA was built on Windows. Mac/Xcode and signing are required. |

Android keeps `app.nearbind.phase1`, version 3.0.3, versionCode 11, and the existing signing configuration. Windows retains the Store identity and publisher, MSIX 3.0.0.0. Generated packages, keys and caches are excluded from Git. The website preview and Apple source kit remain the original 3.0.0 candidate; they have not been repackaged for the Android-only update.

## Notification update and test scope

Android 3.0.3 and Windows 3.0.1 are running on the connected devices. Ordinary notifications were verified with the exact full title/body in the Windows inbox and native-notch activity; the final check took 0.46 seconds. The expanded notch now has a scrollable message card; changing Hide notification content refreshes active events immediately. Android redacted/sensitive content remains redacted. Automated desktop checks: 23 passed. The owner requested stopping broader testing; real calls, phone-projection approval and unexecuted hardware workflows remain deferred. The MSIX, website preview and Apple source kit predate this notification update.

## Included implementation

All Windows/Android Phase 1 and Phase 2 sharing, pairing, groups, file history, phone projection and remote-control code remains, including the recent fullscreen/landscape, compact history actions, auto-sharing consent and trackpad transport fixes.

Phase 3 enables the retained Windows notch, media sampling/control, browser media session bridge, notification inbox/read/clear/dismiss flows and supported call-action routes. Android restores the Notch & notifications panel, listener service, per-app exclusions, hidden-content choice, access/setup flow, dynamic foreground capsule presentation, media card and supported call settings. Notification sync remains opt-in and hides content by default. Android/OEM controls promotion of live notifications; a native Dynamic Island appearance is not guaranteed on every phone.

Windows now has a system tray menu for opening/restoring the dashboard, opening the notch, Downloads, optional launch at login and quit. Startup is off by default and changes only when the user selects it. The Settings button also exposes this preference. The duplicate top shortcut row stays removed. Notch can be enabled without restoring the older Phase 2 UI mistakes.

Native macOS/iOS sources from the broader repository are present, including discovery, clipboard/history, files/folders, groups, screen/input, macOS notch/media/menu bar and iOS ReplayKit/Live Activity sources. They have NOT been compiled or run here. Apple project metadata and build scripts were prepared, but source presence does not prove those features work or that Apple will accept a signed release. iOS notification/call behavior is constrained by iOS and is not equivalent to Android access.

## Install and test

1. Quit the existing Windows NearBind fully before installing the 3.0.1 EXE. All versions use port 52520. Installing the candidate replaces the installed app when you choose to do so; the Phase 1/2 source folders remain isolated.
2. Use the signed `artifacts/Nearbind-Phase3-3.0.3.apk`, never an unsigned verification output. Follow the linked warning/review instructions if Google blocks installation. A Google Play-installed app may use a different app-signing certificate from the local upload key; install updates through a Play testing track in that case. Preserve needed data before considering any uninstall.
3. Confirm the Phase 3 build label on Windows and Nearbind 3.0.3 on Android. Pair on the same private Wi-Fi. Regression-test text/paste, photos/screenshots, arbitrary/multiple files, drag/drop, groups/relay, resend/delete, phone projection, View desktop and trackpad.
4. Click Notch Mode in Windows. Check expand/collapse, devices, clipboard, transfer actions, media controls and restore. Check the tray menu. Leave launch at login off unless you want to test it; turn it off again afterwards if desired.
5. On Android open Notch & notifications. Enable notification sync deliberately, grant notification access, choose recipient devices/excluded apps and decide whether to hide content. Generate a harmless notification. Verify Windows receive/update/read/clear/dismiss, reconnect and excluded/private-content behavior. Turn sync off to confirm sending stops.
6. Grant phone/call permissions only if testing call actions. Check the phone's supported call/app behavior; do not assume every calling app permits answer/end operations. Capture any unsupported action as a test result.
7. For Edge/Chrome, open the extensions page, enable developer mode and Load unpacked from `artifacts/Nearbind-Media-Bridge-Chromium`. Play a browser video and test session selection/play/pause from NearBind. For Firefox use `about:debugging`, This Firefox, Load Temporary Add-on and select the Firefox folder's manifest.json. Browser/store signing and publishing are not performed here.
8. Test the website locally with `npm --prefix website run preview`. Windows/APK downloads are bundled in the preview. Apple cards stay coming soon, not fake download links.
9. On a Mac, extract the Apple source kit and run `bash scripts/build-apple.sh`. The script builds macOS packaging and an unsigned iOS simulator target. A device IPA requires your real Apple team, provisioned capabilities and an export-options plist supplied through APPLE_TEAM_ID / APPLE_EXPORT_OPTIONS. These steps still need execution on Apple hardware.

## Verification recorded on this host

- Desktop automated suite: pairing, group/registry/history, file integrity, duplicate states, remote consent/stop, notification store/order/relay, settings endpoint validation and opt-in default; live HTTP notification receive/read/clear and browser command relay.
- Packaged EXE: live APIs including native screen capture and signed phone-frame receive/stop; native notch open, repeated open and restore.
- WPF notch layout: idle, call, timeline, all-banner and restored states passed. This verifies layout, not real Android calls.
- Edge browser UI: tabs, Settings startup control, transfers/resend/deletion and no duplicate transfer rows/page errors.
- Windows media status helper returned valid JSON. Hardware playback behavior still needs the user's live media sessions.
- Android 3.0.3 assembleRelease, bundleRelease and lintRelease passed (0 errors, 66 warnings). Signed APK installed on the connected Realme RMX3851 / Android 16 using wireless ADB; two cold launches, running service, service ping and correct visible version passed. The notification/call/transfer acceptance flows still need separate testing.
- Website production build passed. Extension manifests/scripts and Apple XML/plists received structural checks; these are not substitutes for platform runtime tests.

## Remaining acceptance work

This is a test candidate, not an end-to-end certified release on every platform. Physical Android notification permissions/background behavior, real calls, hardware playback, live browser extension operation, three-device relay and full upgrade/uninstall tests remain. macOS/iOS builds, signing, physical tests and installer generation are blocked by the unavailable Mac/Xcode environment. Linux/other desktop targets remain reference source, not newly verified installers.

Local transport remains HTTP. Pairing/authentication do not establish encrypted transport. Do not change that claim in marketing or privacy documentation without corresponding implementation and verification.

## Rebuild

Run `powershell -ExecutionPolicy Bypass -File .\Build-Phase3.ps1` for Windows/Android/MSIX. It reads the existing protected signing key from Phase 1 without copying it into Git. `scripts/build-apple.sh` is the separate Mac workflow. Build packages remain local. Push source updates only to `phase-3`; app-store submission and release publishing are separate actions.
