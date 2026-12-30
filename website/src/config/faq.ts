export interface FAQItem {
  question: string;
  answer: string;
}

export const FAQ_ITEMS: FAQItem[] = [
  {
    question: 'What is NearBind?',
    answer:
      'NearBind connects Android, Windows, macOS, and iOS over local Wi-Fi to share clipboard text, photos, PDFs, and files without relying on cloud storage.',
  },
  {
    question: 'Which platforms are supported?',
    answer:
      'NearBind runs natively on macOS (macOS 14.0+, SwiftUI & AppKit), Windows (Windows 10/11), Android (Android 8.0+ APK), and iOS (iOS 16.0+ SwiftUI preview IPA). Direct installers are available right in the Download Center below.',
  },
  {
    question: 'Do devices need to be on the same Wi-Fi network?',
    answer:
      'Yes. NearBind uses local Wi-Fi discovery and direct LAN connections so devices transfer data straight across your local network without routing through external cloud storage.',
  },
  {
    question: 'Can I share images and PDFs?',
    answer:
      'Yes. All four apps support transferring photos, screenshots, PDFs, and multi-file batches directly over Wi-Fi—including drag-and-drop on desktop and system Share / Photos / Files pickers on mobile.',
  },
  {
    question: 'Can I share text between Android and Windows?',
    answer:
      'Yes. Copy text on Windows and it syncs automatically to paired Android phones, or share text from any Android app using the system Share menu, Paste button, or Quick Settings tile.',
  },
  {
    question: 'Does NearBind require a cloud account?',
    answer:
      'No. NearBind has zero user accounts, subscriptions, or cloud sync servers. Pick one device as your local group admin, invite nearby devices on Wi-Fi, verify the matching 6-digit pairing code, and start syncing.',
  },
  {
    question: 'Does NearBind work without an internet connection?',
    answer:
      'Yes. As long as your devices are connected to the same Wi-Fi router or personal hotspot, local discovery, manual IP pairing, clipboard exchange, and file transfers work offline.',
  },
  {
    question: 'How do I install NearBind on Android?',
    answer:
      'Click Download APK in the Download Center to save NearBind.apk, open it on your Android phone (Android 8.0 or later), and allow installation from your browser or Files app if prompted.',
  },
  {
    question: 'How do I install NearBind on Windows and macOS?',
    answer:
      'On Windows, download and run NearBind-Setup-1.0.0.exe. On macOS, open NearBind-macOS-1.0.0.dmg (or .pkg / .zip), drag NearBind.app into Applications, and grant Local Network access on launch.',
  },
  {
    question: 'How can I install NearBind on my iPhone?',
    answer:
      'Download NearBind-iOS-1.0.0.ipa from the Download Center and sideload it onto your iPhone (iOS 16.0+) using AltStore, SideStore, or Sideloadly (which applies your Apple ID signing certificate). Direct one-tap Safari installs require App Store or TestFlight distribution.',
  },
  {
    question: 'Is NearBind free to use?',
    answer:
      'Yes. NearBind installs and runs cleanly on your own devices with no cloud subscription, account wall, or file-size quota.',
  },
  {
    question: 'How are paired devices verified before sharing?',
    answer:
      'Pairing uses P-256 ECDH key exchange with a visual 6-digit verification code confirmed by you on both devices. Subsequent sync, file, media, and remote-control requests require HMAC-SHA256 signed headers with nonce replay protection.',
  },
];
