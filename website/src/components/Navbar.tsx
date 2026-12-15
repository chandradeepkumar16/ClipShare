import React, { useEffect, useState } from 'react';
import { motion } from 'framer-motion';
import { Download, Menu, Moon, Sun, X } from 'lucide-react';
import { SITE_CONFIG } from '../config/site';
import { useTheme } from '../context/ThemeContext';

export const Navbar: React.FC = () => {
  const [scrolled, setScrolled] = useState(false);
  const [mobileOpen, setMobileOpen] = useState(false);
  const { theme, toggleTheme } = useTheme();

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 18);
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
    return () => window.removeEventListener('scroll', onScroll);
  }, []);

  const handleNavClick = () => {
    setMobileOpen(false);
  };

  return (
    <header
      className={`fixed inset-x-0 top-0 z-50 transition-all duration-300 ${
        scrolled
          ? 'border-b border-hairline bg-canvas/85 backdrop-blur-xl shadow-[0_12px_36px_rgba(8,11,20,0.12)] dark:shadow-[0_12px_36px_rgba(0,0,0,0.48)]'
          : 'border-b border-transparent bg-canvas/40 backdrop-blur-md'
      }`}
    >
      <div className="mx-auto flex h-16 max-w-7xl items-center justify-between px-4 sm:px-6 lg:px-8">
        <a
          href="#home"
          className="group flex items-center gap-2.5 focus:outline-none focus-visible:ring-2 focus-visible:ring-electric rounded-lg"
        >
          <img
            src="/assets/logo/clipshare-icon.png"
            alt="ClipShare logo"
            className="h-8 w-8 rounded-lg shadow-sm ring-1 ring-hairline transition-transform duration-200 group-hover:scale-105"
          />
          <span className="text-[17px] font-semibold tracking-tight text-ink">
            ClipShare
          </span>
        </a>

        <nav className="hidden lg:flex items-center gap-5 xl:gap-7" aria-label="Primary Navigation">
          {SITE_CONFIG.navLinks.map((item) => (
            <a
              key={item.href}
              href={item.href}
              className="signal-nav-link whitespace-nowrap text-sm font-medium text-mutedInk transition-colors hover:text-ink focus:outline-none focus-visible:text-ink"
            >
              {item.label}
            </a>
          ))}
        </nav>

        <div className="hidden lg:flex items-center gap-3">
          <button
            type="button"
            onClick={toggleTheme}
            aria-label={theme === 'dark' ? 'Switch to light theme' : 'Switch to dark theme'}
            title={theme === 'dark' ? 'Switch to Light Mode' : 'Switch to Dark Mode'}
            className="inline-flex h-9 w-9 items-center justify-center rounded-xl border border-hairline bg-surface/80 text-mutedInk transition hover:border-electric/40 hover:text-ink"
          >
            <motion.span
              key={theme}
              initial={{ rotate: -45, scale: 0.7, opacity: 0 }}
              animate={{ rotate: 0, scale: 1, opacity: 1 }}
              transition={{ duration: 0.22 }}
            >
              {theme === 'dark' ? <Sun className="h-4 w-4 text-amber-400" /> : <Moon className="h-4 w-4 text-electric" />}
            </motion.span>
          </button>

          <a
            href="#download"
            className="inline-flex items-center gap-2 whitespace-nowrap rounded-xl bg-electric px-4 py-2 text-sm font-semibold text-white shadow-[0_8px_22px_rgba(37,99,235,0.28)] transition hover:opacity-90 active:scale-[0.98]"
          >
            <Download className="h-4 w-4" />
            <span>Download</span>
          </a>
        </div>

        <div className="flex lg:hidden items-center gap-2">
          <button
            type="button"
            onClick={toggleTheme}
            aria-label={theme === 'dark' ? 'Switch to light theme' : 'Switch to dark theme'}
            className="inline-flex h-10 w-10 items-center justify-center rounded-xl border border-hairline bg-surface text-ink transition hover:border-electric/40"
          >
            {theme === 'dark' ? <Sun className="h-4 w-4 text-amber-400" /> : <Moon className="h-4 w-4 text-electric" />}
          </button>
          <button
            type="button"
            onClick={() => setMobileOpen((prev) => !prev)}
            aria-expanded={mobileOpen}
            aria-label={mobileOpen ? 'Close navigation menu' : 'Open navigation menu'}
            className="inline-flex h-10 w-10 items-center justify-center rounded-xl border border-hairline bg-surface text-ink transition hover:border-electric/40"
          >
            {mobileOpen ? <X className="h-5 w-5" /> : <Menu className="h-5 w-5" />}
          </button>
        </div>
      </div>

      {mobileOpen && (
        <motion.div
          initial={{ opacity: 0, y: -8 }}
          animate={{ opacity: 1, y: 0 }}
          exit={{ opacity: 0, y: -8 }}
          transition={{ duration: 0.2 }}
          className="lg:hidden max-h-[calc(100dvh-4rem)] overflow-y-auto border-t border-hairline bg-canvas/95 backdrop-blur-xl px-4 pb-6 pt-3"
        >
          <nav className="flex flex-col gap-1" aria-label="Mobile Navigation">
            {SITE_CONFIG.navLinks.map((item) => (
              <a
                key={item.href}
                href={item.href}
                onClick={handleNavClick}
                className="rounded-lg px-3 py-2.5 text-base font-medium text-mutedInk transition hover:bg-elevated hover:text-ink"
              >
                {item.label}
              </a>
            ))}
          </nav>
          <div className="mt-4 pt-4 border-t border-hairline">
            <a
              href="#download"
              onClick={handleNavClick}
              className="inline-flex w-full items-center justify-center gap-2 rounded-xl bg-electric px-4 py-3 text-sm font-semibold text-white"
            >
              <Download className="h-4 w-4" />
              <span>Download ClipShare</span>
            </a>
          </div>
        </motion.div>
      )}
    </header>
  );
};
