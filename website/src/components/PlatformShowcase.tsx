import React, { useRef, useState } from 'react';
import { motion, useScroll, useTransform } from 'framer-motion';
import { Check, Download, Sparkles } from 'lucide-react';
import { PLATFORM_SHOWCASES, type PlatformShowcaseData } from '../config/platforms';
import { RELEASES } from '../config/releases';
import type { DownloadToastState } from '../utils/download';
import { triggerReleaseDownload } from '../utils/download';
import { AndroidPhoneFrame, IPhoneFrame, MacBookFrame, WindowsLaptopFrame } from './DeviceFrames';

interface Props {
  onDownloadNotify: (toast: DownloadToastState) => void;
}

const ShowcaseVisualCard: React.FC<{
  item: PlatformShowcaseData;
  macViewMode: 'combined' | 'notch';
  setMacViewMode: React.Dispatch<React.SetStateAction<'combined' | 'notch'>>;
}> = ({ item, macViewMode, setMacViewMode }) => {
  const cardRef = useRef<HTMLDivElement | null>(null);
  const { scrollYProgress } = useScroll({
    target: cardRef,
    offset: ['start end', 'center center'],
  });
  const scale = useTransform(scrollYProgress, [0, 1], [0.95, 1]);
  const y = useTransform(scrollYProgress, [0, 1], [22, 0]);

  return (
    <motion.div
      ref={cardRef}
      style={{ scale, y }}
      className="surface-glass relative rounded-3xl p-5 sm:p-8"
    >
      {item.formFactor === 'macbook' && (
        <div>
          <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
            <span className="inline-flex items-center gap-1.5 text-xs font-semibold text-electric dark:text-cyanAccent">
              <Sparkles className="h-3.5 w-3.5" />
              Liquid Glass Dynamic Notch + Desktop Hub
            </span>
            <div className="inline-flex rounded-xl border border-hairline bg-elevated p-0.5 text-[11px]">
              <button
                type="button"
                onClick={() => setMacViewMode('combined')}
                className={`rounded-lg px-2.5 py-1 font-semibold transition ${
                  macViewMode === 'combined'
                    ? 'bg-electric text-white'
                    : 'text-mutedInk hover:text-ink'
                }`}
              >
                Full View
              </button>
              <button
                type="button"
                onClick={() => setMacViewMode('notch')}
                className={`rounded-lg px-2.5 py-1 font-semibold transition ${
                  macViewMode === 'notch'
                    ? 'bg-electric text-white'
                    : 'text-mutedInk hover:text-ink'
                }`}
              >
                Notch Close-Up
              </button>
            </div>
          </div>

          {macViewMode === 'combined' ? (
            <MacBookFrame
              src={item.screenshotUrl}
              alt={item.screenshotAlt}
              notchOverlaySrc={item.secondaryScreenshotUrl}
              notchOverlayAlt={item.secondaryScreenshotAlt}
            />
          ) : (
            <div className="overflow-hidden rounded-2xl border border-white/15 bg-[#05070d] p-4 shadow-2xl">
              <img
                src={item.secondaryScreenshotUrl}
                alt={item.secondaryScreenshotAlt || 'macOS Notch close-up'}
                loading="lazy"
                className="mx-auto w-full max-w-[540px] rounded-xl"
              />
              <p className="mt-3 text-center text-xs text-mutedGrey">
                Actual expanded ClipShare macOS Notch HUD with live media bar, clipboard preview &amp; quick actions.
              </p>
            </div>
          )}
        </div>
      )}

      {item.formFactor === 'windows' && (
        <WindowsLaptopFrame src={item.screenshotUrl} alt={item.screenshotAlt} />
      )}

      {item.formFactor === 'android' && (
        <div className="mx-auto max-w-[275px] sm:max-w-[295px]">
          <AndroidPhoneFrame src={item.screenshotUrl} alt={item.screenshotAlt} />
        </div>
      )}

      {item.formFactor === 'ios' && (
        <div className="mx-auto max-w-[270px] sm:max-w-[290px]">
          <IPhoneFrame src={item.screenshotUrl} alt={item.screenshotAlt} />
        </div>
      )}
    </motion.div>
  );
};

export const PlatformShowcase: React.FC<Props> = ({ onDownloadNotify }) => {
  const [macViewMode, setMacViewMode] = useState<'combined' | 'notch'>('combined');

  return (
    <section id="showcase" className="relative bg-canvas py-24 sm:py-28 border-t border-hairline">
      <div className="mx-auto max-w-7xl px-4 sm:px-6 lg:px-8">
        <div className="mx-auto max-w-2xl text-center">
          <p className="text-xs font-semibold uppercase tracking-[0.18em] text-electric dark:text-cyanAccent">
            See ClipShare in Action
          </p>
          <h2 className="mt-3 text-3xl font-bold tracking-tight text-ink sm:text-4xl">
            Native craft on every screen.
          </h2>
          <p className="mt-4 text-base text-mutedInk leading-relaxed">
            Built separately for each platform’s native UI framework so discovery, clipboard
            syncing, and transfers feel at home everywhere.
          </p>
        </div>

        <div className="mt-16 space-y-24 lg:space-y-32">
          {PLATFORM_SHOWCASES.map((item, idx) => {
            const release = RELEASES[item.id];
            const isReversed = idx % 2 === 1;

            return (
              <motion.div
                key={item.id}
                initial={{ opacity: 0, y: 26 }}
                whileInView={{ opacity: 1, y: 0 }}
                viewport={{ once: true, amount: 0.16 }}
                transition={{ duration: 0.55 }}
                className="grid grid-cols-1 items-center gap-10 lg:grid-cols-12 lg:gap-12"
              >
                <div className={`lg:col-span-5 ${isReversed ? 'lg:order-2' : 'lg:order-1'}`}>
                  <div className="inline-flex items-center gap-2 rounded-full border border-hairline bg-surface px-3 py-1 text-xs font-medium text-mutedInk">
                    <span className="h-1.5 w-1.5 rounded-full bg-electric" />
                    <span>{item.eyebrow}</span>
                    <span className="opacity-25">·</span>
                    <span className="text-electric dark:text-cyanAccent font-semibold">{item.stackBadge}</span>
                  </div>

                  <h3 className="mt-4 text-2xl font-bold tracking-tight text-ink sm:text-3xl">
                    {item.name}: {item.headline}
                  </h3>
                  <p className="mt-4 text-sm sm:text-base leading-relaxed text-mutedInk">
                    {item.description}
                  </p>

                  <ul className="mt-6 space-y-3">
                    {item.highlights.map((hl) => (
                      <li key={hl} className="flex items-start gap-3 text-sm text-ink/90">
                        <span className="mt-0.5 flex h-5 w-5 shrink-0 items-center justify-center rounded-full bg-electric/15 text-electric ring-1 ring-electric/30">
                          <Check className="h-3.5 w-3.5" />
                        </span>
                        <span>{hl}</span>
                      </li>
                    ))}
                  </ul>

                  <div className="mt-8 flex flex-wrap items-center gap-3">
                    <button
                      type="button"
                      onClick={() => triggerReleaseDownload(release, undefined, onDownloadNotify)}
                      className="inline-flex items-center gap-2 rounded-xl bg-electric px-5 py-3 text-sm font-semibold text-white shadow-[0_8px_24px_rgba(37,99,235,0.28)] transition hover:opacity-90 active:scale-[0.98]"
                    >
                      <Download className="h-4 w-4" />
                      <span>{release.ctaLabel}</span>
                    </button>
                    <a
                      href="#download"
                      className="inline-flex items-center gap-1.5 rounded-xl border border-hairline bg-surface px-4 py-3 text-xs font-semibold text-mutedInk transition hover:text-ink hover:border-electric/40"
                    >
                      All formats &amp; specs
                    </a>
                  </div>
                </div>

                <div className={`lg:col-span-7 ${isReversed ? 'lg:order-1' : 'lg:order-2'}`}>
                  <ShowcaseVisualCard
                    item={item}
                    macViewMode={macViewMode}
                    setMacViewMode={setMacViewMode}
                  />
                </div>
              </motion.div>
            );
          })}
        </div>
      </div>
    </section>
  );
};
