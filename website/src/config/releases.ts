export type PlatformId = 'macos' | 'windows' | 'android' | 'ios';

export type AvailabilityStatus = 'available' | 'preview' | 'coming-soon' | 'unavailable';

export type ArtifactSourceType = 'local-dev' | 'published-release';

export interface ReleaseFormatOption {
  label: string;
  extension: string;
  fileName: string;
  fileSize: string;
  downloadUrl: string;
  sourceType: ArtifactSourceType;
}

export interface PlatformReleaseConfig {
  id: PlatformId;
  name: string;
  version: string;
  releaseDate: string;
  availability: AvailabilityStatus;
  availabilityLabel: string;
  sourceType: ArtifactSourceType;
  fileName: string | null;
  downloadUrl: string | null;
  fileSize: string;
  minOsVersion: string;
  architecture: string;
  ctaLabel: string;
  distributionNote: string;
  installHint?: string;
  secondaryFormats?: ReleaseFormatOption[];
  releaseNotes: string[];
}

/**
 * Single Source of Truth for ClipShare installers across all four platforms.
 * Drop updated artifacts into public/downloads/<platform>/ or point URLs to CDN storage.
 */
export const RELEASES: Record<PlatformId, PlatformReleaseConfig> = {
  macos: {
    id: 'macos',
    name: 'macOS',
    version: '1.0.0',
    releaseDate: '2026-12-13',
    availability: 'available',
    availabilityLabel: 'Available',
    sourceType: 'local-dev',
    fileName: 'ClipShare-macOS-1.0.0.dmg',
    downloadUrl: '/downloads/macos/ClipShare-macOS-1.0.0.dmg',
    fileSize: '2.4 MB',
    minOsVersion: 'macOS 14.0 Sonoma or later',
    architecture: 'Apple Silicon (arm64)',
    ctaLabel: 'Download for macOS',
    distributionNote: 'Includes ClipShare.app, browser media bridge & dedicated Uninstall ClipShare.app.',
    secondaryFormats: [
      {
        label: 'PKG Installer',
        extension: '.pkg',
        fileName: 'ClipShare-macOS-1.0.0.pkg',
        fileSize: '1.8 MB',
        downloadUrl: '/downloads/macos/ClipShare-macOS-1.0.0.pkg',
        sourceType: 'local-dev',
      },
      {
        label: 'Portable ZIP',
        extension: '.zip',
        fileName: 'ClipShare-macOS-1.0.0.zip',
        fileSize: '1.9 MB',
        downloadUrl: '/downloads/macos/ClipShare-macOS-1.0.0.zip',
        sourceType: 'local-dev',
      },
    ],
    releaseNotes: [
      'Liquid Glass Dynamic Notch overlay with live media, SIM/WhatsApp calls & drag-and-drop tray',
      'Displays all Wi-Fi discovered peers with trusted, admin-relay & pairing states',
      'Private group ECDH P-256 pairing with HMAC-SHA256 authenticated sync & dedicated uninstaller',
    ],
  },
  windows: {
    id: 'windows',
    name: 'Windows',
    version: '1.0.0',
    releaseDate: '2026-12-12',
    availability: 'available',
    availabilityLabel: 'Available',
    sourceType: 'local-dev',
    fileName: 'ClipShare-Setup-1.0.0.exe',
    downloadUrl: '/downloads/windows/ClipShare-Setup-1.0.0.exe',
    fileSize: '15.0 MB',
    minOsVersion: 'Windows 10 / Windows 11',
    architecture: '64-bit (x64)',
    ctaLabel: 'Download for Windows',
    distributionNote: 'NSIS installer bundling ClipShare server, Edge companion window & WPF notch.',
    releaseNotes: [
      'Persistent Win32 clipboard monitor (~300 ms checks) with automatic echo suppression',
      'Windows WPF Dynamic Notch with instant CoreAudio hardware volume & media playback bar',
      'mDNS + bounded LAN scan, multi-file receiving & clean Windows Settings uninstaller',
    ],
  },
  android: {
    id: 'android',
    name: 'Android',
    version: '1.0.0',
    releaseDate: '2026-12-13',
    availability: 'available',
    availabilityLabel: 'Available · APK Ready',
    sourceType: 'local-dev',
    fileName: 'ClipShare.apk',
    downloadUrl: '/downloads/android/ClipShare.apk',
    fileSize: '13.8 MB',
    minOsVersion: 'Android 8.0 (API 26) or later',
    architecture: 'Universal (arm64-v8a / v7a)',
    ctaLabel: 'Download APK',
    distributionNote: 'Signed Android APK ready for direct installation on phones and tablets.',
    installHint:
      'Tap the downloaded ClipShare.apk in your Android browser or Files app and allow installing from this browser if prompted.',
    releaseNotes: [
      'Background ClipSyncService with NsdManager local Wi-Fi discovery & Quick Settings tile',
      'System Share-sheet integration for text, photos, PDFs & multi-file transfers',
      'Notification mirroring, SIM/WhatsApp call controls & phone screen mirroring + desktop trackpad',
    ],
  },
  ios: {
    id: 'ios',
    name: 'iOS',
    version: '1.0.0',
    releaseDate: '2026-12-13',
    availability: 'preview',
    availabilityLabel: 'Preview · Sideload IPA',
    sourceType: 'local-dev',
    fileName: 'ClipShare-iOS-1.0.0.ipa',
    downloadUrl: '/downloads/ios/ClipShare-iOS-1.0.0.ipa',
    fileSize: '880 KB',
    minOsVersion: 'iOS 16.0 or later',
    architecture: 'arm64 (iPhone)',
    ctaLabel: 'Download iOS IPA (Preview)',
    distributionNote:
      'Unsigned device IPA package ready to install onto your iPhone via AltStore, SideStore, or Sideloadly.',
    installHint:
      'iOS requires app signing for Safari downloads: import ClipShare-iOS-1.0.0.ipa into AltStore, SideStore, or Sideloadly on your Mac/PC to sign with your Apple ID and install onto your iPhone.',
    releaseNotes: [
      'Live Dynamic Island & Lock Screen ActivityKit widget (iOS 16.2+) with clipboard, file, call & notification updates',
      'SwiftUI interface with Bonjour/LAN discovery & manual IP targeting',
      'Photos picker, PDF & document transfers to any paired device or trusted group',
      'Desktop Screen Mirror viewer, responsive Touchpad controller & ECDH pairing',
    ],
  },
};

export const RELEASE_LIST: PlatformReleaseConfig[] = [
  RELEASES.macos,
  RELEASES.windows,
  RELEASES.android,
  RELEASES.ios,
];
