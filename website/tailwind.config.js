/** @type {import('tailwindcss').Config} */
export default {
  darkMode: 'class',
  content: ['./index.html', './src/**/*.{ts,tsx}'],
  theme: {
    extend: {
      colors: {
        canvas: 'var(--bg-canvas)',
        surface: 'var(--bg-surface)',
        elevated: 'var(--bg-elevated)',
        ink: 'var(--text-primary)',
        mutedInk: 'var(--text-secondary)',
        hairline: 'var(--border-hairline)',
        electric: 'var(--accent-blue)',
        cyanAccent: 'var(--accent-cyan)',
        violetAccent: 'var(--accent-violet)',
        midnight: '#080B14',
        navy: '#10182B',
        softWhite: '#F7F9FC',
        mutedGrey: '#A5AEC0',
      },
      fontFamily: {
        sans: [
          'Inter',
          'Geist',
          '-apple-system',
          'BlinkMacSystemFont',
          '"SF Pro Display"',
          '"SF Pro Text"',
          'Manrope',
          'system-ui',
          'sans-serif',
        ],
        mono: [
          'ui-monospace',
          'SFMono-Regular',
          '"SF Mono"',
          'Menlo',
          'Consolas',
          'monospace',
        ],
      },
      boxShadow: {
        glass: 'var(--shadow-glass)',
        cardLight: '0 20px 50px -16px rgba(15, 23, 42, 0.12), inset 0 1px 0 rgba(255, 255, 255, 0.9)',
      },
    },
  },
  plugins: [],
};
