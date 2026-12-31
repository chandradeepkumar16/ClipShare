# Phase 3 transfer and media merge — test candidate 3.0.7

Workspace: E:\NearBind\phase-3-wios\Clipshare_phase3. Branch: phase-3. Changes are local and unpushed for review.
Source enhancements: E:\NearBind\phase3-high transfer\Clipshare_phase3 (application source, not __MACOSX metadata).

## Included

- Windows general-file sending and SHA-256 calculation stream from disk; 256 KiB reads with HTTP backpressure.
- Windows/Android/macOS general-file limits raised to the candidate's declared 10 GiB settings. Longer transfer timeouts imported.
- Android selected-file streaming, fixed-length/chunked modes and streaming group relays.
- macOS disk-backed known-length uploads, multipart parsing, file-URL validation, temporary-file storage/relay and longer upload resource timeouts.
- Windows WASAPI fallback audio sessions, broader application names and media query/retry improvements.
- macOS MediaRemote metadata/control integration, Safari/browser probing improvements, additional media-service recognition and native media focusing.

## Preserved

The existing callback contact resolution, opt-in permission setup, dark callback UI, Telecom call requests and non-dialling preview remain. Windows independent activity notifications, connection-aware mirrored-notification delivery, expiration/coalescing, offline cleanup and bounded Tray scrolling remain. Current Gradle fixes and signing identity remain. No older callback/build/UI versions were copied from the enhancement folder. iOS, website and browser extension source did not need changes for the imported enhancements. Phase 1 and Phase 2 workspaces were not edited.

## Builds and installation

- Windows installer: artifacts/Nearbind-Setup-3.0.7.exe.
- Signed Android APK: artifacts/Nearbind-Phase3-3.0.7.apk. Application ID app.nearbind.phase1, version code 15, existing upload certificate.
- Signed Play bundle: artifacts/Nearbind-Phase3-3.0.7.aab. Not uploaded.
- MSIX packaging passed; no Store submission.
- Previous Windows program was removed using its uninstaller, then 3.0.7 installed at D:\nearbindphase3 and reopened. One instance is running.
- Android updated through ADB without clearing data. Version, CALL_PHONE/READ_CONTACTS permissions and installed APK checksum verified. Installed Windows executable checksum also matches its build.

## Verification completed

- 33 desktop tests passed, including callback, connection-aware notifications and live HTTP protocol tests.
- A 256 MiB file was transferred both ways against an isolated local test peer, with received-file SHA-256 matching. The same large-transfer test passed with the packaged Windows executable. This exceeds the former 200–210 MiB limit.
- All 11 WPF notch layout cases passed, including stable transfer-history height at 12 and 100 entries.
- Windows media helper compiled/executed and returned valid media-session JSON. An SMTC session was present; this alone does not establish successful fallback/control for every player.
- 5 Android unit tests passed: 3 callback tests and 2 streaming tests, including disk staging of a generated 256 MiB input and cleanup after an interrupted input stream.
- Android release lint: 0 errors, 99 warnings.

## Pending user/device checks

The real Windows-to-phone send (both small and large payloads) was rejected by the phone. A normal authenticated API check returned HTTP 403 / Device is not paired. Windows remembers the phone, while the phone displays Pair device for this PC and remains a member of its current group. At the user's explicit request, that group was left unchanged. Real phone transfer testing must resume after the user repairs pairing. Installation and Android streaming-unit checks succeeded; actual physical PC/phone interoperability is not claimed as passed.

Apple builds cannot be compiled or exercised on this Windows host. The macOS source enhancements were imported, but need a Mac/Xcode build and device tests; MediaRemote is a private framework and its behavior is OS-dependent. Existing iOS source is unchanged.

Not yet verified: an actual 10 GiB transfer, unknown-size Android providers against macOS's buffered chunked receive path, multi-device group relays, real interruption/reconnect behavior on devices, and Safari/native/media fallback controls across supported apps. The macOS known-length body ceiling includes multipart overhead, so an exactly 10 GiB file may exceed its body ceiling. Temporary-disk availability remains a practical constraint. Streaming is not resumable transfer and does not itself increase Wi-Fi bandwidth.

No real call was placed. No Git commit/push or store upload was performed for this merge. Test records and generated payloads are under .work/high-transfer-merge; build/test logs are local and ignored by Git.
