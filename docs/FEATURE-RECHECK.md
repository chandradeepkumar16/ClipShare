# Phase 2 feature recheck — 2.0.1

The previous build could reuse any older Nearbind process on port 52520, without checking its product build. That could show an older feature set after launching a new installer. No running Nearbind process was present when inspected, so the exact installed build the owner saw could not be identified.

The rebuilt app checks build identity before reusing a running instance, shows a visible build label, and packages the matching UI inside the Windows executable. Legacy notch deep links and startup flags cannot activate notch mode. The protocol version remains separate from the product version.

| Requested features | Recheck / release status |
|---|---|
| Wi-Fi discovery, subnet scan, manual IP, names/platform/address/status | Retained implementation; registry and connection tests pass. Physical LAN discovery still requires testing. |
| Invitations, acceptance, decline, six-digit confirmation, revoke/leave/admin roles | Restored group implementation and pairing tests. Three-device relay remains a physical test requirement. |
| Direct/all-trusted sharing, group-admin routing, no cloud account | Enabled; hardware group scenarios pending. |
| Text, Android paste/send/share sheet, Windows clipboard, echo suppression/history | Retained; history and protocol tests pass. Real phone clipboard constraints require device tests. |
| PDFs/documents/arbitrary files, multi-selection, Android file share sheet | Enabled. Live Windows API checks preserve PDF, text and binary bytes. Physical Android receive/share providers pending. |
| Windows drag/drop, multiple recipients | Enabled with confirmation. UI test covers transfer/history controls; actual multi-recipient hardware delivery pending. |
| Progress, resend, clear/remove history, open/reveal, received-file deletion | Enabled; API and browser checks cover history preservation, deletion, resend failures and controls. |
| Duplicate transfer handling | Sender-scoped; completed versus in-progress handling tested. Not a cross-restart guarantee. |
| Recent photos, camera/screenshot auto-sharing | Retained with explicit opt-in. Phone tests required. |
| View Windows screen, touchpad, keyboard, orientation | Enabled; native Windows frame capture/metrics and input mapping tests pass. Actual Android gestures/layout pending. |
| Approval indicator, session expiry and immediate stop | Enabled; approval/expiry/revocation unit tests pass. Physical-device confirmation pending. |
| Android Quick Settings tile / file history | Retained and built; physical interaction pending. |
| macOS clipboard/files/folders | Reference source retained. Not built or verified on this Windows host. |
| Notch, media playback controls, notification mirroring, calls, phone projection | Deferred. UI visibility and blocked routes checked explicitly in the rebuilt packaged app. |

Android: 2.0.1, versionCode 4. Windows/MSIX: 2.0.1 / 2.0.1.0. Use only the newly named 2.0.1 installer/APK. Older outputs are archived in artifacts/previous-2.0.0. Quit the previously installed running app before launching the new version. If controls still differ, read the visible build label and GET /api/ping buildId before attributing behavior to this package.
