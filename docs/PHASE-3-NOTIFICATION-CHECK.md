# Phase 3 notification check

Installed builds: Android 3.0.3 (code 11), Windows 3.0.1.

The final ordinary test notification was posted on the connected Realme phone and received by the actual Windows companion with its exact title and message. Delivery took 0.46 seconds. The Windows inbox displayed both fields, read/unread actions passed, and the native-notch activity payload retained the full body. The native notch has a new scrollable full-message panel; its short/long-message WPF layout checks passed. Real on-screen native-notch interaction was not separately completed before the owner stopped testing.

Fixes: include full notification content in notch activity; refresh active notifications when Hide notification content changes; support public MessagingStyle/InboxStyle content. Android-sensitive/OTP redaction remains intact. Source: https://developer.android.com/about/versions/15/behavior-changes-all#otp-redaction

The packaged Windows dashboard checks and 23 desktop tests passed. Three synthetic files (text, PDF and binary) were sent from Windows to the phone and matched their original SHA-256 checksums. Privacy-switch UI round-trip, Android-to-PC file return, remaining clipboard/remote-input/media checks, real calls and phone-projection approval were not completed. Broader testing stopped on the user's request. Existing user pairing and permissions were preserved; no new permissions were requested and no app-store submission was performed. Source updates target the phase-3 branch only.
