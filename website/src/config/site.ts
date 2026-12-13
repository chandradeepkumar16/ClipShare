export const SITE_CONFIG = {
  name: 'ClipShare',
  tagline: 'Everything you copy. Every device you use.',
  subTagline: 'Built for your devices. Designed for seamless sharing.',
  canonicalUrl: import.meta.env.VITE_SITE_URL || 'http://127.0.0.1:5173',
  copyrightYear: new Date().getFullYear(),
  navLinks: [
    { label: 'Home', href: '#home' },
    { label: 'Notch HUD', href: '#notch-studio' },
    { label: 'Showcase', href: '#showcase' },
    { label: 'Features', href: '#features' },
    { label: 'Platforms', href: '#platforms' },
    { label: 'Download', href: '#download' },
    { label: 'FAQ', href: '#faq' },
  ],
} as const;
