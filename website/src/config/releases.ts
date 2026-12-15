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
 * Single Source of Truth for the Phase 1 Windows and Android installers.
 * macOS and iOS remain listed as coming-soon platform cards.
 */
export const RELEASES: Record<PlatformId, PlatformReleaseConfig> = {
  macos: {
    id: 'macos',
    name: 'macOS',
    version: '1.0.0',
    releaseDate: '2026-12-13',
    availability: 'coming-soon',
    availabilityLabel: 'Coming soon',
    sourceType: 'published-release',
    fileName: null,
    downloadUrl: null,
    fileSize: '2.4 MB',
    minOsVersion: 'macOS 14.0 Sonoma or later',
    architecture: 'Apple Silicon (arm64)',
    ctaLabel: 'Coming soon',
    distributionNote: 'Includes NearBind.app, browser media bridge & dedicated Uninstall NearBind.app.',
    releaseNotes: [
      'Local Wi-Fi device discovery and private group pairing',
      'Clipboard text exchange and file sharing',
      'Native Mac companion with dedicated uninstall option',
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
    fileName: 'NearBind-Setup-1.0.0.exe',
    downloadUrl: `${import.meta.env.BASE_URL}downloads/NearBind-Setup-1.0.0.exe`,
    fileSize: '15.0 MB',
    minOsVersion: 'Windows 10 / Windows 11',
    architecture: '64-bit (x64)',
    ctaLabel: 'Download for Windows',
    distributionNote: 'Standalone Windows installer for trusted local pairing, clipboard, screenshots, and image sharing.',
    releaseNotes: [
      'Clipboard and link sharing with trusted Android devices',
      'Local discovery, screenshots, and direct image transfer',
      'Windows installer and clean uninstall workflow',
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
    fileName: 'NearBind.apk',
    downloadUrl: `${import.meta.env.BASE_URL}downloads/NearBind.apk`,
    fileSize: '13.8 MB',
    minOsVersion: 'Android 8.0 (API 26) or later',
    architecture: 'Universal (arm64-v8a / v7a)',
    ctaLabel: 'Download APK',
    distributionNote: 'Android APK for trusted local pairing, clipboard, screenshots, and image sharing.',
    installHint:
      'Tap the downloaded NearBind.apk in your Android browser or Files app and allow installing from this browser if prompted.',
    releaseNotes: [
      'Nearby device discovery and trusted pairing',
      'Share text, links, screenshots, and images from Android',
      'Send to one trusted Windows device',
    ],
  },
  ios: {
    id: 'ios',
    name: 'iOS',
    version: '1.0.0',
    releaseDate: '2026-12-13',
    availability: 'coming-soon',
    availabilityLabel: 'Coming soon',
    sourceType: 'published-release',
    fileName: null,
    downloadUrl: null,
    fileSize: '880 KB',
    minOsVersion: 'iOS 16.0 or later',
    architecture: 'arm64 (iPhone)',
    ctaLabel: 'Coming soon',
    distributionNote:
      'Unsigned device IPA package ready to install onto your iPhone via AltStore, SideStore, or Sideloadly.',
    installHint:
      'iOS requires app signing for Safari downloads: import NearBind-iOS-1.0.0.ipa into AltStore, SideStore, or Sideloadly on your Mac/PC to sign with your Apple ID and install onto your iPhone.',
    releaseNotes: [
      'SwiftUI companion with local Wi-Fi discovery',
      'Paste and send text to trusted devices',
      'Share photos, PDFs, and documents across your group',
    ],
  },
};

export const RELEASE_LIST: PlatformReleaseConfig[] = [
  RELEASES.windows,
  RELEASES.android,
  RELEASES.ios,
  RELEASES.macos,
];
