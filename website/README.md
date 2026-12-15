# ClipShare Product Website

Product website and download center for **ClipShare**, built with React, TypeScript, Vite, Tailwind CSS, Framer Motion, and Lucide icons.

## Features

- Dual **Light** & **Dark** adaptive theme with instant navbar switcher and `localStorage` persistence.
- Interactive **Dynamic Notch HUD Studio** + generated looping GIF animations ([notch-sync-demo.gif](public/assets/animations/notch-sync-demo.gif), [cross-device-flow.gif](public/assets/animations/cross-device-flow.gif)).
- Scroll-driven device showcase featuring anonymized macOS, Windows, Android, and iOS product views.
- Centralized release catalog in [`src/config/releases.ts`](./src/config/releases.ts) serving local macOS (`.dmg`, `.pkg`, `.zip`), Windows (`.exe`), Android (`.apk`), and iOS preview (`.ipa`) packages.

## Local Development

```bash
export PATH="$HOME/.local/node/bin:$PATH"
npm install
npm run dev
```

Local server URL:
- **Dev server:** `http://127.0.0.1:5173/`
- **Preview server (`npm run preview`):** `http://127.0.0.1:4173/`

## Production Build

```bash
npm run typecheck
npm run build
```

Static production output is written to `website/dist/` for deployment on Vercel, Netlify, Cloudflare Pages, or any static host.
