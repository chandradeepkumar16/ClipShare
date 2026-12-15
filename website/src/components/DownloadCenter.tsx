import React, { useMemo, useState } from 'react';
import { motion } from 'framer-motion';
import {
  CheckCircle2,
  Clock,
  Download,
  HardDriveDownload,
  HelpCircle,
  Laptop,
  Package,
  Smartphone,
} from 'lucide-react';
import { RELEASE_LIST, type PlatformId } from '../config/releases';
import type { DownloadToastState } from '../utils/download';
import { triggerReleaseDownload } from '../utils/download';

interface Props {
  onDownloadNotify: (toast: DownloadToastState) => void;
}

function detectVisitorPlatform(): PlatformId {
  if (typeof navigator === 'undefined') return 'windows';
  const ua = navigator.userAgent.toLowerCase();
  if (/iphone|ipad|ipod/.test(ua)) return 'ios';
  if (/android/.test(ua)) return 'android';
  if (/windows/.test(ua)) return 'windows';
  return 'windows';
}

export const DownloadCenter: React.FC<Props> = ({ onDownloadNotify }) => {
  const detectedPlatform = useMemo(() => detectVisitorPlatform(), []);
  const [expandedNotes, setExpandedNotes] = useState<Record<string, boolean>>({});

  return (
    <section id="download" className="relative overflow-hidden bg-canvas py-16 sm:py-28 border-t border-hairline">
      <div className="pointer-events-none absolute left-1/2 top-20 h-[360px] w-[720px] -translate-x-1/2 rounded-full bg-electric/[0.08] blur-[130px]" />

      <div className="relative z-10 mx-auto max-w-7xl px-4 sm:px-6 lg:px-8">
        <div className="mx-auto max-w-2xl text-center">
          <div className="inline-flex items-center gap-2 rounded-full border border-electric/30 bg-electric/10 px-3.5 py-1 text-xs font-semibold text-electric dark:text-cyanAccent">
            <HardDriveDownload className="h-3.5 w-3.5" />
            <span>Download Center</span>
          </div>
          <h2 className="mt-4 text-3xl font-bold tracking-tight text-ink sm:text-4xl">
            Bring NearBind to your devices.
          </h2>
          <p className="mt-4 text-base text-mutedInk leading-relaxed">
            Android and Windows are ready. iOS and macOS are on their way.
          </p>
        </div>

        <div className="mt-9 grid grid-cols-1 gap-5 sm:mt-14 sm:gap-6 lg:grid-cols-2">
          {RELEASE_LIST.map((release, index) => {
            const isRecommended = release.id === detectedPlatform;
            const hasArtifact = Boolean(release.downloadUrl);
            const showNotes = Boolean(expandedNotes[release.id]);

            return (
              <motion.div
                key={release.id}
                initial={{ opacity: 0, y: 18 }}
                whileInView={{ opacity: 1, y: 0 }}
                viewport={{ once: true, amount: 0.15 }}
                transition={{ duration: 0.42, delay: index * 0.05 }}
                className={`surface-glass relative min-w-0 flex flex-col justify-between rounded-3xl p-5 sm:p-8 transition ${
                  isRecommended
                    ? 'border-electric/55 shadow-[0_24px_70px_-14px_rgba(37,99,235,0.22)]'
                    : 'hover:border-electric/35'
                }`}
              >
                <div>
                  {/* Card Header */}
                    <div className="flex min-w-0 flex-wrap items-start justify-between gap-3">
                    <div className="flex min-w-0 items-center gap-3.5">
                      <div
                        className={`flex h-12 w-12 items-center justify-center rounded-2xl ${
                          release.availability === 'available'
                            ? 'bg-electric/15 text-electric ring-1 ring-electric/35'
                            : 'bg-elevated text-electric dark:text-cyanAccent ring-1 ring-hairline'
                        }`}
                      >
                        {release.id === 'macos' || release.id === 'windows' ? (
                          <Laptop className="h-6 w-6" />
                        ) : (
                          <Smartphone className="h-6 w-6" />
                        )}
                      </div>
                      <div className="min-w-0">
                        <div className="flex items-center gap-2">
                          <h3 className="text-xl font-bold text-ink">{release.name}</h3>
                          {isRecommended && (
                            <span className="rounded-full bg-electric/15 px-2.5 py-0.5 text-[11px] font-semibold text-electric dark:text-cyanAccent ring-1 ring-electric/30">
                              Your OS
                            </span>
                          )}
                        </div>
                        <p className="text-xs text-mutedInk mt-0.5">
                          v{release.version} · {release.architecture}
                        </p>
                      </div>
                    </div>

                    <div className="flex max-w-full flex-col items-start gap-1.5 sm:items-end">
                      <span
                        className={`inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-xs font-semibold ${
                          release.availability === 'available'
                            ? 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300 ring-1 ring-emerald-500/30'
                            : 'bg-amber-500/15 text-amber-700 dark:text-amber-300 ring-1 ring-amber-500/30'
                        }`}
                      >
                        {release.availability === 'available' ? (
                          <CheckCircle2 className="h-3.5 w-3.5" />
                        ) : (
                          <Clock className="h-3.5 w-3.5" />
                        )}
                        {release.availabilityLabel}
                      </span>
                    </div>
                  </div>

                  {/* Release Metadata Grid */}
                  {release.availability === 'coming-soon' ? (
                    <div className="mt-6 flex min-h-[190px] flex-col items-center justify-center rounded-2xl border border-amber-300/20 bg-amber-200/[0.04] px-5 text-center">
                      <div className="nearbind-waiting-clock" role="img" aria-label="Coming soon" aria-hidden="true">
                        <span className="nearbind-clock-hand nearbind-clock-hour" />
                        <span className="nearbind-clock-hand nearbind-clock-minute" />
                        <span className="nearbind-clock-center" />
                      </div>
                    </div>
                  ) : (
                  <dl className="mt-6 grid grid-cols-2 sm:grid-cols-4 gap-3 rounded-2xl border border-hairline bg-elevated/70 p-4 text-xs">
                    <div className="col-span-2">
                      <dt className="text-mutedInk">Package File</dt>
                      <dd className="mt-1 font-mono font-semibold text-ink break-all">
                        {release.fileName || 'Unavailable'}
                      </dd>
                    </div>
                    <div>
                      <dt className="text-mutedInk">Size</dt>
                      <dd className="mt-1 font-semibold text-ink">{release.fileSize}</dd>
                    </div>
                    <div>
                      <dt className="text-mutedInk">Release Date</dt>
                      <dd className="mt-1 font-medium text-ink">{release.releaseDate}</dd>
                    </div>
                    <div className="col-span-2 sm:col-span-4 border-t border-hairline pt-2.5 flex flex-wrap items-center justify-between gap-2">
                      <dt className="text-mutedInk">Minimum OS</dt>
                      <dd className="font-medium text-ink text-right">{release.minOsVersion}</dd>
                    </div>
                  </dl>
                  )}

                  {release.availability !== 'coming-soon' && <p className="mt-4 text-sm leading-relaxed text-mutedInk">
                    {release.distributionNote}
                  </p>}

                  {release.availability !== 'coming-soon' && release.installHint && (
                    <div className="mt-3 rounded-xl border border-electric/25 bg-electric/[0.06] px-3.5 py-2.5 text-xs leading-relaxed text-ink/90">
                      <span className="font-semibold text-electric dark:text-cyanAccent">
                        Install note:{' '}
                      </span>
                      {release.installHint}
                    </div>
                  )}

                  {showNotes && (
                    <ul className="mt-4 space-y-1.5 rounded-xl border border-hairline bg-elevated/40 p-3.5 text-xs text-mutedInk">
                      {release.releaseNotes.map((note) => (
                        <li key={note} className="flex items-start gap-2">
                          <span className="mt-1.5 h-1 w-1 shrink-0 rounded-full bg-electric dark:bg-cyanAccent" />
                          <span>{note}</span>
                        </li>
                      ))}
                    </ul>
                  )}
                </div>

                {/* Primary & Secondary Actions */}
                <div className="mt-6 pt-5 border-t border-hairline">
                  <div className="flex flex-col items-stretch gap-2.5 sm:flex-row sm:flex-wrap sm:items-center sm:gap-3">
                    <button
                      type="button"
                      onClick={() =>
                        triggerReleaseDownload(release, undefined, onDownloadNotify)
                      }
                      disabled={!hasArtifact}
                      className={`inline-flex w-full min-w-0 items-center justify-center gap-2 rounded-xl px-4 py-3 text-sm font-semibold transition active:scale-[0.98] sm:w-auto sm:flex-1 sm:min-w-[200px] sm:px-5 ${
                        release.availability === 'available'
                          ? 'bg-electric text-white shadow-[0_8px_24px_rgba(37,99,235,0.28)] hover:opacity-90'
                          : 'border border-amber-400/55 bg-amber-300 text-amber-950 hover:bg-amber-200'
                      }`}
                    >
                      <Download className="h-4 w-4" />
                      <span>{release.ctaLabel}</span>
                      {release.fileName && (
                        <span className="rounded bg-black/15 dark:bg-white/15 px-1.5 py-0.5 font-mono text-[11px]">
                          {release.fileName.split('.').pop()?.toUpperCase()}
                        </span>
                      )}
                    </button>

                    <button
                      type="button"
                      onClick={() =>
                        setExpandedNotes((prev) => ({
                          ...prev,
                          [release.id]: !prev[release.id],
                        }))
                      }
                      className="inline-flex w-full items-center justify-center gap-1.5 rounded-xl border border-hairline bg-elevated/70 px-3.5 py-3 text-xs font-semibold text-mutedInk transition hover:text-ink hover:border-electric/40 sm:w-auto"
                    >
                      <HelpCircle className="h-3.5 w-3.5" />
                      <span>{showNotes ? 'Hide Notes' : 'What’s New'}</span>
                    </button>
                  </div>

                  {release.secondaryFormats && release.secondaryFormats.length > 0 && (
                    <div className="mt-3 flex flex-wrap items-center gap-2 text-xs">
                      <span className="inline-flex items-center gap-1 text-mutedInk">
                        <Package className="h-3.5 w-3.5" />
                        More formats:
                      </span>
                      {release.secondaryFormats.map((fmt) => (
                        <button
                          key={fmt.fileName}
                          type="button"
                          onClick={() => triggerReleaseDownload(release, fmt, onDownloadNotify)}
                          className="rounded-lg border border-hairline bg-elevated px-2.5 py-1 font-medium text-ink transition hover:border-electric/45 hover:bg-electric/10"
                        >
                          {fmt.label} ({fmt.fileSize})
                        </button>
                      ))}
                    </div>
                  )}
                </div>
              </motion.div>
            );
          })}
        </div>
        <p className="mt-6 text-center text-sm text-mutedInk">iPhone and Mac support is in the works. Follow NearBind for release updates.</p>
      </div>
    </section>
  );
};
