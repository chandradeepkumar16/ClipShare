import React, { useState } from 'react';
import { motion, useMotionValue, useSpring, useTransform } from 'framer-motion';
import { ArrowDownRight, ArrowRight, CheckCircle2, Sparkles, Wifi } from 'lucide-react';
import { AndroidPhoneFrame, IPhoneFrame, MacBookFrame, WindowsLaptopFrame } from './DeviceFrames';

export const Hero: React.FC = () => {
  const [hoveredStage, setHoveredStage] = useState(false);
  const mouseX = useMotionValue(0);
  const mouseY = useMotionValue(0);

  const springX = useSpring(mouseX, { stiffness: 120, damping: 20 });
  const springY = useSpring(mouseY, { stiffness: 120, damping: 20 });
  const rotateY = useTransform(springX, [-0.5, 0.5], [-2.5, 2.5]);
  const rotateX = useTransform(springY, [-0.5, 0.5], [2, -2]);

  const handleMouseMove = (e: React.MouseEvent<HTMLDivElement>) => {
    const rect = e.currentTarget.getBoundingClientRect();
    const x = (e.clientX - rect.left) / rect.width - 0.5;
    const y = (e.clientY - rect.top) / rect.height - 0.5;
    mouseX.set(x);
    mouseY.set(y);
  };

  const handleMouseLeave = () => {
    setHoveredStage(false);
    mouseX.set(0);
    mouseY.set(0);
  };

  return (
    <section
      id="home"
      className="relative overflow-hidden bg-canvas pt-24 pb-16 sm:pt-32 sm:pb-24 lg:pt-36 lg:pb-28"
    >
      {/* Dynamic Atmospheric Canvas */}
      <div className="pointer-events-none absolute inset-0 bg-grid-subtle opacity-70 [mask-image:radial-gradient(ellipse_at_center,black_28%,transparent_76%)]" />
      <motion.div
        animate={{ scale: [1, 1.07, 1], opacity: [0.65, 0.9, 0.65] }}
        transition={{ repeat: Infinity, duration: 9, ease: 'easeInOut' }}
        className="pointer-events-none absolute left-1/2 top-10 -z-0 h-[460px] w-[820px] -translate-x-1/2 rounded-full bg-electric/[0.13] blur-[140px]"
      />
      <motion.div
        animate={{ x: [-12, 16, -12], opacity: [0.5, 0.8, 0.5] }}
        transition={{ repeat: Infinity, duration: 11, ease: 'easeInOut' }}
        className="pointer-events-none absolute right-[10%] top-40 -z-0 h-[340px] w-[380px] rounded-full bg-cyanAccent/[0.11] blur-[120px]"
      />

      <div className="relative z-10 mx-auto max-w-7xl px-4 sm:px-6 lg:px-8">
        <div className="mx-auto max-w-3xl text-center">
          <motion.div
            initial={{ opacity: 0, y: 12 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.45 }}
            className="inline-flex items-center gap-2 rounded-full border border-electric/30 bg-electric/10 px-4 py-1.5 text-xs font-semibold tracking-wide text-electric dark:text-cyanAccent"
          >
            <Wifi className="h-3.5 w-3.5" />
            <span>Cross-platform sharing · Local Wi-Fi sync</span>
          </motion.div>

          <motion.h1
            initial={{ opacity: 0, y: 18 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.58, delay: 0.08, ease: [0.16, 1, 0.3, 1] }}
            className="mt-6 text-[clamp(2.25rem,9.5vw,3rem)] leading-[1.12] font-bold tracking-tight text-ink sm:text-5xl lg:text-6xl lg:leading-[1.06]"
          >
            Everything you copy.{' '}
            <span className="hero-prism bg-gradient-to-r from-electric via-cyanAccent to-violetAccent bg-clip-text text-transparent">
              Every device you use.
            </span>
          </motion.h1>

          <motion.p
            initial={{ opacity: 0, y: 16 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.58, delay: 0.16, ease: [0.16, 1, 0.3, 1] }}
            className="mx-auto mt-6 max-w-2xl text-base leading-relaxed text-mutedInk sm:text-lg"
          >
            Share text, images and files seamlessly between your devices. Discover nearby
            devices, transfer instantly and stay connected through one beautifully designed
            cross-platform experience.
          </motion.p>

          <motion.div
            initial={{ opacity: 0, y: 16 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.55, delay: 0.24 }}
            className="mt-8 flex flex-col sm:flex-row items-center justify-center gap-3.5"
          >
            <a
              href="#download"
              className="signal-primary-cta group inline-flex w-full sm:w-auto items-center justify-center gap-2 rounded-xl bg-electric px-7 py-3.5 text-sm font-semibold text-white shadow-[0_12px_34px_rgba(37,99,235,0.34)] transition hover:opacity-95 active:scale-[0.98]"
            >
              <span>Download NearBind</span>
              <ArrowDownRight className="h-4 w-4 transition-transform group-hover:translate-x-0.5 group-hover:translate-y-0.5" />
            </a>
            <a
              href="#signal-canvas"
              className="inline-flex w-full sm:w-auto items-center justify-center gap-2 rounded-xl border border-hairline bg-surface px-7 py-3.5 text-sm font-semibold text-ink shadow-sm transition hover:border-electric/40 hover:bg-elevated"
            >
              <span>Explore the connection</span>
              <ArrowRight className="h-4 w-4 text-electric dark:text-cyanAccent" />
            </a>
          </motion.div>

          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            transition={{ duration: 0.6, delay: 0.34 }}
            className="mt-6 flex flex-wrap items-center justify-center gap-x-6 gap-y-2 text-center text-xs text-mutedInk"
          >
            <span>Built for your devices. Designed for seamless sharing.</span>
            <span className="hidden sm:inline opacity-30">•</span>
            <span className="inline-flex items-center gap-1.5 font-medium text-ink">
              <CheckCircle2 className="h-3.5 w-3.5 text-electric dark:text-cyanAccent" />
              Windows · macOS · Android · iOS
            </span>
          </motion.div>
        </div>

        {/* Hero 4-Device Floating Perspective Stage */}
        <motion.div
          initial={{ opacity: 0, y: 28, scale: 0.98 }}
          animate={{ opacity: 1, y: 0, scale: 1 }}
          transition={{ duration: 0.78, delay: 0.28, ease: [0.16, 1, 0.3, 1] }}
          onMouseEnter={() => setHoveredStage(true)}
          onMouseMove={handleMouseMove}
          onMouseLeave={handleMouseLeave}
          style={{ perspective: 1400 }}
          className="relative mx-auto mt-10 max-w-6xl sm:mt-14"
        >
          <motion.div style={{ rotateX, rotateY }} className="relative">
            {/* Connectivity Arcs (Desktop) */}
            <svg
              aria-hidden="true"
              viewBox="0 0 1100 440"
              className="pointer-events-none absolute inset-0 hidden lg:block h-full w-full"
            >
              <defs>
                <linearGradient id="heroSyncGradient" x1="0%" y1="0%" x2="100%" y2="0%">
                  <stop offset="0%" stopColor="#4F8CFF" stopOpacity="0.2" />
                  <stop offset="50%" stopColor="#35D6E8" stopOpacity="0.85" />
                  <stop offset="100%" stopColor="#8B70FF" stopOpacity="0.25" />
                </linearGradient>
              </defs>
              <motion.path
                d="M 140 280 C 260 110, 380 115, 485 205"
                fill="none"
                stroke="url(#heroSyncGradient)"
                strokeWidth="2.2"
                strokeDasharray="6 6"
                animate={{ strokeDashoffset: [0, -24] }}
                transition={{ repeat: Infinity, duration: hoveredStage ? 1.4 : 2.2, ease: 'linear' }}
              />
              <motion.path
                d="M 625 190 C 760 105, 865 125, 960 245"
                fill="none"
                stroke="url(#heroSyncGradient)"
                strokeWidth="2.2"
                strokeDasharray="6 6"
                animate={{ strokeDashoffset: [0, 24] }}
                transition={{ repeat: Infinity, duration: hoveredStage ? 1.5 : 2.5, ease: 'linear' }}
              />
            </svg>

            <p className="mb-4 text-center text-xs font-medium text-mutedInk lg:hidden">Swipe to explore all four devices <span aria-hidden="true">→</span></p>
            <div className="hero-device-gallery relative grid grid-cols-[repeat(4,minmax(78%,1fr))] items-center gap-3 overflow-x-auto px-1 pb-5 snap-x snap-mandatory sm:grid-cols-[repeat(4,minmax(52%,1fr))] sm:gap-4 lg:grid-cols-12 lg:items-end lg:gap-4 lg:overflow-visible lg:px-0 lg:pb-0">
              {/* Android */}
              <motion.div
                whileHover={{ y: -8, scale: 1.02 }}
                transition={{ type: 'spring', stiffness: 320, damping: 24 }}
                className="order-3 mx-auto w-full max-w-[220px] snap-center lg:order-1 lg:col-span-2 lg:max-w-none lg:-mr-6 lg:translate-y-4 z-20"
              >
                <div className="mb-2 flex items-center justify-center gap-1.5 text-[11px] font-medium text-mutedInk">
                  <span className="h-1.5 w-1.5 rounded-full bg-electric" />
                  Android APK
                </div>
                <AndroidPhoneFrame
                  src="/assets/screenshots/android/android-app.png"
                  alt="NearBind Android app displaying connected MacBook Pro and Windows workstation"
                  priority
                />
              </motion.div>

              {/* MacBook Centerpiece */}
              <motion.div
                whileHover={{ y: -6, scale: 1.015 }}
                transition={{ type: 'spring', stiffness: 300, damping: 25 }}
                className="order-1 mx-auto w-full max-w-[640px] snap-center lg:order-2 lg:col-span-5 lg:max-w-none z-30"
              >
                <div className="mb-2 flex items-center justify-center gap-2 text-xs font-semibold text-ink">
                  <Sparkles className="h-3.5 w-3.5 text-electric dark:text-cyanAccent" />
                  macOS · Desktop & Dynamic Notch
                </div>
                <MacBookFrame
                  src="/assets/screenshots/macos/macos-dashboard.jpg"
                  alt="NearBind macOS Dynamic Island dashboard interface"
                  priority
                />
              </motion.div>

              {/* Windows */}
              <motion.div
                whileHover={{ y: -6, scale: 1.015 }}
                transition={{ type: 'spring', stiffness: 300, damping: 25 }}
                className="order-2 w-full snap-center lg:order-3 lg:col-span-3 lg:-ml-4 z-20 lg:translate-y-2"
              >
                <div className="mb-2 flex items-center justify-center gap-1.5 text-[11px] font-medium text-mutedInk">
                  <span className="h-1.5 w-1.5 rounded-full bg-cyanAccent" />
                  Windows Companion
                </div>
                <WindowsLaptopFrame
                  src="/assets/screenshots/windows/windows-dashboard.png"
                  alt="NearBind Windows desktop companion interface"
                  priority
                />
              </motion.div>

              {/* iPhone */}
              <motion.div
                whileHover={{ y: -8, scale: 1.02 }}
                transition={{ type: 'spring', stiffness: 320, damping: 24 }}
                className="order-4 mx-auto w-full max-w-[220px] snap-center lg:order-4 lg:col-span-2 lg:max-w-none lg:-ml-5 lg:translate-y-5 z-20"
              >
                <div className="mb-2 flex items-center justify-center gap-1.5 text-[11px] font-medium text-mutedInk">
                  <span className="h-1.5 w-1.5 rounded-full bg-violetAccent" />
                  iPhone · SwiftUI
                </div>
                <IPhoneFrame
                  src="/assets/screenshots/ios/ios-app.png"
                  alt="NearBind iOS interface running on iPhone"
                  priority
                />
              </motion.div>
            </div>
          </motion.div>

          {/* Floating Telemetry Pill */}
          <div className="surface-glass mx-auto mt-5 flex max-w-2xl flex-wrap items-center justify-center gap-2 rounded-2xl px-4 py-3 text-center text-xs text-mutedInk sm:mt-10 sm:gap-3 sm:px-5">
            <span className="inline-flex items-center gap-2 font-semibold text-ink">
              <span className="relative flex h-2 w-2">
                <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-cyanAccent opacity-75" />
                <span className="relative inline-flex h-2 w-2 rounded-full bg-cyanAccent" />
              </span>
              NearBind local discovery
            </span>
            <span className="opacity-25">|</span>
            <span>Port 52520 · Direct LAN Transfers</span>
            <span className="opacity-25">|</span>
            <span>No Cloud Account Required</span>
          </div>
        </motion.div>
      </div>
    </section>
  );
};
