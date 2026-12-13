import React from 'react';
import { FileKey2, Info, KeyRound, Network, ServerOff } from 'lucide-react';

const PRIVACY_PILLARS = [
  {
    icon: <Network className="h-5 w-5 text-electric" />,
    title: 'Local-Network Communication',
    description:
      'Transfers stay inside your home or office Wi-Fi router (mDNS + HTTP on port 52520), avoiding unnecessary cloud detours.',
  },
  {
    icon: <ServerOff className="h-5 w-5 text-cyanAccent" />,
    title: 'No Cloud Account or Storage',
    description:
      'ClipShare requires zero sign-up, zero account tokens, and no third-party cloud buckets to sync clipboard items or files locally.',
  },
  {
    icon: <KeyRound className="h-5 w-5 text-violetAccent" />,
    title: 'ECDH P-256 Group Pairing',
    description:
      'Pairing derives a shared group secret via P-256 ECDH with a visual 6-digit verification code confirmed on both devices before trusting.',
  },
  {
    icon: <FileKey2 className="h-5 w-5 text-emerald-500" />,
    title: 'HMAC-SHA256 Signed Requests',
    description:
      'Sensitive sync, upload, media, and remote-control routes verify timestamped HMAC-SHA256 signatures and nonces to reject untrusted peers.',
  },
];

export const PrivacySection: React.FC = () => {
  return (
    <section id="privacy" className="relative bg-elevated/45 py-24 sm:py-28 border-t border-hairline">
      <div className="mx-auto max-w-7xl px-4 sm:px-6 lg:px-8">
        <div className="grid grid-cols-1 gap-12 lg:grid-cols-12 lg:items-center">
          <div className="lg:col-span-5">
            <p className="text-xs font-semibold uppercase tracking-[0.18em] text-electric dark:text-cyanAccent">
              Privacy &amp; Architecture
            </p>
            <h2 className="mt-3 text-3xl font-bold tracking-tight text-ink sm:text-4xl">
              Your devices. Your network. Your data.
            </h2>
            <p className="mt-4 text-base leading-relaxed text-mutedInk">
              Discovery identifies candidates on your LAN, while every actual clipboard push,
              file upload, screenshot, or remote input command enforces explicit device trust.
            </p>

            <div className="surface-glass mt-6 rounded-2xl p-4 text-xs leading-relaxed text-mutedInk">
              <div className="flex items-start gap-2.5">
                <Info className="mt-0.5 h-4 w-4 shrink-0 text-electric" />
                <div>
                  <span className="font-semibold text-ink">Protocol transparency: </span>
                  Local discovery runs on <code className="font-mono text-electric dark:text-cyanAccent">/api/ping</code>{' '}
                  without granting sync access. Authenticated routes verify method, path,
                  timestamp, and nonce using HMAC-SHA256 over your local Wi-Fi network.
                </div>
              </div>
            </div>
          </div>

          <div className="lg:col-span-7 grid grid-cols-1 gap-4 sm:grid-cols-2">
            {PRIVACY_PILLARS.map((item) => (
              <div
                key={item.title}
                className="surface-glass rounded-2xl p-6 transition hover:border-electric/35"
              >
                <div className="inline-flex h-10 w-10 items-center justify-center rounded-xl bg-elevated ring-1 ring-hairline">
                  {item.icon}
                </div>
                <h3 className="mt-4 text-base font-bold text-ink">{item.title}</h3>
                <p className="mt-2 text-sm leading-relaxed text-mutedInk">{item.description}</p>
              </div>
            ))}
          </div>
        </div>
      </div>
    </section>
  );
};
