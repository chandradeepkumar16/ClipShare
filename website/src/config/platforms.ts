import type { PlatformId } from './releases';

export interface PlatformShowcaseData {
  id: PlatformId;
  name: string;
  eyebrow: string;
  headline: string;
  description: string;
  screenshotUrl: string;
  screenshotAlt: string;
  secondaryScreenshotUrl?: string;
  secondaryScreenshotAlt?: string;
  formFactor: 'macbook' | 'windows' | 'android' | 'ios';
  highlights: string[];
  stackBadge: string;
}

export const PLATFORM_SHOWCASES: PlatformShowcaseData[] = [
  {
    id: 'macos',
    name: 'macOS',
    eyebrow: 'Native SwiftUI & AppKit',
    headline: 'A Mac companion that lives inside your hardware notch.',
    description:
      'Built from the ground up in SwiftUI and AppKit, NearBind brings a broadened Liquid Glass Dynamic Notch above every Space — keeping clipboard drops, calls, and media playback one hover away.',
    screenshotUrl: '/assets/screenshots/macos/macos-dashboard.jpg',
    screenshotAlt: 'NearBind macOS desktop dashboard showing connected devices, live media bar and terminal activity',
    secondaryScreenshotUrl: '/assets/screenshots/macos/macos-notch.png',
    secondaryScreenshotAlt: 'NearBind Liquid Glass Dynamic Notch expanded on macOS',
    formFactor: 'macbook',
    stackBadge: 'SwiftUI · AppKit · macOS 14+',
    highlights: [
      'Apple-inspired Liquid Glass Dynamic Notch with full-screen Space handling',
      'Automatic NSPasteboard clipboard watcher with echo suppression & history search',
      'Live media playback controls (Music, Spotify, Chrome/Brave/Edge extension bridge)',
      'Instant phone notification mirroring with SIM & WhatsApp call action pills',
      'Drag-and-drop file/folder transfers, remote input consent & dedicated uninstaller',
    ],
  },
  {
    id: 'windows',
    name: 'Windows',
    eyebrow: 'Desktop Companion + WPF Notch',
    headline: 'Fast local sharing from Windows to Android.',
    description:
      'The Phase 1 Windows companion discovers nearby Android devices, pairs them with a six-digit confirmation, and moves text, screenshots, and images over local Wi-Fi.',
    screenshotUrl: '/assets/screenshots/windows/windows-dashboard.png',
    screenshotAlt: 'NearBind Windows desktop web dashboard with live media player, snippet cards and terminal logs',
    formFactor: 'windows',
    stackBadge: 'Node · PowerShell WPF · Win10/11',
    highlights: [
      'Persistent Win32 clipboard monitor (~300 ms checks) with verified readback',
      'Trusted pairing with a clear per-device target',
      'mDNS discovery, bounded LAN scan, and manual IP fallback for Android peers',
      'Receives screenshots and images with visible transfer results',
      'Full Windows NSIS installer, Start Menu shortcuts & clean uninstall workflow',
    ],
  },
  {
    id: 'android',
    name: 'Android',
    eyebrow: 'Kotlin + Jetpack Compose',
    headline: 'Share text, screenshots, and images with Windows.',
    description:
      'The Phase 1 Android companion pairs directly with Windows over local Wi-Fi and keeps the core share flow simple and visible.',
    screenshotUrl: '/assets/screenshots/android/android-app.png',
    screenshotAlt: 'NearBind Android Jetpack Compose interface displaying paired desktop devices, screen mirroring and sync composer',
    formFactor: 'android',
    stackBadge: 'Kotlin · Compose · API 26+',
    highlights: [
      'Nearby Wi-Fi discovery via NsdManager + manual IP lookup across ports 52520–52522',
      'Send text, screenshots, and images to one trusted Windows device',
      'System Share-sheet integration (`ShareReceiveActivity`) & Quick Settings tile',
      'Clear pairing and transfer feedback on the phone',
    ],
  },
  {
    id: 'ios',
    name: 'iOS',
    eyebrow: 'SwiftUI + Network.framework',
    headline: 'iPhone & Mac, bridged cleanly over local Wi-Fi.',
    description:
      'A sleek dark SwiftUI companion for iPhone supporting instant paste-and-send, Photos picker transfers, PDF previews, and remote desktop control — engineered with shared ECDH pairing parity.',
    screenshotUrl: '/assets/screenshots/ios/ios-app.png',
    screenshotAlt: 'NearBind iOS app running live on iPhone showing connected MacBook Air and Android peers on local Wi-Fi',
    formFactor: 'ios',
    stackBadge: 'SwiftUI · Network.framework · iOS 16+',
    highlights: [
      'One-tap Paste & Send to broadcast links, snippets, or prompts across your group',
      'PhotosPicker & document importer for images, PDFs, and multi-file transfers',
      'Bonjour local Wi-Fi discovery with private group approval & 6-digit verification',
      'Desktop Screen Mirror viewer (`ScreenMirrorView`) and responsive Touchpad controller',
      'Shares the exact `PairingManager.swift` cryptographic trust protocol with macOS',
    ],
  },
];

export type SupportState = 'supported' | 'partial' | 'unsupported';

export interface MatrixRow {
  capability: string;
  detail: string;
  macos: { state: SupportState; label: string };
  windows: { state: SupportState; label: string };
  android: { state: SupportState; label: string };
  ios: { state: SupportState; label: string };
}

export const COMPATIBILITY_MATRIX: MatrixRow[] = [
  {
    capability: 'Clipboard text sync',
    detail: 'Receive & transmit plain text across paired devices on LAN',
    macos: { state: 'unsupported', label: 'Coming soon' },
    windows: { state: 'supported', label: 'Auto-watch' },
    android: { state: 'supported', label: 'Share / Paste' },
    ios: { state: 'unsupported', label: 'Coming soon' },
  },
  {
    capability: 'Screenshots & image sharing',
    detail: 'Direct image transfer with screenshot deduplication and transfer feedback',
    macos: { state: 'unsupported', label: 'Coming soon' },
    windows: { state: 'supported', label: 'Screenshots & images' },
    android: { state: 'supported', label: 'Images' },
    ios: { state: 'unsupported', label: 'Coming soon' },
  },
  {
    capability: 'Nearby Wi-Fi discovery & manual IP',
    detail: 'Nearby discovery plus bounded LAN scan on ports 52520–52522',
    macos: { state: 'unsupported', label: 'Coming soon' },
    windows: { state: 'supported', label: 'mDNS + Scan' },
    android: { state: 'supported', label: 'NsdManager' },
    ios: { state: 'unsupported', label: 'Coming soon' },
  },
  {
    capability: 'Per-device sending',
    detail: 'Choose one trusted device for each text, screenshot, or image share',
    macos: { state: 'unsupported', label: 'Coming soon' },
    windows: { state: 'supported', label: 'Available' },
    android: { state: 'supported', label: 'Available' },
    ios: { state: 'unsupported', label: 'Coming soon' },
  },
  {
    capability: 'Desktop Dynamic Notch & media controls',
    detail: 'Floating notch pill with playback scrubbing, hardware volume & drop tray',
    macos: { state: 'unsupported', label: 'Phase 2+' },
    windows: { state: 'unsupported', label: 'Phase 2+' },
    android: { state: 'unsupported', label: 'Phase 2+' },
    ios: { state: 'unsupported', label: 'Phase 2+' },
  },
  {
    capability: 'Notification & call mirroring',
    detail: 'Android notifications & incoming/outgoing call actions mirrored to desktop',
    macos: { state: 'unsupported', label: 'Phase 2+' },
    windows: { state: 'unsupported', label: 'Phase 2+' },
    android: { state: 'unsupported', label: 'Phase 2+' },
    ios: { state: 'unsupported', label: 'Desktop -> iOS N/A' },
  },
  {
    capability: 'Screen mirror & remote input',
    detail: 'Live desktop screen viewing, trackpad input, and phone mirror stream',
    macos: { state: 'unsupported', label: 'Phase 2+' },
    windows: { state: 'unsupported', label: 'Phase 2+' },
    android: { state: 'unsupported', label: 'Phase 2+' },
    ios: { state: 'unsupported', label: 'Phase 2+' },
  },
];
