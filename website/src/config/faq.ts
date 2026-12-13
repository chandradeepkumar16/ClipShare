export interface FAQItem {
  question: string;
  answer: string;
}

export const FAQ_ITEMS: FAQItem[] = [
  {
    question: 'What is ClipShare?',
    answer:
      'ClipShare is a cross-platform local-network productivity application that synchronizes clipboard text, images, PDFs, files, media controls, and phone notifications across Android, Windows, macOS, and iOS without relying on cloud servers.',
  },
  {
    question: 'Which platforms are supported?',
    answer:
      'ClipShare runs natively on macOS (macOS 14.0+, SwiftUI & AppKit), Windows (Windows 10/11), Android (Android 8.0+ APK), and iOS (iOS 16.0+ SwiftUI preview IPA). Direct installers are available right in the Download Center below.',
  },
  {
    question: 'Do devices need to be on the same Wi-Fi network?',
    answer:
      'Yes. ClipShare uses local Wi-Fi mDNS (_clipshare._tcp.local) and direct LAN discovery so devices transfer data straight across your local network without routing through external cloud storage.',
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
    question: 'Does ClipShare require a cloud account?',
    answer:
      'No. ClipShare has zero user accounts, subscriptions, or cloud sync servers. Pick one device as your local group admin, invite nearby devices on Wi-Fi, verify the matching 6-digit pairing code, and start syncing.',
  },
  {
    question: 'Does ClipShare work without an internet connection?',
    answer:
      'Yes. As long as your devices are connected to the same Wi-Fi router or personal hotspot, local discovery, manual IP pairing, clipboard exchange, and file transfers work offline.',
  },
  {
    question: 'How do I install ClipShare on Android?',
    answer:
      'Click Download APK in the Download Center to save ClipShare.apk, open it on your Android phone (Android 8.0 or later), allow installation from your browser/Files app if prompted, and grant Notification Sync + Phone permissions when asked.',
  },
  {
    question: 'How do I install ClipShare on Windows and macOS?',
    answer:
      'On Windows, download and run ClipShare-Setup-1.0.0.exe. On macOS, open ClipShare-macOS-1.0.0.dmg (or .pkg / .zip), drag ClipShare.app into Applications, and grant Local Network access on launch.',
  },
  {
    question: 'How can I install ClipShare on my iPhone?',
    answer:
      'Download ClipShare-iOS-1.0.0.ipa from the Download Center and sideload it onto your iPhone (iOS 16.0+) using AltStore, SideStore, or Sideloadly (which applies your Apple ID signing certificate). Direct one-tap Safari installs require App Store or TestFlight distribution.',
  },
  {
    question: 'Is ClipShare free to use?',
    answer:
      'Yes. ClipShare installs and runs cleanly on your own devices with no cloud subscription, account wall, or file-size quota.',
  },
  {
    question: 'How are paired devices verified before sharing?',
    answer:
      'Pairing uses P-256 ECDH key exchange with a visual 6-digit verification code confirmed by you on both devices. Subsequent sync, file, media, and remote-control requests require HMAC-SHA256 signed headers with nonce replay protection.',
  },
];
