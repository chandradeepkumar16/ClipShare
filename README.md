# ClipShare - Cross-Device Wi-Fi Clipboard & Text Sharing

ClipShare allows instant discovery and sharing of clipboard text across **Android**, **Windows PC**, and other devices on the same Wi-Fi network without requiring external servers or accounts.

---

## 📁 Repository Structure
```
clip/
├── desktop/               # PC companion (Windows/macOS/Linux)
│   ├── server.js          # Auto mDNS advertiser & live clipboard watcher
│   └── package.json       # Dependencies (bonjour-service, clipboardy, express)
├── android/               # Native Android application (Kotlin + Jetpack Compose)
│   ├── app/src/main/
│   │   ├── AndroidManifest.xml
│   │   └── java/com/clipshare/app/
│   │       ├── MainActivity.kt            # Compose UI & Share-sheet handler
│   │       ├── ClipSyncService.kt         # Foreground Service keeping sync alive
│   │       ├── NetworkDiscoveryManager.kt # mDNS/NsdManager device discovery
│   │       ├── ClipboardSyncEngine.kt     # Ktor embedded server & client
│   │       └── Models.kt                  # JSON data models
│   ├── build.gradle
│   └── settings.gradle
└── protocol/
    └── SPECIFICATION.md   # Network & discovery protocol details
```

---

## 🚀 1. How to Run the PC Companion (Windows)

1. Open PowerShell or Terminal in `E:\Codes-Projects\reverse engineering\clip\desktop`
2. Start the service:
   ```powershell
   npm start
   ```
3. **What happens**:
   * It advertises your PC on Wi-Fi using mDNS (`_clipshare._tcp.local`).
   * It listens for incoming text from your phone and **automatically writes it to your PC's clipboard** (`Ctrl+V` ready).
   * It watches your PC clipboard—whenever you press `Ctrl+C` on PC, it automatically sends it to connected devices on your Wi-Fi!

---

## 📱 2. How to Build & Run the Android App

1. Open Android Studio and select **Open** -> `E:\Codes-Projects\reverse engineering\clip\android`.
2. Ensure your phone and PC are connected to the **same Wi-Fi network**.
3. Run the app on your phone.
4. **Features**:
   * Your PC appears in the **Nearby Devices** list.
   * Tap any device or tap **"Send to All"** to push clipboard text.
   * Works with the **Android Share Menu**: Select any text in Chrome, WhatsApp, or any app -> tap **Share** -> pick **ClipShare** to instantly transmit it to your PC.

---

## 📦 3. Packaging & Complete Uninstallation (Windows + macOS)

### Windows (`desktop/`)
- **Build Installer:** Run `desktop/build.bat` (builds `ClipShare.exe` via `pkg` and `ClipShare-Setup-1.0.0.exe` via NSIS `desktop/installer/clipshare.nsi`).
- **Uninstall Options:**
  1. **Windows Settings → Installed Apps** (or Control Panel → Programs and Features) → **ClipShare** → **Uninstall**.
  2. **Inside ClipShare:** **Settings → General → Uninstall ClipShare**.
  3. **Right-click the Notch overlay** → **Uninstall ClipShare...**
  4. Standalone utility in the install directory: `Uninstall.exe` or `Uninstall-ClipShare.bat` / `uninstall.ps1`.
- **What is removed:** Stops `ClipShare.exe`, `notch.ps1`, `media_control.ps1`, `toast.ps1`, `clipshare_input.ps1`, silent `wscript.exe` launchers, and ClipShare Edge app windows; removes Startup/Run registry keys, Scheduled Tasks, Windows Services, Start Menu & Desktop shortcuts, install folder, AppData/ProgramData, `.clipshare_*` dotfiles, and `%TEMP%\clipshare_*` files, followed by post-uninstall verification.

### macOS (`macosApp/`)
- **Build & Package (.app, .zip, .dmg, .pkg + Uninstall ClipShare.app):**
  ```bash
  bash macosApp/package_macos.sh
  ```
- **Uninstall Options:**
  1. **Inside ClipShare:** **Settings (⌘,) → General → Uninstall ClipShare...**
  2. Double-click **`Uninstall ClipShare.app`** (included inside `ClipShare-macOS-1.0.0.dmg`, `ClipShare-macOS-1.0.0.zip`, and `ClipShare.app/Contents/Resources/`).
  3. CLI / Automated mode: `"Uninstall ClipShare.app/Contents/MacOS/UninstallClipShare" --silent` (and `--verify-only` to audit cleanup).
- **What is removed:** Unregisters Login Items (`SMAppService` + System Events), `com.clipshare.*` LaunchAgents/LaunchDaemons (`launchctl bootout`), terminates ClipShare processes, removes LaunchServices registrations (`lsregister -u`), deletes `ClipShare.app`, removes `~/Library` Preferences (`com.clipshare.macos`), Application Support, Caches, HTTPStorages, Saved State, Logs, Containers, `.clipshare_*` dotfiles, temp staging folders, and PKG receipts (`pkgutil --forget`), then runs verification.

> **Privacy & User Data Preservation:** By default, user-received personal photos, PDFs, and documents stored in `~/Downloads` or `~/Downloads/ClipShare` (macOS) and `%USERPROFILE%\Downloads` / `%USERPROFILE%\Downloads\ClipShare` (Windows) are **preserved** during uninstall unless the user explicitly checks the option to delete the ClipShare Downloads folder.
