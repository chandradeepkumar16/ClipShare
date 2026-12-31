# Windows Tray scrolling fix — 3.0.5

Recent Transfers now has the same 168-DIP maximum scrolling viewport as Alerts. The header/Open Folder action and drop zone remain outside the scrollable transfer list. History remains available by scrolling instead of increasing the notch height.

Built installer and MSIX successfully. Verified seven existing WPF layout scenarios plus transfer-history scenarios with 0, 1, 12 and 100 entries. Both 12 and 100 entries measured 247 DIPs in the test window; scrolling reached the end. Repeated all eleven scenarios against the installed notch script.

Removed the previous application using its uninstaller, installed 3.0.5 at D:\nearbindphase3, and reopened the app. Installed executable hash matches the build, API reports 3.0.5, one NearBind instance is running, and the previous pairing identity is preserved. User data was retained. Android is unchanged. Includes the earlier independent Windows activity notification changes.

Installer: artifacts/Nearbind-Setup-3.0.5.exe
No Git push or store submission performed.
