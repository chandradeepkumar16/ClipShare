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
    title: 'Clipboard & links',
    description:
      'Copy text or a link on Windows or Android and send it directly to a paired device over your local Wi-Fi.',
    badge: 'Phase 1',
  },
  {
    id: 'instant-files',
    iconName: 'files',
    title: 'Screenshot sharing',
    description:
      'Move Windows screenshots to Android with duplicate protection and a clear accept-once or always-accept choice.',
    badge: 'Phase 1',
  },
  {
    id: 'nearby-discovery',
    iconName: 'radar',
    title: 'Nearby discovery',
    description:
      'Find nearby Windows and Android devices automatically, with manual IP entry when discovery needs a hand.',
    badge: 'Local Wi-Fi',
  },
  {
    id: 'trusted-pairing',
    iconName: 'devices',
    title: 'Trusted device pairing',
    description:
      'Confirm a matching six-digit code once, then choose a specific trusted device whenever you share.',
    badge: 'Phase 1',
  },
  {
    id: 'cross-platform',
    iconName: 'devices',
    title: 'Image sharing',
    description:
      'Send images in either direction with a visible transfer result and a simple open or reveal action after receipt.',
    badge: 'Android ↔ Windows',
  },
  {
    id: 'transfer-feedback',
    iconName: 'sparkles',
    title: 'Clear transfer feedback',
    description:
      'See when a share is sending, complete, or failed, so every handoff is easy to understand.',
    badge: 'Phase 1',
  },
  {
    id: 'privacy-first',
    iconName: 'shield',
    title: 'Privacy-Focused Local Architecture',
    description:
      'Keep the connection yours. Pair trusted devices with a visual code and move your everyday content directly over local Wi-Fi, without a mandatory cloud account.',
    badge: 'Local Network Only',
  },
];

export interface ComparisonRow {
  criterion: string;
  nearbind: string;
  cloudTools: string;
  singleOsTools: string;
}

export const WHY_NEARBIND_ROWS: ComparisonRow[] = [
  {
    criterion: 'Operating System Reach',
    nearbind: 'Phase 1 connects Android and Windows directly over local Wi-Fi.',
    cloudTools: 'Requires signing in with the same account on web or heavy Electron clients.',
    singleOsTools: 'Locked inside a single hardware vendor ecosystem (Apple-only or Android+Win).',
  },
  {
    criterion: 'Where Your Data Travels',
    nearbind: 'Direct over local Wi-Fi / LAN between your devices without uploading files to external servers.',
    cloudTools: 'Uploads clipboard snippets and files to remote cloud servers before downloading back.',
    singleOsTools: 'Mixes proprietary local radios with cloud account relays.',
  },
  {
    criterion: 'Account & Subscription Friction',
    nearbind: 'No account, login wall, or file-size paywall required on your local network.',
    cloudTools: 'Usually requires registration, cloud quotas, or paid tiers for larger PDFs and video.',
    singleOsTools: 'Tied to OS vendor ID login across every connected device.',
  },
  {
    criterion: 'Desktop Ergonomics',
    nearbind: 'A focused Windows and Android workflow with trusted pairing and clear transfer feedback.',
    cloudTools: 'Lives buried in browser tabs or system tray popups without hardware notch integration.',
    singleOsTools: 'Limited to basic toast notifications without cross-platform notch controls.',
  },
];
