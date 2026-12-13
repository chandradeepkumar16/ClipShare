export interface ProductFeature {
  id: string;
  iconName:
    | 'clipboard'
    | 'files'
    | 'radar'
    | 'share-all'
    | 'devices'
    | 'sparkles'
    | 'music'
    | 'shield';
  title: string;
  description: string;
  badge: string;
}

export const CORE_FEATURES: ProductFeature[] = [
  {
    id: 'universal-clipboard',
    iconName: 'clipboard',
    title: 'Universal Clipboard',
    description:
      'Copy links, code snippets, or notes on one device and access them immediately across your paired desktops and phones without touching email or messaging apps.',
    badge: 'All 4 Platforms',
  },
  {
    id: 'instant-files',
    iconName: 'files',
    title: 'Instant File & PDF Sharing',
    description:
      'Transfer photos, PDFs, folders, and documents directly over Wi-Fi with progress indicators, file type checks, and duplicate transfer prevention.',
    badge: 'No Size Quotas',
  },
  {
    id: 'nearby-discovery',
    iconName: 'radar',
    title: 'Nearby Wi-Fi Discovery',
    description:
      'Finds compatible ClipShare devices automatically via mDNS (_clipshare._tcp), bounded subnet scanning, or direct manual IP entry across ports 52520–52522.',
    badge: 'Zero Config',
  },
  {
    id: 'send-multiple',
    iconName: 'share-all',
    title: 'Send to One or Many',
    description:
      'Target an individual device or broadcast to every trusted device in your group at once—including multi-hop relay through your group admin.',
    badge: 'Group Relay',
  },
  {
    id: 'cross-platform',
    iconName: 'devices',
    title: 'True Cross-Platform Bridge',
    description:
      'Built natively for each OS (SwiftUI on macOS & iOS, Kotlin/Compose on Android, Node & WPF on Windows) around one shared discovery and pairing protocol.',
    badge: 'Win · Mac · Android · iOS',
  },
  {
    id: 'dynamic-notch',
    iconName: 'sparkles',
    title: 'Dynamic Notch Experience',
    description:
      'On macOS and Windows, ClipShare anchors cleanly to your top bezel—expanding smoothly on hover to drop files, preview clipboard clips, or view connected devices.',
    badge: 'macOS & Windows',
  },
  {
    id: 'media-controls',
    iconName: 'music',
    title: 'Media Playback Controls',
    description:
      'Control Apple Music, Spotify, and supported browsers (Chrome, Brave, Edge, Firefox via the bundled browser bridge) straight from the desktop notch or companion app.',
    badge: 'Live Media Bridge',
  },
  {
    id: 'privacy-first',
    iconName: 'shield',
    title: 'Privacy-Focused Local Architecture',
    description:
      'No mandatory cloud account and no cloud file buckets. Devices pair with a visual 6-digit ECDH code and authenticate every action directly on your local Wi-Fi.',
    badge: 'Local Network Only',
  },
];

export interface ComparisonRow {
  criterion: string;
  clipshare: string;
  cloudTools: string;
  singleOsTools: string;
}

export const WHY_CLIPSHARE_ROWS: ComparisonRow[] = [
  {
    criterion: 'Operating System Reach',
    clipshare: 'Connects Android, Windows, macOS, and iOS together in one local group.',
    cloudTools: 'Requires signing in with the same account on web or heavy Electron clients.',
    singleOsTools: 'Locked inside a single hardware vendor ecosystem (Apple-only or Android+Win).',
  },
  {
    criterion: 'Where Your Data Travels',
    clipshare: 'Direct over local Wi-Fi / LAN between your devices without uploading files to external servers.',
    cloudTools: 'Uploads clipboard snippets and files to remote cloud servers before downloading back.',
    singleOsTools: 'Mixes proprietary local radios with cloud account relays.',
  },
  {
    criterion: 'Account & Subscription Friction',
    clipshare: 'No account, login wall, or file-size paywall required on your local network.',
    cloudTools: 'Usually requires registration, cloud quotas, or paid tiers for larger PDFs and video.',
    singleOsTools: 'Tied to OS vendor ID login across every connected device.',
  },
  {
    criterion: 'Desktop Ergonomics',
    clipshare: 'Dedicated Dynamic Notch HUD on macOS & Windows for drag-drop, media playback, and call banners.',
    cloudTools: 'Lives buried in browser tabs or system tray popups without hardware notch integration.',
    singleOsTools: 'Limited to basic toast notifications without cross-platform notch controls.',
  },
];
