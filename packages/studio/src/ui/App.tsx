import { useEffect } from 'react';
import { AnimatePresence, MotionConfig, motion } from 'motion/react';
import { X } from 'lucide-react';
import { store, useStore } from '../app/store';
import { closeAppFlow, isCloseBypassed } from '../app/commands';
import { flushSave } from '../app/persistence';
import { onCloseRequestedNative, setWindowTitleNative } from '@landscapelogics/platform';
import { Home } from './Home';
import { Editor } from './Editor';
import { MobileEditor } from './MobileEditor';
import { EditorBoundary, NoWebGL2, hasWebGL2 } from './EditorBoundary';
import { useMobileLayout } from './device';
import './appearance.css';
import './modern.css';
import './mobile.css';
import { useStudioTheme } from './useStudioTheme';
import { Dialogs } from './Dialogs';
import { PromptHost, TOAST_TRANSITION } from './kit';
import { PropertyCaptureHost } from '../gis/PropertyCaptureDialog';
import { edition } from '@landscapelogics/edition';
import { setAccountPrices } from '../data/smartData';

export function App() {
  const screen = useStore((s) => s.screen);
  const projectName = useStore((s) => s.project.name);
  const dirty = useStore((s) => s.dirty);
  const toasts = useStore((s) => s.toasts);
  const mobile = useMobileLayout();
  useStudioTheme();
  useEffect(() => {
    store.set({ viewOnly: mobile });
    document.documentElement.classList.toggle('mobile', mobile);
  }, [mobile]);
  const gate = edition.useAccountGate();
  // Settings → Price list follows the config (and the account), and feeds every estimate.
  const accountPriceList = useStore((s) => s.config.prices);
  useEffect(() => setAccountPrices(accountPriceList), [accountPriceList]);

  useEffect(() => {
    const title = screen === 'editor' ? `${dirty ? '● ' : ''}${projectName || 'Untitled'} — Landscape Logics` : 'Landscape Logics';
    document.title = title;
    void setWindowTitleNative(title);
  }, [screen, projectName, dirty]);

  useEffect(() => {
    const onUnload = (e: BeforeUnloadEvent) => {
      void flushSave().catch(() => undefined);
      const s = store.get();
      if (!isCloseBypassed() && s.screen === 'editor' && s.dirty) {
        e.preventDefault();
        e.returnValue = '';
      }
    };
    window.addEventListener('beforeunload', onUnload);

    let unlisten: (() => void) | null = null;
    let active = true;
    void onCloseRequestedNative(
      () => {
        const s = store.get();
        return !isCloseBypassed() && s.screen === 'editor' && s.dirty;
      },
      // Save what's pending and close; the Save / Don't Save / Cancel modal shows only if that save fails.
      () => closeAppFlow(),
    ).then((fn) => {
      if (active) unlisten = fn;
      else fn();
    });

    return () => {
      active = false;
      window.removeEventListener('beforeunload', onUnload);
      unlisten?.();
    };
  }, []);

  const edgeOffset = mobile ? 14 : -12;

  return (
    <MotionConfig reducedMotion="user">
      {gate ?? (
        <>
          {screen === 'home' ? (
            <Home />
          ) : !hasWebGL2() ? (
            <NoWebGL2 />
          ) : (
            <EditorBoundary>{mobile ? <MobileEditor /> : <Editor />}</EditorBoundary>
          )}
          <Dialogs />
          <PropertyCaptureHost />
        </>
      )}
      <PromptHost />
      <div className="toasts" role="region" aria-label="Notifications" aria-live="polite">
        <AnimatePresence mode="popLayout" initial={false}>
          {toasts.map((t) => (
            <motion.div
              key={t.id}
              layout
              initial={{ opacity: 0, y: edgeOffset, scale: 0.96 }}
              animate={{ opacity: 1, y: 0, scale: 1 }}
              exit={{ opacity: 0, y: edgeOffset, scale: 0.96 }}
              transition={TOAST_TRANSITION}
              className={'toast ' + t.kind}
              role={t.kind === 'error' ? 'alert' : 'status'}
            >
              <span>{t.text}</span>
              {t.action && (
                <button
                  type="button"
                  className="toast-action"
                  onClick={() => {
                    t.action!.run();
                    store.dismissToast(t.id);
                  }}
                >
                  {t.action.label}
                </button>
              )}
              <button
                type="button"
                className="toast-close"
                aria-label="Dismiss notification"
                onClick={() => store.dismissToast(t.id)}
              >
                <X size={13} />
              </button>
            </motion.div>
          ))}
        </AnimatePresence>
      </div>
    </MotionConfig>
  );
}
