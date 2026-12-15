import React from 'react';
import { motion } from 'framer-motion';
import { ArrowDownRight, Sparkles } from 'lucide-react';

export const FinalCTA: React.FC = () => {
  return (
    <section className="relative overflow-hidden bg-canvas py-24 sm:py-28 border-t border-hairline">
      <div className="pointer-events-none absolute left-1/2 top-1/2 h-[380px] w-[700px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-electric/15 blur-[130px]" />

      <div className="relative z-10 mx-auto max-w-4xl px-4 sm:px-6 lg:px-8 text-center">
        <motion.div
          initial={{ opacity: 0, y: 20 }}
          whileInView={{ opacity: 1, y: 0 }}
          viewport={{ once: true, amount: 0.25 }}
          transition={{ duration: 0.5 }}
          className="surface-glass rounded-3xl px-6 py-12 sm:px-12 sm:py-16"
        >
          <img
            src="/assets/logo/nearbind-icon.png"
            alt="NearBind icon"
            className="mx-auto h-14 w-14 rounded-2xl shadow-lg ring-1 ring-hairline"
          />
          <h2 className="mt-6 text-3xl font-bold tracking-tight text-ink sm:text-4xl lg:text-5xl">
            Your devices are ready. Are you?
          </h2>
          <p className="mx-auto mt-4 max-w-xl text-base leading-relaxed text-mutedInk">
            Bring your devices together with NearBind. Download the application and experience
            trusted sharing between Windows and Android over your local Wi-Fi.
          </p>

          <div className="mt-8 flex flex-col sm:flex-row items-center justify-center gap-3.5">
            <a
              href="#download"
              className="inline-flex w-full sm:w-auto items-center justify-center gap-2 rounded-xl bg-electric px-7 py-3.5 text-sm font-semibold text-white shadow-[0_10px_32px_rgba(37,99,235,0.34)] transition hover:opacity-90 active:scale-[0.98]"
            >
              <span>Get NearBind</span>
              <ArrowDownRight className="h-4 w-4" />
            </a>
            <a
              href="#signal-canvas"
              className="inline-flex w-full sm:w-auto items-center justify-center gap-2 rounded-xl border border-hairline bg-elevated px-7 py-3.5 text-sm font-semibold text-ink transition hover:border-electric/40"
            >
              <Sparkles className="h-4 w-4 text-electric dark:text-cyanAccent" />
              <span>See the Phase 1 workflow</span>
            </a>
          </div>
        </motion.div>
      </div>
    </section>
  );
};
