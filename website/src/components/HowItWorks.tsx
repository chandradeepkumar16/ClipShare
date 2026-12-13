import React from 'react';
import { motion } from 'framer-motion';
import { ArrowLeftRight, Download, Laptop, Smartphone, Wifi, Zap } from 'lucide-react';

const STEPS = [
  {
    number: '01',
    icon: <Download className="h-5 w-5 text-electric" />,
    title: 'Install ClipShare',
    description:
      'Install ClipShare on your Mac, Windows PC, Android phone, or iPhone and choose one device as your local group admin.',
  },
  {
    number: '02',
    icon: <Wifi className="h-5 w-5 text-cyanAccent" />,
    title: 'Connect to the Same Network',
    description:
      'Put your devices on the same Wi-Fi network. ClipShare automatically advertises over mDNS (_clipshare._tcp) and pairs via 6-digit confirmation.',
  },
  {
    number: '03',
    icon: <Zap className="h-5 w-5 text-violetAccent" />,
    title: 'Share Instantly',
    description:
      'Copy text, send images or PDFs to one device or your whole group, control media playback, and answer calls directly over your local Wi-Fi.',
  },
];

const VERIFIED_ROUTES = [
  { from: 'Android', to: 'Windows', tag: 'Clipboard · Files · Screen · Calls' },
  { from: 'Android', to: 'macOS', tag: 'Clipboard · Files · Dynamic Notch · Calls' },
  { from: 'iPhone', to: 'Windows', tag: 'Paste & Send · Photos · PDFs · Trackpad' },
  { from: 'iPhone', to: 'macOS', tag: 'SwiftUI Sync · Pairing · Mirror · Trackpad' },
  { from: 'macOS', to: 'Windows', tag: 'Auto-clipboard · Folders · Group Relay' },
];

export const HowItWorks: React.FC = () => {
  return (
    <section id="how-it-works" className="relative bg-canvas py-24 sm:py-28 border-t border-hairline">
      <div className="mx-auto max-w-7xl px-4 sm:px-6 lg:px-8">
        <div className="mx-auto max-w-2xl text-center">
          <p className="text-xs font-semibold uppercase tracking-[0.18em] text-electric dark:text-cyanAccent">
            How It Works
          </p>
          <h2 className="mt-3 text-3xl font-bold tracking-tight text-ink sm:text-4xl">
            Three steps from install to instant sync.
          </h2>
          <p className="mt-4 text-base text-mutedInk">
            No cloud account, no browser login loop, and no cables required.
          </p>
        </div>

        {/* 3 Step Cards */}
        <div className="mt-14 grid grid-cols-1 gap-6 md:grid-cols-3">
          {STEPS.map((step, i) => (
            <motion.div
              key={step.number}
              initial={{ opacity: 0, y: 18 }}
              whileInView={{ opacity: 1, y: 0 }}
              viewport={{ once: true, amount: 0.2 }}
              transition={{ duration: 0.45, delay: i * 0.08 }}
              whileHover={{ y: -4 }}
              className="surface-glass relative rounded-2xl p-7"
            >
              <div className="flex items-center justify-between">
                <span className="inline-flex h-11 w-11 items-center justify-center rounded-xl bg-elevated ring-1 ring-hairline">
                  {step.icon}
                </span>
                <span className="font-mono text-xs font-bold tracking-widest text-mutedInk">
                  STEP {step.number}
                </span>
              </div>
              <h3 className="mt-5 text-lg font-bold text-ink">{step.title}</h3>
              <p className="mt-2.5 text-sm leading-relaxed text-mutedInk">
                {step.description}
              </p>
            </motion.div>
          ))}
        </div>

        {/* Animated Transfer Diagram + GIF Preview */}
        <div className="surface-glass mt-12 rounded-3xl p-6 sm:p-10">
          <div className="grid grid-cols-1 lg:grid-cols-12 lg:items-center gap-8">
            <div className="lg:col-span-6">
              <div className="overflow-hidden rounded-2xl border border-white/10 bg-[#080B14] p-2 shadow-xl">
                <img
                  src="/assets/animations/cross-device-flow.gif"
                  alt="Animated local Wi-Fi device sync diagram showing data pulses between macOS, Windows, Android and iOS"
                  loading="lazy"
                  className="w-full h-auto rounded-xl"
                />
              </div>
            </div>

            <div className="lg:col-span-6">
              <p className="text-xs font-semibold uppercase tracking-wider text-electric">
                Verified Local Flows
              </p>
              <h3 className="mt-2 text-xl font-bold text-ink">
                Direct peer-to-peer &amp; admin group routing
              </h3>
              <p className="mt-2.5 text-sm leading-relaxed text-mutedInk">
                Devices exchange payloads directly on ports 52520–52522 after pairing. Group
                members can reach any sibling device directly or via trusted admin relay.
              </p>

              <div className="mt-5 grid grid-cols-1 gap-2.5 sm:grid-cols-2">
                {VERIFIED_ROUTES.map((route, idx) => (
                  <div
                    key={`${route.from}-${route.to}`}
                    className="flex flex-col gap-1 rounded-xl border border-hairline bg-elevated/70 px-3.5 py-2.5"
                  >
                    <div className="flex items-center gap-2">
                      {idx < 4 ? (
                        <Smartphone className="h-3.5 w-3.5 shrink-0 text-cyanAccent" />
                      ) : (
                        <Laptop className="h-3.5 w-3.5 shrink-0 text-electric" />
                      )}
                      <span className="text-xs font-bold text-ink">{route.from}</span>
                      <motion.span
                        animate={{ x: [0, 3, 0] }}
                        transition={{ repeat: Infinity, duration: 1.8, delay: idx * 0.25 }}
                        className="text-electric dark:text-cyanAccent"
                      >
                        <ArrowLeftRight className="h-3 w-3" />
                      </motion.span>
                      <span className="text-xs font-bold text-ink">{route.to}</span>
                    </div>
                    <span className="text-[11px] text-mutedInk">{route.tag}</span>
                  </div>
                ))}
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
};
