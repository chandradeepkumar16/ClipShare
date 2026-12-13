import { useEffect, useState } from 'react';
import { MotionConfig, motion, useScroll, useSpring } from 'framer-motion';
import { DownloadCenter } from './components/DownloadCenter';
import { DownloadToast } from './components/DownloadToast';
import { FAQ } from './components/FAQ';
import { FeatureGrid } from './components/FeatureGrid';
import { FinalCTA } from './components/FinalCTA';
import { Footer } from './components/Footer';
import { Hero } from './components/Hero';
import { HowItWorks } from './components/HowItWorks';
import { InteractiveNotchStudio } from './components/InteractiveNotchStudio';
import { Navbar } from './components/Navbar';
import { PlatformCompatibility } from './components/PlatformCompatibility';
import { PlatformShowcase } from './components/PlatformShowcase';
import { PrivacySection } from './components/PrivacySection';
import { WhyClipShare } from './components/WhyClipShare';
import { ThemeProvider } from './context/ThemeContext';
import type { DownloadToastState } from './utils/download';

export function App() {
  const [downloadToast, setDownloadToast] = useState<DownloadToastState | null>(null);
  const { scrollYProgress } = useScroll();
  const scaleX = useSpring(scrollYProgress, { stiffness: 200, damping: 30, restDelta: 0.001 });

  useEffect(() => {
    if (!downloadToast) return;
    const timer = window.setTimeout(() => setDownloadToast(null), 6500);
    return () => window.clearTimeout(timer);
  }, [downloadToast]);

  return (
    <ThemeProvider>
      <MotionConfig reducedMotion="user">
        <div className="min-h-screen overflow-x-clip bg-canvas text-ink">
          {/* Sleek Apple Scroll Progress Accent */}
          <motion.div
            style={{ scaleX, transformOrigin: '0% 50%' }}
            aria-hidden="true"
            className="fixed inset-x-0 top-0 z-[60] h-[2.5px] bg-gradient-to-r from-electric via-cyanAccent to-violetAccent"
          />

          <Navbar />
          <main>
            <Hero />
            <InteractiveNotchStudio />
            <PlatformShowcase onDownloadNotify={setDownloadToast} />
            <FeatureGrid />
            <HowItWorks />
            <PlatformCompatibility onDownloadNotify={setDownloadToast} />
            <DownloadCenter onDownloadNotify={setDownloadToast} />
            <PrivacySection />
            <WhyClipShare />
            <FAQ />
            <FinalCTA />
          </main>
          <Footer />
          <DownloadToast toast={downloadToast} onDismiss={() => setDownloadToast(null)} />
        </div>
      </MotionConfig>
    </ThemeProvider>
  );
}

export default App;
