import React from 'react';
import { motion } from 'framer-motion';
import { Check, Laptop, Minus, Smartphone, Sparkles } from 'lucide-react';
import { COMPATIBILITY_MATRIX, type SupportState } from '../config/platforms';
import { RELEASE_LIST, type PlatformReleaseConfig } from '../config/releases';
import type { DownloadToastState } from '../utils/download';
import { triggerReleaseDownload } from '../utils/download';

interface Props {
  onDownloadNotify: (toast: DownloadToastState) => void;
}

const PlatformGlyph: React.FC<{ id: PlatformReleaseConfig['id'] }> = ({ id }) => {
  switch (id) {
    case 'macos':
    case 'windows':
      return <Laptop className="h-5 w-5" />;
    case 'android':
    case 'ios':
      return <Smartphone className="h-5 w-5" />;
  }
};

const badgeTone = (availability: PlatformReleaseConfig['availability']) => {
  switch (availability) {
    case 'available':
      return 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300 ring-1 ring-emerald-500/30';
    case 'preview':
      return 'bg-amber-500/15 text-amber-700 dark:text-amber-300 ring-1 ring-amber-500/30';
    case 'coming-soon':
    case 'unavailable':
      return 'bg-violetAccent/15 text-violetAccent ring-1 ring-violetAccent/30';
  }
};

const renderSupportPill = (cell: { state: SupportState; label: string }) => {
  if (cell.state === 'supported') {
    return (
      <span className="inline-flex items-center gap-1.5 rounded-full bg-emerald-500/12 px-2.5 py-1 text-xs font-medium text-emerald-700 dark:text-emerald-300">
        <Check className="h-3.5 w-3.5" />
        {cell.label}
      </span>
    );
  }
  if (cell.state === 'partial') {
    return (
      <span className="inline-flex items-center gap-1.5 rounded-full bg-cyanAccent/12 px-2.5 py-1 text-xs font-medium text-cyanAccent">
        <Sparkles className="h-3 w-3" />
        {cell.label}
      </span>
    );
  }
  return (
    <span className="inline-flex items-center gap-1 rounded-full bg-elevated px-2.5 py-1 text-xs font-medium text-mutedInk">
      <Minus className="h-3 w-3" />
      {cell.label}
    </span>
  );
};

export const PlatformCompatibility: React.FC<Props> = ({ onDownloadNotify }) => {
  return (
    <section id="platforms" className="relative bg-elevated/45 py-24 sm:py-28 border-t border-hairline">
      <div className="mx-auto max-w-7xl px-4 sm:px-6 lg:px-8">
        <div className="mx-auto max-w-2xl text-center">
          <p className="text-xs font-semibold uppercase tracking-[0.18em] text-electric dark:text-cyanAccent">
            Platform Matrix
          </p>
          <h2 className="mt-3 text-3xl font-bold tracking-tight text-ink sm:text-4xl">
            Phase 1, ready on Windows and Android.
          </h2>
          <p className="mt-4 text-base text-mutedInk">
            Verified feature support for the Windows and Android release; macOS and iOS remain on
            their existing coming-soon track.
          </p>
        </div>

        <div className="mt-14 grid grid-cols-1 gap-5 sm:grid-cols-2 lg:grid-cols-4">
          {RELEASE_LIST.map((rel, i) => {
            const hasDownload = Boolean(rel.downloadUrl);
            return (
              <motion.div
                key={rel.id}
                initial={{ opacity: 0, y: 16 }}
                whileInView={{ opacity: 1, y: 0 }}
                viewport={{ once: true, amount: 0.15 }}
                transition={{ duration: 0.4, delay: i * 0.05 }}
                className="surface-glass flex flex-col justify-between rounded-2xl p-6 transition hover:border-electric/35"
              >
                <div>
                  <div className="flex items-center justify-between gap-2">
                    <div className="inline-flex h-10 w-10 items-center justify-center rounded-xl bg-electric/15 text-electric ring-1 ring-electric/30">
                      <PlatformGlyph id={rel.id} />
                    </div>
                    <span
                      className={`rounded-full px-2.5 py-1 text-[11px] font-semibold ${badgeTone(
                        rel.availability
                      )}`}
                    >
                      {rel.availabilityLabel}
                    </span>
                  </div>

                  <h3 className="mt-5 text-lg font-bold text-ink">{rel.name}</h3>
                  <p className="mt-1 text-xs font-mono text-mutedInk">{rel.minOsVersion}</p>
                  <p className="mt-3 text-sm leading-relaxed text-mutedInk">
                    {rel.distributionNote}
                  </p>
                </div>

                <div className="mt-6 pt-4 border-t border-hairline">
                  {hasDownload ? (
                    <button
                      type="button"
                      onClick={() => triggerReleaseDownload(rel, undefined, onDownloadNotify)}
                      className={`w-full rounded-xl px-4 py-2.5 text-sm font-semibold transition ${
                        rel.availability === 'available'
                          ? 'bg-electric text-white hover:opacity-90'
                          : 'border border-electric/35 bg-electric/10 text-electric dark:text-cyanAccent hover:bg-electric/15'
                      }`}
                    >
                      {rel.ctaLabel}
                    </button>
                  ) : (
                    <a
                      href="#download"
                      className="block w-full rounded-xl border border-hairline bg-elevated px-4 py-2.5 text-center text-sm font-semibold text-ink transition hover:border-electric/40"
                    >
                      View Details
                    </a>
                  )}
                </div>
              </motion.div>
            );
          })}
        </div>

        {/* Compatibility Matrix */}
        <div className="surface-glass mt-12 overflow-hidden rounded-2xl">
          <div className="border-b border-hairline px-6 py-4 flex flex-wrap items-center justify-between gap-2">
            <div>
              <h3 className="text-base font-bold text-ink">
                Verified Feature Compatibility Matrix
              </h3>
              <p className="text-xs text-mutedInk">
                Phase 1 verification for the Windows and Android apps.
              </p>
            </div>
            <span className="text-[11px] font-mono text-electric dark:text-cyanAccent font-semibold">
              Protocol v1 · /api/ping + ECDH
            </span>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full min-w-[740px] text-left border-collapse">
              <thead>
                <tr className="border-b border-hairline bg-elevated/70 text-xs font-semibold uppercase tracking-wider text-mutedInk">
                  <th className="px-6 py-3.5">Capability</th>
                  <th className="px-4 py-3.5">macOS</th>
                  <th className="px-4 py-3.5">Windows</th>
                  <th className="px-4 py-3.5">Android</th>
                  <th className="px-4 py-3.5">iOS</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-hairline text-sm">
                {COMPATIBILITY_MATRIX.map((row) => (
                  <tr key={row.capability} className="hover:bg-elevated/45 transition-colors">
                    <td className="px-6 py-4">
                      <div className="font-semibold text-ink">{row.capability}</div>
                      <div className="mt-0.5 text-xs text-mutedInk">{row.detail}</div>
                    </td>
                    <td className="px-4 py-4">{renderSupportPill(row.macos)}</td>
                    <td className="px-4 py-4">{renderSupportPill(row.windows)}</td>
                    <td className="px-4 py-4">{renderSupportPill(row.android)}</td>
                    <td className="px-4 py-4">{renderSupportPill(row.ios)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </section>
  );
};
