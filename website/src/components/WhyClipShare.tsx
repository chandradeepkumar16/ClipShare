import React from 'react';
import { WHY_CLIPSHARE_ROWS } from '../config/features';

export const WhyClipShare: React.FC = () => {
  return (
    <section className="bg-canvas py-24 sm:py-28 border-t border-hairline">
      <div className="mx-auto max-w-7xl px-4 sm:px-6 lg:px-8">
        <div className="mx-auto max-w-2xl text-center">
          <p className="text-xs font-semibold uppercase tracking-[0.18em] text-electric dark:text-cyanAccent">
            Architectural Comparison
          </p>
          <h2 className="mt-3 text-3xl font-bold tracking-tight text-ink sm:text-4xl">
            Why ClipShare?
          </h2>
          <p className="mt-4 text-base text-mutedInk leading-relaxed">
            Built to bridge mixed-OS desks (Android + Mac, iPhone + Windows) where vendor-locked
            and cloud-heavy workflows fall short.
          </p>
        </div>

        <div className="surface-glass mt-14 overflow-hidden rounded-2xl">
          <div className="overflow-x-auto">
            <table className="w-full min-w-[720px] border-collapse text-left">
              <thead>
                <tr className="border-b border-hairline bg-elevated/75 text-xs font-bold uppercase tracking-wider text-mutedInk">
                  <th className="px-6 py-4">Workflow Dimension</th>
                  <th className="px-6 py-4 text-electric dark:text-cyanAccent">ClipShare</th>
                  <th className="px-6 py-4">Typical Cloud Sync Tools</th>
                  <th className="px-6 py-4">Single-Vendor Continuity</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-hairline text-sm">
                {WHY_CLIPSHARE_ROWS.map((row) => (
                  <tr key={row.criterion} className="hover:bg-elevated/45 transition-colors">
                    <td className="px-6 py-5 font-semibold text-ink">{row.criterion}</td>
                    <td className="px-6 py-5 font-medium text-ink bg-electric/[0.06]">
                      {row.clipshare}
                    </td>
                    <td className="px-6 py-5 text-mutedInk">{row.cloudTools}</td>
                    <td className="px-6 py-5 text-mutedInk">{row.singleOsTools}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </section>
  );
};
