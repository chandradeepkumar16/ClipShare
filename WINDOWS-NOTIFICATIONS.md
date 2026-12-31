# Windows activity notifications — 3.0.4

Built from this workspace. Android is unchanged (3.0.6).

Windows activities now publish native notifications independently of notch visibility and active-call display. This covers clipboard sends/receives, file and screenshot activity, pairing, discovery, pings, remote-control requests and failures wherever an activity is emitted. Mirrored phone notifications keep their existing native path and do not create duplicate activity banners. Actionable consent prompts remain available outside the notch.

The native notification helper now registers a per-user Start menu shortcut and AppUserModelID and repairs the shortcut target after a move/update. Failed notification delivery is logged rather than silently ignored. Windows notification preferences, Do Not Disturb and source privacy settings remain in effect.

Verification: 29 desktop tests passed; installer and MSIX packaging succeeded. Live Windows inspection found ClipShare.Desktop notifications explicitly disabled (Enabled=0, DisabledForApplication). After opening Settings, Windows reported notifications Enabled and a fresh native test was confirmed in Notification Center (testDelivered=true). The 3.0.4 installer has been opened; the installed registry version remains 3.0.3 pending completion.

Automatic approval review blocked the scripted removal/reinstallation commands with "blocked by policy". Existing installation has not been claimed as replaced. Use the opened installer to complete the update, closing the existing app first. Uninstalling/reinstalling through Windows retains the separate user-data directory; do not select any option to remove user data.

Installer: artifacts/Nearbind-Setup-3.0.4.exe
No Git push or store upload was performed.
