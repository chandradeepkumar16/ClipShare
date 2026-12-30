# Android 3.0.3: installation warning and Google Play update

## Diagnosis

The reported warning is **App blocked to protect your device**, referring to sensitive data / financial fraud. Google documents automatic blocking in selected markets for internet-sideloaded applications declaring notification-listener, SMS or accessibility access. NearBind Phase 3 declares a notification listener for optional phone-to-PC notification and supported call-action mirroring. The Phase 3 Android dependency list is unchanged from Phase 2; the relevant addition is our listener service in the manifest, not a new advertising SDK or third-party library.

The merged manifest contains no READ_SMS, RECEIVE_SMS or accessibility service. The listener is protected with Android's BIND_NOTIFICATION_LISTENER_SERVICE permission. Removing that service removes notification mirroring. Keeping the service means a newly built APK can still encounter Google's download-source protection, even when notification sharing is off by default. The rebuild does not establish Google approval or remove an external classification.

Google guidance: https://developers.google.com/android/play-protect/warning-dev-guidance

## Changes in 3.0.3 / versionCode 11

- Permanent application ID remains app.nearbind.phase1; existing signing configuration remains in place.
- Explicit, scrollable notification-access disclosure with Continue / Not now before requesting access or enabling sync. It describes background reading, local transfer, group relay, hidden-content defaults and how to stop sharing.
- Notification sharing requires recorded disclosure acceptance as well as the existing switch. Earlier Phase 3 installs must confirm once; recipient, exclusion and hidden-content choices remain saved.
- A bound listener no longer reads the active-notification snapshot or logs installed notification packages while sharing is off. Enabling sync refreshes active notifications after consent.
- Remote call and dismiss actions are rejected/ignored while notification sync is off. Ordinary clipboard/files, projection and desktop input remain independent of notification access.
- App header reads the installed package version rather than a hardcoded or inlined build constant.
- Service startup initializes TrustStore before building the foreground/capsule notification, fixing the cold-launch UninitializedPropertyAccessException found on the physical Android 16 phone.
- No feature-bearing permission was removed, no identity/signature was rotated, and no Play Protect bypass was added.

## Why the retained permissions exist

| Declaration | Feature / access control |
| --- | --- |
| BIND_NOTIFICATION_LISTENER_SERVICE on the listener service | Optional notification events and supported notification call actions; explicit in-app consent plus Android notification-access approval. It is a service binding permission, not a normal runtime permission prompt. |
| READ_PHONE_STATE, ANSWER_PHONE_CALLS | Optional SIM-call status / supported call control, requested from the notification settings page. No SMS or call-log permission is declared. |
| SYSTEM_ALERT_WINDOW | Optional background handoff to a calling app for a user-requested remote Answer action; separate Android overlay approval. |
| MODIFY_AUDIO_SETTINGS | Supported mute/unmute and ringer operations. |
| POST_NOTIFICATIONS, POST_PROMOTED_NOTIFICATIONS | App notifications and Android 16 live-status presentation, subject to system/OEM support. |
| READ_MEDIA_IMAGES, READ_MEDIA_VISUAL_USER_SELECTED; legacy READ_EXTERNAL_STORAGE capped at API 32 | Existing photo/screenshot selection and opt-in automatic image sharing. Review the Play photo/video-access policy for the exact distribution use case. |
| FOREGROUND_SERVICE + CONNECTED_DEVICE / MEDIA_PROJECTION | Visible ongoing connection service and user-approved phone screen capture. |
| Network/Wi-Fi permissions | Local discovery, pairing and transfers. |

This is a functional permission audit, not malware certification or a guarantee of Play policy approval. Local transport is still HTTP; do not claim end-to-end transport encryption.

## Build and signing status

The **signed** 3.0.3 release APK and AAB have now been built using the existing local protected-key workflow. APK verification passed with APK Signature Scheme v2; the signer certificate matches the previous signed 3.0.0 release. AAB JAR signature verification passed. The signed APK's manifest declares app.nearbind.phase1, versionName 3.0.3, versionCode 11, minSdk 26 and targetSdk 36. All feature permissions and the existing dependencies remain included.

Use `artifacts/Nearbind-Phase3-3.0.3.apk` for local installation and `artifacts/Nearbind-Phase3-3.0.3.aab` for Play upload. Older files containing `unsigned` in the name are verification-only and cannot be installed or submitted. “Package appears to be invalid” when installing that unsigned APK is an invalid-signature/package problem, separate from Google's sensitive-access warning.

Certificate SHA-256: `9759ca9e99f88ee719f7139ac2ea0eda2700d968e58c92767b87ca5f995b58d7`.

To reproduce the signed 3.0.3 APK and AAB locally, run the protected-key build workflow in PowerShell:

```powershell
Set-Location 'E:\NearBind\phase-3'
.\Build-Phase3.ps1 -AndroidOnly
```

This reads the existing private signing setup locally; do not share the key or password. It writes `artifacts/Nearbind-Phase3-3.0.3.apk` and `artifacts/Nearbind-Phase3-3.0.3.aab`. Windows remains 3.0.0. This command does not publish or push anything.

Verify the signed APK before installation:

```powershell
& "$env:LOCALAPPDATA\Android\Sdk\build-tools\35.0.0\apksigner.bat" verify --verbose --print-certs 'E:\NearBind\phase-3\artifacts\Nearbind-Phase3-3.0.3.apk'
```

Use the registered upload key for Google Play. A locally upload-key-signed APK may not update a Google-Play-installed app if Play App Signing uses a different app-signing certificate. Use a Play testing release for that upgrade path; an incompatible-certificate error is separate from the Play Protect warning. Do not uninstall an existing app without preserving its needed local data first.

## Google review and testing

1. Use https://play.google.com/console and select the **existing NearBind application**. Test and release > Testing > Internal testing > Create new release. Upload the signed 3.0.3 AAB, add your tester Google account, roll out the test and install through its tester opt-in link. Google testing/setup/review requirements still apply. If versionCode 11 has already been used in that console, choose a higher code and rebuild before upload.
2. For the internet-sideload warning, review Google's guidance above and request review at https://support.google.com/googleplay/android-developer/contact/protectappeals if the app is incorrectly blocked. Provide the exact warning, package name, version, signing certificate fingerprint and a stable link to the final **signed** APK. Do not change the binary after supplying its hash/link. No appeal has been submitted by the agent.
3. In Play Console update the privacy policy, Data safety answers and App content / foreground-service and photo-access declarations as applicable to the actual app behavior. Disclose notification content, call metadata, clipboard and media transfer, recipient/group relay, local retention and opt-in controls accurately. Reviewers need two paired devices to exercise these features; provide setup instructions and a short permission/notification demo. This document does not pre-fill answers that require the developer's distribution/data-handling decisions.
4. On your phone test Not now (sync stays off), Continue without granting access (no sharing), Continue + grant access + sync on (harmless test notification arrives), Hide notification content, exclusions, reconnect, and sync off (no new notification sharing or remote call control). Recheck text/paste, multiple-file transfer, automatic photos, phone projection, desktop viewing and landscape trackpad.

Play testing instructions: https://support.google.com/googleplay/android-developer/answer/9845334

## Suggested review explanation

> NearBind is a local-network companion for Android and Windows. Its optional notification-sync feature displays phone notifications on the user's paired trusted desktop and supports call actions exposed by Android or the source calling app. Notification access is requested only through a visible setup flow with a prominent disclosure and the Android permission settings. Notification sharing is off until the user explicitly consents and enables it. Content is hidden by default, apps and recipients can be selected, and the user can stop sharing at any time. Clipboard, file transfer and remote desktop input do not require notification access. Please review the reported internet-sideload Play Protect block for this legitimate companion use case.

Wireless ADB installation succeeded on the connected Realme RMX3851 running Android 16. The previous startup crash was reproduced on-device and fixed; two cold starts, the Android service ping and the displayed 3.0.3 version passed against the final signed binary, with results recorded in PHASE-3-VERIFICATION.json. A successful ADB install alone would not establish a different Play Protect verdict for browser-downloaded APKs. Only Google can determine its review/classification outcome. Phase 1 and Phase 2 workspaces and remote branches are unchanged by this Android update; Source changes target `phase-3` only. No app-store submission has been performed.
