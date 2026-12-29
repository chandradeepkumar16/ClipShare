# Nearbind Phase 2 — Send Anything and PC control

This is an isolated candidate release workspace at `E:\NearBind\phase-2`, on branch `phase-2`, based on remote `Phase1` commit `f5e1f10e55979c4468fc2cf3986b66ef0bfa4e6e`. Reference implementation: `dev` commit `09546ba0a5123572021c33d1086873d9bee8abbf`. Later local Phase 1 Android media consent, SDK, release identity and signing configuration were carried forward. Phase 1 source and existing packages were not edited.

## Implemented scope

- Local mDNS discovery, guarded subnet fallback, manual IP, device details and activity information.
- Six-digit invitation/acceptance/confirmation and persistent trust; admin/member roles, leave/revoke/relinquish, direct delivery and admin relay restored from dev.
- Text sharing, clipboard receiving/monitoring, echo suppression and history remain available. Android compose has both per-device and all-trusted text actions.
- Generic MIME types in Android share sheet and multi-file picker; PDF, document, image and binary transfers use existing bounded transfer protocols.
- Windows multi-file chooser and dashboard drag/drop; explicit confirmation for drop-to-all. Trusted devices are the eligible recipients; no cloud account required.
- Windows progress/history, open/reveal, resend, clear history, remove history and separately confirmed deletion of received files. Deleting history keeps personal files. Original sent documents are not deleted by these actions.
- Android file history, open, resend through a recipient chooser, remove history and separately confirmed received-copy deletion.
- Android 10+ generic received documents are published using MediaStore to `Downloads/NearBind` without broad storage write permission. Older Android uses the app's external Downloads storage with FileProvider open support. Received working copies remain app-owned for resend/relay.
- Sender-scoped transfer-ID deduplication on Windows; concurrent retries return pending/conflict instead of a false saved acknowledgement. Android file-transfer IDs are sender scoped, and an in-progress ordinary file upload returns conflict.
- Windows screen viewing on Android, sensor orientation, trackpad, left/right click, scrolling and keyboard. Authenticated HTTP input replaces the previous UDP preference for consistent permission feedback. Windows approval is required and expires after five minutes. Both Windows and Android provide stop controls; closing the Android controller revokes the session.
- Existing automatic camera-photo/screenshot consent and sharing remain in the Android source. Existing recent-photo preview/save/clear remains in the desktop source.

Phone-to-PC screen projection is enabled in 2.0.3, with Android capture consent and a foreground sharing notification. Notification mirroring, calls, media controls and notch minimization remain gated. macOS, iOS and other platform source is retained as reference; those platforms were not built on this Windows host. Existing macOS clipboard and folder support is not a newly verified Phase 2 release.

## Versions and identities

- Android ID: `app.nearbind.phase1` (permanent). Version name `2.0.4`, version code `7`. Increment again if code 7 has already been uploaded in your Play account.
- Android minimum SDK 26; target/compile SDK 36. Preserve the registered upload key and Play signing identity.
- Desktop version `2.0.3`; MSIX version `2.0.3.0`, x64, existing Store identity and publisher retained.
- Store MSIX is unsigned for Microsoft ingestion. The NSIS EXE is a local installer, not a Store upload.
- Signing passwords and keys stay outside Git. The build reads the existing protected key from Phase 1; it does not copy it into this repository.

## Build

Run `powershell -ExecutionPolicy Bypass -File .\Build-Phase2.ps1` from this directory. It produces the signed Android APK/AAB, Windows NSIS installer and Store MSIX in `artifacts/`. The default signing and SDK paths refer to the tools already on this machine; use `-SigningDirectory` on a different setup. Never upload the key directory.

`artifacts/SHA256.json` records artifact hashes. Generated outputs and staging are ignored by Git. Source changes are pushed only to `phase-2`; no store submission is part of this task.

## Tests and limits

The desktop suite covers pairing, remote approval expiry/revocation, history, received-file collision safety, local authentication, device registry, screen metrics and duplicate-state handling. The live HTTP test uses an isolated data directory and port 52632, checks PDF/binary/text contents, duplicate delivery, history preservation, failed resend responses, native Windows screen dimensions and JPEG capture. It can run against either source or the packaged EXE:

```powershell
node --test desktop/test-*.js
$env:NEARBIND_TEST_EXE = "$PWD\desktop\NearBind.exe"
node desktop/test-phase2-api.js
Remove-Item Env:NEARBIND_TEST_EXE
```

Android release build and lint are required by the build script. Build success does not establish physical Android behavior. No ADB phone or configured emulator was available during preparation. Physical pairing, input gestures, Android MediaStore receipt, Android share providers, group relay with three devices, orientation/layout usability and upgrade testing must be completed by the owner before Store rollout. Apple platform behavior is unverified here.

## Local test procedure

1. Keep Phase 1 backups. Close its running Windows app before opening Phase 2; both use port 52520. Do not run two copies simultaneously.
2. Install `artifacts/Nearbind-Setup-2.0.3.exe`, or test the packaged executable from the `desktop` folder with companion scripts present. This changes the installed app only when you choose to install; source Phase 1 stays isolated.
3. Install `artifacts/Nearbind-Phase2-2.0.4.apk` on a physical phone. An older debug-signed or Play-signed install may require uninstalling before a locally upload-key-signed APK can install; preserve needed data first. The release key has not changed from the locally generated Phase 1 release key.
4. Connect to the same private Wi-Fi. Check retained direct trust. For a new group choose one admin, leave any existing admin/group role on the joining device, invite it and compare the six-digit code before confirming.
5. Send text in both directions, paste on Windows, test camera-photo and screenshot sharing with consent off and on, and confirm reconnect after restart.
6. Share a PDF and a non-image file using Android's share sheet; select multiple files inside Nearbind. Test one recipient and all trusted devices. Open the received Windows files from history.
7. Drop multiple Windows files on the dashboard, confirm the recipients, and check Android Downloads/NearBind and history. Resend from each platform; test remove-history separately from delete-received-file.
8. On Android expand Screens & input, choose View desktop or Trackpad. Approve the Windows request. Check screen frames, orientation, movement, left/right click, scrolling, letters and navigation keys in an empty text editor. Stop on Windows and verify input stops. Start again; tap the Android session label to stop.
9. With a third device, test admin relay, one target versus all, offline recipients, revoke, leave and reconnect. Verify a declined or unpaired device cannot view/control the PC.
10. Record actual results and artifact hashes before any production rollout. This branch is a buildable test candidate until those device checks pass.

## Known bounds

Generic Android receive is limited to 200 MiB per file; Windows upload parser is limited to 210 MiB including its current multipart limits. Multiple files are sequential per recipient, not resumable chunk sessions. Windows dispatch currently reads a complete file into memory. History removal does not purge retained outgoing temporary copies; OS temporary-storage cleanup still applies. Duplicate caches are runtime state and are not a cross-restart guarantee. Local transport remains HTTP: do not claim encrypted transfers.

## UI refinements in 2.0.3

Trackpad is fixed landscape with a compact close control, without the request-access text overlay. File-history Resend is integrated into each card and uses only the action label. Automatic photo/screenshot sharing has a stateful toggle: enable still requires disclosure and photo permission; disable takes effect immediately. Windows duplicate quick-shortcut row is removed. Phone screen sharing is available in Screens & input and on trusted-computer cards; Windows has View phone screen. Install both updated companions.

## Trackpad repair in 2.0.3

Install both updated companions. Trackpad keeps fixed landscape, now with a dark fullscreen theme and transient system bars rather than white inset backgrounds. Windows approval is requested when opening the controller; a brief toast replaces silent permission/network failure. Direct input uses authenticated UDP again, with serialized HTTP input for relayed connections or unavailable UDP sockets. Approval is rechecked periodically, and all input jobs are canceled when the controller closes. Normal close allows a fresh approval request immediately; Windows rejection/Stop keeps its cooldown. Two-finger taps retain their right-click intent when fingers lift one at a time.

The Windows local session state now exposes input count, latest input time and transport for diagnostics; it never records the typed key or command text. The live test uses a signed harmless `move 0 0` datagram, verifies Windows accepted it after approval, and checks close/reopen requires fresh approval without a rejection cooldown. This verifies the Windows route and session lifecycle, not the actual phone gesture or screen layout. No ADB phone was available for physical Android verification.

## View desktop layout in Android 2.0.4

View desktop is fixed landscape in both the manifest and activity. It uses the same dark fullscreen theme and transient system bars as the repaired trackpad. The persistent bottom approval/disconnection label is removed and replaced by a small close button at the top right. Windows approval and session-stop behavior remain in place. This Android-only update works with the existing Windows 2.0.3 companion; no Windows reinstall is needed. Physical-phone visual verification remains pending because no ADB phone is connected.
