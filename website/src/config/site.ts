export const SITE_CONFIG = {
  name: 'ClipShare',
  tagline: 'Everything you copy. Every device you use.',
  subTagline: 'Built for your devices. Designed for seamless sharing.',
  canonicalUrl: import.meta.env.VITE_SITE_URL || 'https://chandradeepkumar16.github.io/ClipShare/',
  copyrightYear: new Date().getFullYear(),
  navLinks: [
    { label: 'Home', href: '#home' },
    { label: 'Live Demo', href: '#signal-canvas' },
    { label: 'Features', href: '#features' },
    { label: 'Download', href: '#download' },
    { label: 'FAQ', href: '#faq' },
  ],
} as const;
