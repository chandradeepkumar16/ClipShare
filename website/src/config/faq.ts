export interface FAQItem {
  question: string;
  answer: string;
}

export const FAQ_ITEMS: FAQItem[] = [
  {
    question: 'What is NearBind?',
    answer:
      'NearBind connects Android and Windows over local Wi-Fi so you can share clipboard text, links, screenshots, and images without relying on cloud storage.',
  },
  {
    question: 'Which platforms are supported?',
    answer:
      'Phase 1 is available for Windows 10/11 and Android 8.0 or later. macOS and iOS remain listed as coming soon.',
  },
  {
    question: 'Do devices need to be on the same Wi-Fi network?',
    answer:
      'Yes. NearBind uses local Wi-Fi discovery and direct LAN connections so devices transfer data straight across your local network without routing through external cloud storage.',
  },
  {
    question: 'Can I share screenshots and images?',
    answer:
      'Yes. Phase 1 supports screenshots from Windows and image sharing in both directions between paired Windows and Android devices.',
  },
  {
    question: 'Can I share text between Android and Windows?',
    answer:
      'Yes. Copy text on Windows and it syncs automatically to paired Android phones, or share text from any Android app using the system Share menu, Paste button, or Quick Settings tile.',
  },
  {
    question: 'Does NearBind require a cloud account?',
    answer:
      'No. NearBind has zero user accounts, subscriptions, or cloud sync servers. Pair a nearby device over Wi-Fi, verify the matching six-digit code, and start sharing directly.',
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
      'On Windows, download and run NearBind-Setup-1.0.0.exe. macOS support is coming soon.',
  },
  {
    question: 'How can I install NearBind on my iPhone?',
    answer:
      'iOS support is coming soon; the current Phase 1 download is for Android and Windows.',
  },
  {
    question: 'Is NearBind free to use?',
    answer:
      'Yes. NearBind installs and runs on your own devices with no cloud subscription or account wall.',
  },
  {
    question: 'How are paired devices verified before sharing?',
    answer:
      'Pairing uses a visual six-digit verification code confirmed by you on both devices. Sharing then uses the trusted device connection over your local network.',
  },
];
