import React, { useState } from 'react';
import { AnimatePresence, motion } from 'framer-motion';
import {
  ClipboardCheck,
  Music2,
  PhoneIncoming,
  PlayCircle,
  Send,
  Sparkles,
} from 'lucide-react';

type NotchDemoMode = 'gif' | 'collapsed' | 'clipboard' | 'call' | 'expanded';

const MODES: { id: NotchDemoMode; label: string; icon: React.ReactNode }[] = [
  { id: 'gif', label: 'Motion Loop', icon: <PlayCircle className="h-3.5 w-3.5" /> },
  { id: 'clipboard', label: 'Clipboard Peek', icon: <ClipboardCheck className="h-3.5 w-3.5" /> },
  { id: 'call', label: 'Live Call', icon: <PhoneIncoming className="h-3.5 w-3.5" /> },
  { id: 'expanded', label: 'Expanded HUD', icon: <Music2 className="h-3.5 w-3.5" /> },
  { id: 'collapsed', label: 'Compact Ears', icon: <Sparkles className="h-3.5 w-3.5" /> },
];

export const InteractiveNotchStudio: React.FC = () => {
  const [mode, setMode] = useState<NotchDemoMode>('gif');

  return (
    <section
      id="notch-studio"
      className="relative bg-elevated/60 py-20 sm:py-24 border-t border-hairline"
    >
      <div className="mx-auto max-w-6xl px-4 sm:px-6 lg:px-8">
        <div className="mx-auto max-w-2xl text-center">
          <div className="inline-flex items-center gap-2 rounded-full border border-electric/25 bg-electric/10 px-3.5 py-1 text-xs font-semibold text-electric dark:text-cyanAccent">
            <Sparkles className="h-3.5 w-3.5" />
            <span>Interactive Dynamic Notch HUD</span>
          </div>
          <h2 className="mt-4 text-3xl font-bold tracking-tight text-ink sm:text-4xl">
            Built around the hardware notch. Alive with spring physics.
          </h2>
          <p className="mt-3 text-base text-mutedInk leading-relaxed">
            Click through real states of the ClipShare macOS &amp; Windows Notch HUD or watch the
            live morphing animation below.
          </p>
        </div>

        {/* Interactive Mode Pill Bar with Framer layoutId */}
        <div className="mt-9 flex justify-center">
          <div className="surface-glass inline-flex flex-wrap justify-center gap-1 rounded-2xl p-1.5">
            {MODES.map((m) => {
              const active = mode === m.id;
              return (
                <button
                  key={m.id}
                  type="button"
                  onClick={() => setMode(m.id)}
                  className={`relative inline-flex items-center gap-1.5 rounded-xl px-3.5 py-2 text-xs font-semibold transition-colors ${
                    active ? 'text-white' : 'text-mutedInk hover:text-ink'
                  }`}
                >
                  {active && (
                    <motion.span
                      layoutId="notch-studio-tab"
                      transition={{ type: 'spring', stiffness: 420, damping: 32 }}
                      className="absolute inset-0 rounded-xl bg-electric shadow-[0_6px_18px_rgba(37,99,235,0.38)]"
                    />
                  )}
                  <span className="relative z-10 flex items-center gap-1.5">
                    {m.icon}
                    {m.label}
                  </span>
                </button>
              );
            })}
          </div>
        </div>

        {/* Stage */}
        <div className="mt-8 overflow-hidden rounded-3xl border border-white/10 bg-[#080B14] shadow-[0_32px_90px_-18px_rgba(8,11,20,0.45)] dark:shadow-[0_32px_90px_-18px_rgba(0,0,0,0.85)]">
          {/* Simulated Mac Menu Bar */}
          <div className="flex h-9 items-center justify-between border-b border-white/[0.06] bg-[#0D1323] px-5 text-[11px] font-medium text-white/75">
            <div className="flex items-center gap-4">
              <span className="font-bold text-white">ClipShare</span>
              <span className="hidden sm:inline text-white/55">File</span>
              <span className="hidden sm:inline text-white/55">Sync</span>
              <span className="hidden sm:inline text-white/55">Notch</span>
            </div>
            <div className="flex items-center gap-3 font-mono text-[10px] text-cyanAccent">
              <span>Wi-Fi · 3 Peers</span>
            </div>
          </div>

          <div className="relative flex min-h-[290px] sm:min-h-[320px] flex-col items-center justify-start pt-0 px-4 pb-8">
            <AnimatePresence mode="wait">
              {mode === 'gif' ? (
                <motion.div
                  key="gif"
                  initial={{ opacity: 0, scale: 0.97 }}
                  animate={{ opacity: 1, scale: 1 }}
                  exit={{ opacity: 0, scale: 0.97 }}
                  transition={{ duration: 0.28 }}
                  className="flex w-full flex-col items-center pt-3"
                >
                  <img
                    src="/assets/animations/notch-sync-demo.gif"
                    alt="Animated demonstration of ClipShare Liquid Glass Dynamic Notch expanding for clipboard sync and media playback"
                    className="w-full max-w-[680px] rounded-2xl border border-white/10 shadow-2xl"
                  />
                  <p className="mt-3 text-center text-xs text-mutedGrey">
                    Animated loop: compact bezel ears smoothly expanding for live clipboard drops &amp; playback controls.
                  </p>
                </motion.div>
              ) : (
                <motion.div
                  key="interactive-hud"
                  initial={{ opacity: 0 }}
                  animate={{ opacity: 1 }}
                  exit={{ opacity: 0 }}
                  className="flex w-full flex-col items-center"
                >
                  <motion.div
                    layout
                    transition={{ type: 'spring', stiffness: 360, damping: 30 }}
                    className={`relative overflow-hidden border-x border-b border-white/15 bg-[#090d18]/95 text-white shadow-[0_24px_60px_rgba(0,0,0,0.85)] backdrop-blur-2xl ${
                      mode === 'collapsed'
                        ? 'w-[228px] rounded-b-2xl px-4 py-2'
                        : mode === 'expanded'
                        ? 'w-full max-w-[540px] rounded-b-[26px] px-5 pt-2 pb-5'
                        : 'w-full max-w-[468px] rounded-b-[22px] px-5 pt-2 pb-4'
                    }`}
                  >
                    {/* Top Bezel Header */}
                    <div className="flex h-7 items-center justify-between gap-2">
                      <div className="flex items-center gap-2">
                        <span className="h-2 w-2 rounded-full bg-emerald-400 shadow-[0_0_8px_#34d399]" />
                        {mode !== 'collapsed' && (
                          <span className="text-[11px] font-semibold text-white/90">
                            ClipShare
                          </span>
                        )}
                      </div>
                      <div className="h-4 w-24 rounded-md bg-black ring-1 ring-white/10" />
                      <div className="flex items-center gap-1.5">
                        <span className="text-[10px] font-bold text-emerald-400">
                          {mode === 'collapsed' ? '3' : '3 online'}
                        </span>
                      </div>
                    </div>

                    {mode === 'clipboard' && (
                      <motion.div
                        initial={{ opacity: 0, y: -6 }}
                        animate={{ opacity: 1, y: 0 }}
                        className="mt-3 flex items-center justify-between gap-3 rounded-xl border border-cyanAccent/30 bg-cyanAccent/10 px-3.5 py-2.5"
                      >
                        <div className="min-w-0">
                          <div className="text-[10px] font-bold uppercase tracking-wider text-cyanAccent">
                            Clipboard Synced · Pixel 9 Pro
                          </div>
                          <div className="truncate text-xs font-semibold text-white">
                            &quot;Release Notes v1.0.0 — Ready across devices&quot;
                          </div>
                        </div>
                        <button
                          type="button"
                          onClick={() => setMode('expanded')}
                          className="shrink-0 rounded-full bg-electric px-3 py-1 text-[11px] font-semibold text-white"
                        >
                          Open HUD
                        </button>
                      </motion.div>
                    )}

                    {mode === 'call' && (
                      <motion.div
                        initial={{ opacity: 0, y: -6 }}
                        animate={{ opacity: 1, y: 0 }}
                        className="mt-3 rounded-xl border border-emerald-400/35 bg-emerald-500/12 px-3.5 py-2.5"
                      >
                        <div className="flex items-center justify-between gap-2">
                          <div>
                            <div className="text-xs font-bold text-white">Incoming Phone Call</div>
                            <div className="text-[11px] text-white/70">SIM Call · Connected Phone</div>
                          </div>
                          <span className="rounded-full bg-emerald-400/20 px-2.5 py-0.5 text-[10px] font-bold text-emerald-300">
                            Ringing
                          </span>
                        </div>
                        <div className="mt-2.5 flex items-center gap-2">
                          <span className="rounded-full bg-emerald-500 px-3 py-1 text-[10px] font-semibold text-white">
                            Answer
                          </span>
                          <span className="rounded-full bg-white/15 px-3 py-1 text-[10px] font-semibold text-white">
                            Mute Ringer
                          </span>
                          <span className="rounded-full bg-rose-500 px-3 py-1 text-[10px] font-semibold text-white">
                            Decline
                          </span>
                        </div>
                      </motion.div>
                    )}

                    {mode === 'expanded' && (
                      <motion.div
                        initial={{ opacity: 0, y: -6 }}
                        animate={{ opacity: 1, y: 0 }}
                        className="mt-3 grid grid-cols-1 sm:grid-cols-2 gap-3"
                      >
                        <div className="rounded-xl border border-white/10 bg-white/[0.05] p-3">
                          <div className="flex items-center gap-2.5">
                            <div className="flex h-9 w-9 items-center justify-center rounded-lg bg-electric/25 text-cyanAccent">
                              <Music2 className="h-4 w-4" />
                            </div>
                            <div className="min-w-0">
                              <div className="truncate text-xs font-bold">Midnight City</div>
                              <div className="truncate text-[10px] text-white/60">M83 · Spotify</div>
                            </div>
                          </div>
                          <div className="mt-3 h-1.5 w-full overflow-hidden rounded-full bg-white/15">
                            <motion.div
                              animate={{ width: ['38%', '76%', '38%'] }}
                              transition={{ repeat: Infinity, duration: 5, ease: 'easeInOut' }}
                              className="h-full rounded-full bg-cyanAccent"
                            />
                          </div>
                        </div>

                        <div className="flex flex-col justify-between rounded-xl border border-white/10 bg-white/[0.05] p-3">
                          <div>
                            <div className="text-[10px] font-bold uppercase tracking-wider text-electric">
                              Quick Drop &amp; Clipboard
                            </div>
                            <div className="mt-1 truncate text-xs text-white/85">
                              Design_Brief.pdf ready to beam
                            </div>
                          </div>
                          <div className="mt-3 flex gap-2">
                            <span className="inline-flex flex-1 items-center justify-center gap-1 rounded-lg bg-electric py-1.5 text-[10px] font-semibold text-white">
                              <ClipboardCheck className="h-3 w-3" /> Sync Clip
                            </span>
                            <span className="inline-flex flex-1 items-center justify-center gap-1 rounded-lg bg-white/12 py-1.5 text-[10px] font-semibold text-white">
                              <Send className="h-3 w-3" /> Send File
                            </span>
                          </div>
                        </div>
                      </motion.div>
                    )}
                  </motion.div>

                  <p className="mt-5 text-center text-xs text-mutedGrey">
                    Real-time state preview of how ClipShare morphs inside your screen’s top bezel.
                  </p>
                </motion.div>
              )}
            </AnimatePresence>
          </div>
        </div>
      </div>
    </section>
  );
};
