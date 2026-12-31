# Callback fix: Windows 3.0.3 / Android 3.0.6 (code 14)

Both updates are installed. The Windows installer replaced the previous program at `D:\nearbindphase3`; pairing was verified unchanged. Android Phone and Contacts permissions are granted and remote callbacks are enabled. A preview sent through the installed Windows app reached the installed Android app with HTTP 202 / `review_on_phone`. No outgoing call was made, so carrier dialing/ringing is not verified.

The Android callback page now uses the main app's dark background, rounded cards, blue controls, readable permission indicators and a remote-callback toggle. Setup and preview do not place calls. Preview hides the call action, including after scrolling to the caller section.

## What changed

Windows no longer requires entering a number before asking the phone to handle a callback. The phone can resolve an exact saved-contact name after you grant Contacts access. Multiple numbers are offered on the phone; an unknown caller can be selected using Android's contact picker. A number that Android did not provide and that is absent from Contacts cannot be reconstructed from a caller name alone.

Phone callbacks now use Android Telecom's call API with CALL_PHONE permission. The previous ACTION_DIAL code only opened the dialer. Background permission/contact setup uses an actionable phone notification, rather than treating a PendingIntent send as proof that a call started. A successful request is reported as **Call requested**, not as a connected/ringing call.

WhatsApp click-to-chat links do not themselves make voice calls. The UI now says **Open WhatsApp**, where you tap Call in WhatsApp. **Call via phone** is available separately when you want a SIM call instead. NearBind does not automate WhatsApp's private UI.

## One-time phone setup

1. Open NearBind > Notch & notifications > Manage > Set up phone callbacks.
2. Read the disclosure and select Enable callbacks or turn on Remote callbacks.
3. Allow Phone permission for calls. Contacts is optional and used locally for exact caller-name lookup; the address book is not uploaded. If Contacts is denied, choose the caller using Android's per-contact picker.
4. Keep NearBind notifications enabled so an unresolved caller/setup request can be reviewed on the phone. Turn the Remote callbacks toggle off whenever desired.
5. In the Windows Calls tab, select Call Back or Call via phone. For a known caller and enabled permission, Android Telecom receives the call request. Android may still require SIM selection; mobile-network service determines whether a call connects.

No READ_CALL_LOG or WRITE_CALL_LOG permission was added. No outbound call was made by automated tests. Caller matching, invalid/service-code rejection, ambiguity and Windows relay/preview statuses have automated coverage. Real carrier dialing/ringing still requires a user-initiated acceptance test.

## Files

- [Windows installer](artifacts/Nearbind-Setup-3.0.3.exe)
- [Signed Android APK](artifacts/Nearbind-Phase3-3.0.6.apk)
- [Play upload bundle](artifacts/Nearbind-Phase3-3.0.6.aab)
- [Build/test/deployment report](CALLBACK-FIX-REPORT.json)

Deployment status is recorded separately from build status. Phone unlock/install confirmation and Windows UAC approval are device-level steps; no device password or PIN should be shared. Existing pairing/history data is preserved during the app update. No Git push or store submission has been performed.
