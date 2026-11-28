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
