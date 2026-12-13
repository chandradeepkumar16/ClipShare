import React from 'react';

interface FrameProps {
  src: string;
  alt: string;
  notchOverlaySrc?: string;
  notchOverlayAlt?: string;
  className?: string;
  priority?: boolean;
}

export const MacBookFrame: React.FC<FrameProps> = ({
  src,
  alt,
  notchOverlaySrc,
  notchOverlayAlt,
  className = '',
  priority = false,
}) => (
  <div className={`relative mx-auto w-full select-none ${className}`}>
    {/* Lid & Bezel */}
    <div className="relative rounded-t-[20px] border-[3px] border-[#262b38] bg-[#06080f] p-2 sm:p-2.5 shadow-[0_32px_90px_-16px_rgba(0,0,0,0.85)] ring-1 ring-white/10">
      {/* Hardware Camera Notch */}
      <div className="pointer-events-none absolute left-1/2 top-2 sm:top-2.5 z-20 -translate-x-1/2">
        <div className="flex h-4 w-24 sm:w-28 items-center justify-center rounded-b-lg bg-[#05070c] ring-1 ring-white/[0.08]">
          <span className="h-1.5 w-1.5 rounded-full bg-[#1a2234] ring-1 ring-white/15" />
        </div>
      </div>

      {/* Screen surface */}
      <div className="relative overflow-hidden rounded-[11px] bg-[#05070d] aspect-[1024/636]">
        <img
          src={src}
          alt={alt}
          loading={priority ? 'eager' : 'lazy'}
          className="h-full w-full object-cover object-top"
        />

        {notchOverlaySrc && (
          <div className="pointer-events-none absolute left-1/2 top-0 z-10 w-[44%] -translate-x-1/2 overflow-hidden rounded-b-xl border-x border-b border-white/15 shadow-[0_18px_42px_rgba(0,0,0,0.85)]">
            <img
              src={notchOverlaySrc}
              alt={notchOverlayAlt || 'ClipShare macOS Dynamic Notch overlay'}
              loading="lazy"
              className="w-full h-auto block"
            />
          </div>
        )}
      </div>
    </div>

    {/* Aluminum Unibody Base */}
    <div className="relative mx-auto h-3 sm:h-3.5 w-[106%] -ml-[3%] rounded-b-xl bg-gradient-to-b from-[#303647] via-[#212633] to-[#131722] shadow-[0_14px_30px_rgba(0,0,0,0.6)] border-t border-white/15">
      <div className="mx-auto h-1 w-16 sm:w-24 rounded-b-md bg-[#121622] border-x border-b border-white/10" />
    </div>
  </div>
);

export const WindowsLaptopFrame: React.FC<FrameProps> = ({
  src,
  alt,
  className = '',
  priority = false,
}) => (
  <div className={`relative mx-auto w-full select-none ${className}`}>
    <div className="relative rounded-t-[16px] border-[2px] border-[#293142] bg-[#070a12] p-2 sm:p-2.5 shadow-[0_28px_80px_-14px_rgba(0,0,0,0.85)] ring-1 ring-cyanAccent/15">
      <div className="mx-auto mb-1.5 flex h-1.5 w-1.5 items-center justify-center rounded-full bg-white/20" />
      <div className="relative overflow-hidden rounded-[9px] bg-[#05070d] aspect-[1280/800]">
        <img
          src={src}
          alt={alt}
          loading={priority ? 'eager' : 'lazy'}
          className="h-full w-full object-cover object-top"
        />
      </div>
    </div>
    <div className="mx-auto h-2.5 sm:h-3 w-[104%] -ml-[2%] rounded-b-lg bg-gradient-to-b from-[#2b3242] to-[#161b26] border-t border-white/15 shadow-lg" />
  </div>
);

export const IPhoneFrame: React.FC<FrameProps> = ({
  src,
  alt,
  className = '',
  priority = false,
}) => (
  <div className={`relative mx-auto select-none ${className}`}>
    <div className="relative rounded-[34px] border-[3px] border-[#2e3444] bg-[#090c14] p-2 shadow-[0_28px_72px_-12px_rgba(0,0,0,0.88)] ring-1 ring-white/15">
      <div className="relative overflow-hidden rounded-[26px] bg-[#05070d] aspect-[1206/2622]">
        <img
          src={src}
          alt={alt}
          loading={priority ? 'eager' : 'lazy'}
          className="h-full w-full object-cover object-top"
        />
      </div>
    </div>
  </div>
);

export const AndroidPhoneFrame: React.FC<FrameProps> = ({
  src,
  alt,
  className = '',
  priority = false,
}) => (
  <div className={`relative mx-auto select-none ${className}`}>
    <div className="relative rounded-[28px] border-[3px] border-[#283040] bg-[#090c14] p-1.5 sm:p-2 shadow-[0_28px_72px_-12px_rgba(0,0,0,0.88)] ring-1 ring-electric/20">
      {/* Punch-hole camera */}
      <div className="pointer-events-none absolute left-1/2 top-3 z-20 h-2.5 w-2.5 -translate-x-1/2 rounded-full bg-black ring-1 ring-white/15" />
      <div className="relative overflow-hidden rounded-[22px] bg-[#05070d] aspect-[412/892]">
        <img
          src={src}
          alt={alt}
          loading={priority ? 'eager' : 'lazy'}
          className="h-full w-full object-cover object-top"
        />
      </div>
    </div>
  </div>
);
