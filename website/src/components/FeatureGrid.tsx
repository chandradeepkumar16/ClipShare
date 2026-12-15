import React from 'react';
import { motion } from 'framer-motion';
import {
  ClipboardCopy,
  Files,
  Laptop,
  Music2,
  Radar,
  Send,
  ShieldCheck,
  Sparkles,
} from 'lucide-react';
import { CORE_FEATURES, type ProductFeature } from '../config/features';

const ICON_MAP: Record<ProductFeature['iconName'], React.ReactNode> = {
  clipboard: <ClipboardCopy className="h-5 w-5" />,
  files: <Files className="h-5 w-5" />,
  radar: <Radar className="h-5 w-5" />,
  'share-all': <Send className="h-5 w-5" />,
  devices: <Laptop className="h-5 w-5" />,
  sparkles: <Sparkles className="h-5 w-5" />,
  music: <Music2 className="h-5 w-5" />,
  shield: <ShieldCheck className="h-5 w-5" />,
};

export const FeatureGrid: React.FC = () => {
  return (
    <section
      id="features"
      className="relative bg-elevated/55 text-ink py-24 sm:py-28 border-t border-hairline"
    >
      <div className="mx-auto max-w-7xl px-4 sm:px-6 lg:px-8">
        <div className="mx-auto max-w-2xl text-center">
          <p className="text-xs font-semibold uppercase tracking-[0.18em] text-electric dark:text-cyanAccent">
            Phase 01 · The essentials
          </p>
          <h2 className="mt-3 text-3xl font-bold tracking-tight text-ink sm:text-4xl">
            Start with the connection that matters.
          </h2>
          <p className="mt-4 text-base text-mutedInk leading-relaxed">
            A focused first release for private sharing between Windows and Android. Every connection starts with a trusted pair.
          </p>
        </div>

        <div className="mt-14 grid grid-cols-1 gap-5 sm:grid-cols-2 xl:grid-cols-5">
          {CORE_FEATURES.filter(feat => ['universal-clipboard', 'instant-files', 'nearby-discovery', 'trusted-pairing', 'cross-platform', 'transfer-feedback', 'privacy-first'].includes(feat.id)).map((feat, index) => (
            <motion.article
              key={feat.id}
              initial={{ opacity: 0, y: 18 }}
              whileInView={{ opacity: 1, y: 0 }}
              viewport={{ once: true, amount: 0.15 }}
              transition={{ duration: 0.42, delay: index * 0.04 }}
              whileHover={{ y: -5 }}
              className={`signal-feature-card group surface-glass flex flex-col justify-between rounded-2xl p-6 transition-all duration-300 hover:border-electric/35 ${index === 4 ? 'sm:col-span-2 xl:col-span-1' : ''}`}
            >
              <div>
                <div className="flex items-center justify-between gap-2">
                  <div className="inline-flex h-11 w-11 items-center justify-center rounded-xl bg-electric/12 text-electric ring-1 ring-electric/25 transition-colors group-hover:bg-electric group-hover:text-white">
                    {ICON_MAP[feat.iconName]}
                  </div>
                  <span className="rounded-full bg-elevated px-2.5 py-1 text-[11px] font-semibold text-mutedInk border border-hairline">
                    {feat.badge}
                  </span>
                </div>

                <h3 className="mt-5 text-base font-bold tracking-tight text-ink">
                  {feat.title}
                </h3>
                <p className="mt-2.5 text-sm leading-relaxed text-mutedInk">
                  {feat.description}
                </p>
              </div>
            </motion.article>
          ))}
        </div>
      </div>
    </section>
  );
};
