# Updated NearBind Windows and Android builds

Built from this supplied project: `E:\NearBind\phase-3-wios\Clipshare_phase3`.

| File | Purpose |
| --- | --- |
| [Nearbind-Setup-3.0.2.exe](artifacts/Nearbind-Setup-3.0.2.exe) | Updated Windows x64 installer |
| [Nearbind-Phase3-3.0.4.apk](artifacts/Nearbind-Phase3-3.0.4.apk) | Signed Android APK, version code 12 |
| [Nearbind-Phase3-3.0.4.aab](artifacts/Nearbind-Phase3-3.0.4.aab) | Signed Google Play bundle; not uploaded |

Windows 3.0.2 is running from the updated files at `D:\nearbindphase3`; pairing and trusted devices were preserved. The administrator installer was built; the existing app files were updated directly without running its installer wizard.

Android 3.0.4 was installed successfully onto the connected Realme device using `adb install -r`. Its signing certificate matches the previously installed app. Launch, running process, local sharing-service response and preserved device identity passed. Existing app data and the permanent application ID `app.nearbind.phase1` are retained. Supported minimum Android API remains 26; target API is 36.

Verification: 24 desktop tests passed, seven notch layout scenarios passed, Windows dashboard JavaScript syntax passed, Android release APK/AAB build and lint passed (0 errors, 99 warnings). These are build and startup checks, not a new end-to-end certification of every feature or a Google Play Protect / store approval.

The supplied call-history, callback and other source changes were used. iOS/macOS source files were preserved unchanged; those installers were not requested or built on this Windows host. Phase 1, Phase 2 and the previous Phase 3 checkout were not edited. No Git push or store submission was performed.

For a repeatable build, run `./Build-Phase3.ps1 -AndroidOnly` for Android or `./Build-Phase3.ps1 -SkipAndroid` for Windows/MSIX. The build reads the existing protected upload key locally without copying it into this project. The imported Kotlin Gradle root was selected explicitly, and its clean-task syntax was corrected. Keep signing material private.

See [BUILD-UPDATED.json](BUILD-UPDATED.json) for artifact hashes and detailed results. Older reports elsewhere in this imported project describe earlier builds and remain historical.
