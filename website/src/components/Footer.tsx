import React from 'react';
import { SITE_CONFIG } from '../config/site';

export const Footer: React.FC = () => {
  return (
    <footer className="border-t border-hairline bg-canvas py-12">
      <div className="mx-auto max-w-7xl px-4 sm:px-6 lg:px-8">
        <div className="grid grid-cols-1 gap-8 md:grid-cols-12 md:items-start">
          <div className="md:col-span-5">
            <a href="#home" className="inline-flex items-center gap-2.5">
              <img
                src="/assets/logo/clipshare-icon.png"
                alt="ClipShare logo"
                className="h-8 w-8 rounded-lg ring-1 ring-hairline"
              />
              <span className="text-base font-bold text-ink">ClipShare</span>
            </a>
            <p className="mt-3 max-w-sm text-sm leading-relaxed text-mutedInk">
              Cross-platform Wi-Fi clipboard sync, image &amp; PDF transfers, Dynamic Notch HUD,
              and private group pairing across Android, Windows, macOS, and iOS.
            </p>
          </div>

          <div className="grid grid-cols-2 gap-8 sm:grid-cols-3 md:col-span-7 text-sm">
            <div>
              <h3 className="text-xs font-semibold uppercase tracking-wider text-ink">
                Product
              </h3>
              <ul className="mt-3 space-y-2 text-mutedInk">
                <li>
                  <a href="#features" className="hover:text-ink transition-colors">
                    Features
                  </a>
                </li>
                <li>
                  <a href="#notch-studio" className="hover:text-ink transition-colors">
                    Notch HUD
                  </a>
                </li>
                <li>
                  <a href="#how-it-works" className="hover:text-ink transition-colors">
                    How It Works
                  </a>
                </li>
                <li>
                  <a href="#platforms" className="hover:text-ink transition-colors">
                    Platforms
                  </a>
                </li>
              </ul>
            </div>

            <div>
              <h3 className="text-xs font-semibold uppercase tracking-wider text-ink">
                Downloads
              </h3>
              <ul className="mt-3 space-y-2 text-mutedInk">
                <li>
                  <a href="#download" className="hover:text-ink transition-colors">
                    macOS DMG &amp; PKG
                  </a>
                </li>
                <li>
                  <a href="#download" className="hover:text-ink transition-colors">
                    Windows EXE Setup
                  </a>
                </li>
                <li>
                  <a href="#download" className="hover:text-ink transition-colors">
                    Android APK
                  </a>
                </li>
                <li>
                  <a href="#download" className="hover:text-ink transition-colors">
                    iOS IPA Preview
                  </a>
                </li>
              </ul>
            </div>

            <div>
              <h3 className="text-xs font-semibold uppercase tracking-wider text-ink">
                Architecture
              </h3>
              <ul className="mt-3 space-y-2 text-mutedInk">
                <li>
                  <a href="#privacy" className="hover:text-ink transition-colors">
                    Privacy &amp; Pairing
                  </a>
                </li>
                <li>
                  <a href="#faq" className="hover:text-ink transition-colors">
                    FAQ
                  </a>
                </li>
                <li>
                  <a href="#showcase" className="hover:text-ink transition-colors">
                    App Showcase
                  </a>
                </li>
              </ul>
            </div>
          </div>
        </div>

        <div className="mt-10 flex flex-col sm:flex-row items-center justify-between gap-4 border-t border-hairline pt-6 text-xs text-mutedInk">
          <p>© {SITE_CONFIG.copyrightYear} ClipShare. All rights reserved.</p>
          <p className="font-mono text-[11px]">macOS · Windows · Android · iOS</p>
        </div>
      </div>
    </footer>
  );
};
