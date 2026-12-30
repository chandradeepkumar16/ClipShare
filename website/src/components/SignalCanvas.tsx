import { useState, type CSSProperties } from 'react';
import { AnimatePresence, motion, useReducedMotion } from 'framer-motion';
import { ArrowUpRight, Laptop, Monitor, Smartphone, Wifi } from 'lucide-react';

const devices = [
  { id: 'windows', name: 'Windows', icon: Monitor, note: 'Desktop companion', color: 'var(--accent-blue)' },
  { id: 'macos', name: 'macOS', icon: Laptop, note: 'Native Mac app', color: 'var(--accent-cyan)' },
  { id: 'android', name: 'Android', icon: Smartphone, note: 'Phone companion', color: 'var(--accent-violet)' },
  { id: 'ios', name: 'iOS', icon: Smartphone, note: 'iPhone preview', color: 'var(--accent-coral)' },
] as const;

const phases = [
  { number: '01', title: 'Connect everything', status: 'Introducing now', copy: 'Find your Windows, macOS, Android, and iOS devices on the same network. Pair once, then move copied text, photos, PDFs, and files between them in a moment.' },
  { number: '02', title: 'Stay in flow', status: 'Next', copy: 'The desktop notch brings nearby devices, incoming transfers, quick sends, and music controls into reach without pulling you away from your work.' },
  { number: '03', title: 'Feel every moment', status: 'Then', copy: 'See phone calls and notifications come alive in the notch. Spot who is calling, respond to call controls, and act on alerts while your phone stays beside you.' },
  { number: '04', title: 'Go beyond the screen', status: 'Later', copy: 'Bring a trusted phone screen to your desktop, show your computer on a phone, and take remote control when a task needs more than a glance.' },
] as const;

export function SignalCanvas() {
  const [selected, setSelected] = useState<(typeof devices)[number]['id']>('windows');
  const reduceMotion = useReducedMotion();
  const current = devices.find(device => device.id === selected) || devices[0];

  return (
    <section id="signal-canvas" className="signal-section relative overflow-hidden border-y border-hairline py-10 sm:py-14">
      <div className="pointer-events-none absolute inset-0 signal-grid" aria-hidden="true" />
      <div className="relative mx-auto max-w-7xl px-4 sm:px-6 lg:px-8">
        <motion.div initial={{ opacity: 0, y: 25 }} whileInView={{ opacity: 1, y: 0 }} viewport={{ once: true }} transition={{ duration: .7 }} className="max-w-2xl">
          <span className="signal-kicker"><span className="signal-kicker-dot" /> THE LOCAL CONSTELLATION</span>
          <h2 className="mt-5 text-[clamp(2rem,8vw,3rem)] font-bold tracking-tight leading-[1.08] text-ink sm:text-5xl">Four operating systems.<br /><span className="signal-gradient-text">One shared orbit.</span></h2>
          <p className="mt-5 max-w-xl text-base leading-relaxed text-mutedInk">Select a device to trace its path through your private Wi-Fi network. NearBind is built for Windows, macOS, Android, and iOS from the first release.</p>
        </motion.div>

        <div className="mt-7 grid items-stretch gap-5 sm:mt-9 sm:gap-6 lg:grid-cols-[minmax(0,1.25fr)_minmax(300px,.75fr)]">
          <div className="signal-panel relative h-full min-w-0 overflow-hidden rounded-[24px] p-4 sm:rounded-[32px] sm:p-7 lg:sticky lg:top-24">
            <div className="signal-panel-glow pointer-events-none" aria-hidden="true" />
            <div className="relative flex flex-wrap items-center justify-between gap-2 text-[10px] font-semibold uppercase tracking-[.12em] text-mutedInk sm:text-[11px] sm:tracking-[.2em]"><span>Local network / 52520</span><span className="flex items-center gap-2"><span className="signal-live-dot" /> Interactive preview</span></div>
            <div className="relative mx-auto mt-14 flex min-h-[390px] w-full max-w-xl flex-col items-center justify-center sm:mt-10 sm:min-h-[470px]">
              <div className="relative flex h-28 w-28 items-center justify-center rounded-full border border-cyanAccent/30 bg-cyanAccent/10 shadow-[0_0_70px_rgba(53,214,232,.22)]">
                <div className="signal-orbit absolute inset-[-34px] rounded-full border border-dashed border-cyanAccent/20" aria-hidden="true" />
                <div className="signal-orbit signal-orbit-reverse absolute inset-[-62px] rounded-full border border-cyanAccent/10" aria-hidden="true" />
                <Wifi className="h-9 w-9 text-cyanAccent" aria-hidden="true" />
              </div>
              <AnimatePresence mode="wait">
                <motion.div key={selected} initial={{ opacity: 0, y: 10, filter: 'blur(8px)' }} animate={{ opacity: 1, y: 0, filter: 'blur(0px)' }} exit={{ opacity: 0, y: -10, filter: 'blur(8px)' }} transition={{ duration: reduceMotion ? 0 : .34 }} className="mt-20 text-center">
                  <div className="text-xs font-semibold uppercase tracking-[.24em] text-cyanAccent">Ready to connect</div>
                  <div className="mt-2 text-2xl font-semibold text-ink">{current.name} <span className="text-mutedInk">↔ every device</span></div>
                  <p className="mt-2 text-sm text-mutedInk">{current.note} · Direct local sharing</p>
                </motion.div>
              </AnimatePresence>
              <div className="mt-7 grid w-full grid-cols-2 gap-2 sm:mt-8 sm:grid-cols-4 sm:gap-3" role="group" aria-label="Choose a platform">
                {devices.map(device => {
                  const Icon = device.icon;
                  return <button key={device.id} type="button" onClick={() => setSelected(device.id)} aria-pressed={selected === device.id} className={`signal-device group flex min-h-20 flex-col items-center justify-center gap-2 rounded-2xl p-3 text-sm font-semibold transition-transform duration-300 hover:-translate-y-1 sm:p-4 ${selected === device.id ? 'signal-device-active' : ''}`} style={{ '--device-color': device.color } as CSSProperties}>
                    <Icon className="h-6 w-6" aria-hidden="true" /><span>{device.name}</span>
                  </button>;
                })}
              </div>
            </div>
          </div>
          <div className="grid gap-2.5">
            {phases.map((phase, index) => <motion.div key={phase.number} initial={{ opacity: 0, x: 20 }} whileInView={{ opacity: 1, x: 0 }} viewport={{ once: true }} transition={{ duration: .55, delay: index * .12 }} className={`signal-phase rounded-3xl p-4 sm:p-5 ${index === 0 ? 'signal-phase-current' : ''}`}>
              <div className="flex items-start justify-between gap-4"><span className="font-mono text-3xl font-light text-mutedInk/60">{phase.number}</span><span className="rounded-full border border-hairline px-2.5 py-1 text-[10px] font-semibold uppercase tracking-widest text-mutedInk">{phase.status}</span></div>
              <div className="mt-2 flex items-center justify-between"><h3 className="text-xl font-semibold text-ink">{phase.title}</h3><ArrowUpRight className="h-4 w-4 text-cyanAccent" aria-hidden="true" /></div>
              <p className="mt-1.5 text-sm leading-relaxed text-mutedInk">{phase.copy}</p>
            </motion.div>)}
          </div>
        </div>
      </div>
    </section>
  );
}
