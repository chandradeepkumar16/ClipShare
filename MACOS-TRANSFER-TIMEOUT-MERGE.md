# macOS transfer timeout merge — local Phase 3

Source: E:\NearBind\phase3-hightransferworking\Clipshare_phase3.
Destination: E:\NearBind\phase-3-wios\Clipshare_phase3, branch phase-3.

Imported eight transfer timeout changes from the supplied folder:
- macOS upload URLSession request timeout: 120 to 1,800 seconds. Two-hour resource timeout retained.
- macOS direct file upload and disk-backed group relay request timeouts: 120 to 1,800 seconds.
- macOS data-backed relay request timeout: 30 to 1,800 seconds.
- Windows outgoing file and group upload timeouts: 120,000 to 600,000 milliseconds.
- Android upload proxy read timeout: 120,000 to 600,000 milliseconds.
- Android streaming file upload read timeout: 300,000 to 600,000 milliseconds.

The resulting macOS MacClipboardSyncEngine.swift matches the supplied file after line-ending normalization. For Windows and Android, only these transfer timeout edits were imported. Older callback, notification, UI, version and build code in the supplied folder was not copied over. Current callbacks, connection-aware notifications and bounded Tray scrolling remain.

Verification: all 33 desktop tests passed, including the 256 MiB streaming transfer test; Android release Kotlin compilation and all 5 unit tests passed. An incremental comparison against the pre-merge backup confirms only the eight timeout values changed in the three affected source files.

These changes extend transfer waits; they do not by themselves establish the cause of every Mac-to-Android failure. Mac/Xcode build and real Mac-to-Android transfer remain to be tested on a Mac. No new installers were packaged or installed for this merge. Installed 3.0.7 packages predate these timeout edits. Rebuild the relevant applications to test the updated behavior.

No commit or push performed. Remote phase-3 remains unchanged until the user approves pushing. No other branch or Phase 1/2 checkout was edited. Source backup and incremental comparison data are under .work/macos-transfer-update.
