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
      'Built from the ground up in SwiftUI and AppKit, ClipShare brings a broadened Liquid Glass Dynamic Notch above every Space — keeping clipboard drops, calls, and media playback one hover away.',
    screenshotUrl: '/assets/screenshots/macos/macos-dashboard.jpg',
    screenshotAlt: 'ClipShare macOS desktop dashboard showing connected devices, live media bar and terminal activity',
    secondaryScreenshotUrl: '/assets/screenshots/macos/macos-notch.png',
    secondaryScreenshotAlt: 'ClipShare Liquid Glass Dynamic Notch expanded on macOS',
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
    headline: 'Fast clipboard sync and notch media controls on PC.',
    description:
      'Combining an embedded Express & mDNS local server, a persistent Win32 clipboard sequence monitor, and a floating WPF Dynamic Notch overlay for zero-friction desktop transfers.',
    screenshotUrl: '/assets/screenshots/windows/windows-dashboard.png',
    screenshotAlt: 'ClipShare Windows desktop web dashboard with live media player, snippet cards and terminal logs',
    formFactor: 'windows',
    stackBadge: 'Node · PowerShell WPF · Win10/11',
    highlights: [
      'Persistent Win32 clipboard monitor (~300 ms checks) with verified readback',
      'Windows WPF Dynamic Notch with instant hardware CoreAudio volume & media bar',
      'mDNS + bounded LAN scan discovering Android, macOS, Windows & iOS devices',
      'Receives images, PDFs, and multi-file uploads straight to Downloads/ClipShare',
      'Full Windows NSIS installer, Start Menu shortcuts & clean uninstall workflow',
    ],
  },
  {
    id: 'android',
    name: 'Android',
    eyebrow: 'Kotlin + Jetpack Compose',
    headline: 'Share straight from any app — or the background.',
    description:
      'Designed with Jetpack Compose and an always-ready foreground service (`ClipSyncService`), ClipShare integrates right into Android’s system Share sheet, Quick Settings tile, and notification listener.',
    screenshotUrl: '/assets/screenshots/android/android-app.png',
    screenshotAlt: 'ClipShare Android Jetpack Compose interface displaying paired desktop devices, screen mirroring and sync composer',
    formFactor: 'android',
    stackBadge: 'Kotlin · Compose · API 26+',
    highlights: [
      'Nearby Wi-Fi discovery via NsdManager + manual IP lookup across ports 52520–52522',
      'Send text, photos, PDFs & files to a specific peer or Send to All trusted devices',
      'System Share-sheet integration (`ShareReceiveActivity`) & Quick Settings tile',
      'Optional Notification & SIM/WhatsApp call mirroring to paired Mac & Windows desktops',
      'Phone screen mirroring host (`MediaProjection`) and remote desktop trackpad client',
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
    screenshotAlt: 'ClipShare iOS app running live on iPhone showing connected MacBook Air and Android peers on local Wi-Fi',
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
    macos: { state: 'supported', label: 'Auto-watch' },
    windows: { state: 'supported', label: 'Auto-watch' },
    android: { state: 'supported', label: 'Share / Paste' },
    ios: { state: 'supported', label: 'Paste & Send' },
  },
  {
    capability: 'Images, PDFs & multi-file transfers',
    detail: 'Multipart /api/upload with SHA-256 deduplication & Downloads export',
    macos: { state: 'supported', label: 'Files & Folders' },
    windows: { state: 'supported', label: 'Files & Folders' },
    android: { state: 'supported', label: 'Images & Files' },
    ios: { state: 'supported', label: 'Photos & Docs' },
  },
  {
    capability: 'Nearby Wi-Fi discovery & manual IP',
    detail: 'mDNS (_clipshare._tcp) plus bounded LAN scan on ports 52520–52522',
    macos: { state: 'supported', label: 'Bonjour + Scan' },
    windows: { state: 'supported', label: 'mDNS + Scan' },
    android: { state: 'supported', label: 'NsdManager' },
    ios: { state: 'supported', label: 'Bonjour + Scan' },
  },
  {
    capability: 'Send to individual or all trusted devices',
    detail: 'Direct send, Send to All, and admin group relay when paired as member',
    macos: { state: 'supported', label: 'Full' },
    windows: { state: 'supported', label: 'Full' },
    android: { state: 'supported', label: 'Full' },
    ios: { state: 'supported', label: 'Full' },
  },
  {
    capability: 'Desktop Dynamic Notch & media controls',
    detail: 'Floating notch pill with playback scrubbing, hardware volume & drop tray',
    macos: { state: 'supported', label: 'Liquid Glass' },
    windows: { state: 'supported', label: 'WPF Overlay' },
    android: { state: 'partial', label: 'Media Card' },
    ios: { state: 'partial', label: 'Media Card' },
  },
  {
    capability: 'Notification & call mirroring',
    detail: 'Android notifications & incoming/outgoing call actions mirrored to desktop',
    macos: { state: 'supported', label: 'Receiver' },
    windows: { state: 'supported', label: 'Receiver' },
    android: { state: 'supported', label: 'Broadcaster' },
    ios: { state: 'unsupported', label: 'Desktop -> iOS N/A' },
  },
  {
    capability: 'Screen mirror & remote input',
    detail: 'Live desktop screen viewing, trackpad input, and phone mirror stream',
    macos: { state: 'supported', label: 'Host + Viewer' },
    windows: { state: 'supported', label: 'Host + Viewer' },
    android: { state: 'supported', label: 'Mirror + Trackpad' },
    ios: { state: 'supported', label: 'Mirror + Trackpad' },
  },
];
