# NearBind issue fixes — 3.0.10

Base: `phase-3` at `4d84243`. These fixes target `phase-3` only; the proposed UI redesign is excluded. Windows and Android packages were built, with APK signature verification. No unit, device, UI or end-to-end tests or installations were performed for this batch. The source changes are being committed for the explicitly requested `phase-3` push.

## Issue scope and implementation

| Order | Issue | Local implementation | Platforms affected |
|---|---|---|---|
| 1 | #28 — admin remains locked after members leave | Preserve best-effort revocation of offline members; clear pending invitations and provisional state; prevent invitation creation during removal and reject a confirmation that resumes after removal. Persist an empty, unpaired group at completion. | Windows, Android, macOS and iOS through the shared Swift pairing manager. |
| 2 | #27 — unvalidated upload filename | Keep streaming into generated temporary files; enforce a single filename, a UTF-8 byte limit and canonical destination containment; preserve collision-safe creation. Remove remote filenames from iOS screenshot staging paths. | Android and iOS. Windows and macOS already have dedicated receiver filename validation. |
| 3 | #12 — repeated clipboard content is suppressed | Remove the global throttle that also discarded different text. Debounce matching content for 1.5 seconds only when recipients/endpoints match; keep the short receive-echo filter for automatic sending; allow explicit sends and retries after send failure. | Android. Other clients retain their existing clipboard handling. |
| 4 | #7 — Kotlin Desktop always identifies as Windows | Source inspection confirmed this is already fixed: the ping response uses `os.name` to report Windows, macOS, Linux or unknown. No additional changes were needed to this legacy client. | Kotlin Desktop, existing fix preserved. |
| 5 | #3 — screenshot auto-accept after restart | Store approval against the authenticated paired device ID rather than its display name. Android confirms the preferences write on an IO dispatcher. Propagate the sender identity through Apple screenshot models and approval code. | Android, macOS and iOS. Windows already automatically saves screenshots from authenticated paired devices. |
| 6 | #2 — duplicate/stale screenshot prompts | Add persistent approval receipts and a bounded history of 100 completed content hashes, derived from received bytes. Give each notification and PendingIntent a unique identity. Dialog and notification actions consume the same receipt once. Expire unresolved prompts after 15 minutes; recover interrupted receipts and remove legacy prompts. Failed saves are released rather than permanently recorded as successful. | Android, where the reported restart/prompt issue occurs. |

Screenshot saves now reuse `DownloadPublisher`: Android 10+ publishes to `Download/NearBind` through MediaStore. The app also retains its app-specific copy and history URI. Older supported Android releases retain an app-specific copy accessible through the app; public Downloads publishing on Android 8–9 remains unsupported by the existing publisher.

## Compatibility notes

- Android identity remains `app.nearbind.phase1`; the release is `3.0.10`, version code `17`, signed with the existing upload key.
- Windows release/package identity is `3.0.10`; the Store MSIX version is `3.0.10.0`.
- Existing screenshot preferences keyed only by a display name intentionally require one new approval on Android, macOS and iOS. Later device renames retain consent because identity is stable. Unpaired devices cannot inherit that consent.
- New screenshot receipts remain pending for up to 15 minutes. Expired, missing-file or interrupted-saving receipts do not reopen a stale approval dialog. A sender can resend a failed receipt as a new transfer. The existing transport-level transfer ID cache remains separate from screenshot receipt state.
- On an upgrade, the previous bounded screenshot hash history is retained as completed history; legacy prompts are retired.
- Apple source changes require native compilation on a Mac. No macOS or iOS binary from this batch has been compiled or tested on this Windows PC.

## Builds and handoff

The batch output folder is `artifacts/issue-fixes-3.0.10/`.

- `Nearbind-Setup-3.0.10.exe`: Windows installer for later manual testing.
- `NearBind.exe`: packaged Windows executable. Prefer the installer or the complete portable ZIP so companion scripts and web assets are present.
- `Nearbind-Portable-3.0.10.zip`: Windows executable, companion PowerShell scripts, icon and web assets.
- `Nearbind-Phase3-Store-x64.msix`: Store upload package, unsigned locally. This is not a self-signed sideload installer; use the EXE installer for local testing.
- `Nearbind-Phase3-3.0.10.apk`: signed Android release APK for device installation.
- `Nearbind-Phase3-3.0.10.aab`: signed Android bundle for Play Console, not for direct installation.
- `Nearbind-Apple-Source-3.0.10.zip`: current macOS, iOS, shared code, browser extension and native build script. This is a source kit, not an Apple installer.
- `SOURCE-CHANGES.patch`: tracked and newly added source changes relative to the base commit, for review or backup.
- `SHA256.json`: checksums for the handoff files.

Build again on this Windows checkout without running tests:

```powershell
.\Build-Phase3.ps1 -SkipTests -OutputDirectory "$PWD\artifacts\issue-fixes-3.0.10"
```

The build performs compilation, packaging and APK signature verification. Required Android release packaging analysis may run as part of Gradle's standard release tasks; no unit, instrumentation, UI or end-to-end test tasks are requested.

On a Mac, unzip the Apple source kit and run:

```bash
bash scripts/build-apple.sh
```

That script builds macOS APP/ZIP/DMG/PKG files and an iOS simulator build without running tests. An installable iOS IPA additionally requires a real Apple developer team and an export-options plist:

```bash
export APPLE_TEAM_ID='YOUR_TEAM_ID'
export APPLE_EXPORT_OPTIONS='/absolute/path/to/ExportOptions.plist'
bash scripts/build-apple.sh
```

The native Apple projects retain their current version settings; adjust those to the next Apple distribution version before uploading to Apple services. macOS packaging currently produces the existing Apple Silicon-targeted distribution and local ad-hoc signing, not a notarized App Store release.

## Manual checks for the owner — not run

- [ ] #28: Pair a member, disconnect it, relinquish admin, restart the admin and confirm it stays unpaired. Repeat with an outstanding invitation; an old confirmation must not add a member back.
- [ ] #27: Receive a normal file and a Unicode filename; confirm safe names save normally. Exercise invalid/path-like names in a controlled environment and confirm no file is created outside the receiving directory.
- [ ] #12: Copy two different strings quickly; both should send. Repeat the same text after 1.5 seconds. Explicitly send recently received text. Retry after a failed transfer and after changing the recipient.
- [ ] #7: When building the legacy Kotlin client on each OS, inspect `/api/ping` and confirm the reported platform matches the host.
- [ ] #3: Accept one screenshot with Always accept enabled, restart the receiver, then receive a different screenshot from the same device. Rename that device and repeat. A different paired identity using the old display name must still request consent.
- [ ] #2: Receive the same screenshot bytes under a new filename and transfer ID; only one approval should be outstanding. Resolve it through the dialog, then try its notification action; it must not save twice. Restart with a pending prompt, and separately let one expire. Failed storage writes must not permanently suppress a newly resent transfer.
- [ ] Confirm screenshots appear in Downloads/NearBind on Android 10+ and can be opened through file history.
- [ ] Smoke-check existing pairing, clipboard and large-file transfers on the installed builds when ready.

## Platform references consulted

- [Android File canonical paths](https://developer.android.com/reference/java/io/File): destination containment and path normalization.
- [Android SharedPreferences.Editor](https://developer.android.com/reference/android/content/SharedPreferences.Editor): persistence acknowledgement and commit/apply behavior.
- [Android preferences guide](https://developer.android.com/training/data-storage/shared-preferences): keep synchronous disk writes off the UI thread.
- [Android PendingIntent](https://developer.android.com/reference/android/app/PendingIntent): extras alone do not distinguish intent identity; use explicit components and unique action/data identities.
- [Android shared media storage](https://developer.android.com/training/data-storage/shared/media): publish app-owned Downloads through MediaStore without adding broad storage permissions.
- [Android 10 privacy changes](https://developer.android.com/about/versions/10/privacy/changes): background clipboard limitations remain governed by Android.
- [Java system properties](https://docs.oracle.com/javase/tutorial/essential/environment/sysprop.html): host identification through `os.name`.
