import React from 'react';
import { AnimatePresence, motion } from 'framer-motion';
import { AlertCircle, CheckCircle2, Info, X } from 'lucide-react';
import type { DownloadToastState } from '../utils/download';

interface Props {
  toast: DownloadToastState | null;
  onDismiss: () => void;
}

export const DownloadToast: React.FC<Props> = ({ toast, onDismiss }) => {
  return (
    <AnimatePresence>
      {toast && (
        <motion.div
          key={toast.id}
          initial={{ opacity: 0, y: 20, scale: 0.96 }}
          animate={{ opacity: 1, y: 0, scale: 1 }}
          exit={{ opacity: 0, y: 16, scale: 0.96 }}
          transition={{ duration: 0.22 }}
          role="status"
          aria-live="polite"
          className="surface-glass fixed bottom-5 right-5 z-50 w-[min(92vw,420px)] rounded-2xl p-4"
        >
          <div className="flex items-start gap-3">
            <div className="mt-0.5 shrink-0">
              {toast.kind === 'started' ? (
                <CheckCircle2 className="h-5 w-5 text-electric dark:text-cyanAccent" />
              ) : toast.kind === 'unavailable' ? (
                <Info className="h-5 w-5 text-electric" />
              ) : (
                <AlertCircle className="h-5 w-5 text-amber-500" />
              )}
            </div>
            <div className="flex-1 min-w-0">
              <p className="text-sm font-semibold text-ink">{toast.title}</p>
              <p className="mt-1 text-xs leading-relaxed text-mutedInk break-words">
                {toast.detail}
              </p>
            </div>
            <button
              type="button"
              onClick={onDismiss}
              aria-label="Close download status"
              className="rounded-lg p-1 text-mutedInk transition hover:bg-elevated hover:text-ink"
            >
              <X className="h-4 w-4" />
            </button>
          </div>
        </motion.div>
      )}
    </AnimatePresence>
  );
};
