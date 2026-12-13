import { useLayoutEffect } from 'react';
import { Check, Cloud, CloudOff, LoaderCircle, TriangleAlert } from 'lucide-react';
import { store, useStore } from '@landscapelogics/studio/app/store';
import { readStudioTheme, studioThemes, type StudioTheme } from '@landscapelogics/studio/app/themes';
import { useAuth } from '../cloud/auth';
import type { StudioPreferenceStatus } from '../cloud/studioPreferences';
import './appearance.css';

function useSelectedTheme() {
  return useStore((s) => readStudioTheme(s.config.webTheme ?? s.config.theme));
}

export function useStudioTheme() {
  const theme = useSelectedTheme();
  useLayoutEffect(() => {
    const root = document.documentElement;
    root.dataset.studioTheme = theme;
    const color = getComputedStyle(root).getPropertyValue('--bg').trim();
    document.querySelector('meta[name="theme-color"]')?.setAttribute('content', color);
  }, [theme]);
}

export function AppearanceSettings(props: {
  status: StudioPreferenceStatus;
  saveTheme: (theme: StudioTheme, accountId?: string) => Promise<void>;
}) {
  const selected = useSelectedTheme();
  const auth = useAuth();
  const preference = props.status;
  const email = auth.status === 'signed-in' ? auth.user?.email : null;
  const statusText = !email
    ? 'Sign in to save this choice to your account.'
    : preference.state === 'synced'
      ? `Saved to ${email} and this device.`
      : preference.state === 'saving'
        ? 'Saving to your account…'
        : preference.state === 'offline'
          ? 'Saved on this device. The cloud update will finish when you’re online.'
          : preference.state === 'error'
            ? 'Saved on this device, but the cloud update failed. It will retry when this account is opened again.'
            : 'Using this device’s saved choice while your account preference loads.';
  const StatusIcon = preference.state === 'saving'
    ? LoaderCircle
    : preference.state === 'offline'
      ? CloudOff
      : preference.state === 'error'
        ? TriangleAlert
        : Cloud;
  return (
    <fieldset className="appearance-settings" aria-describedby="appearance-save-hint">
      <legend>Appearance</legend>
      <p id="appearance-save-hint">
        Choose a color scheme. Signed-in choices follow your Google account across Studio devices.
      </p>
      <div className="theme-grid">
        {studioThemes.map(({ id, name, description }) => (
          <label key={id} className="theme-choice">
            <input
              type="radio"
              name="studio-theme"
              value={id}
              checked={selected === id}
              onChange={() => {
                if (auth.status === 'signed-in' && auth.user) {
                  void props.saveTheme(id, auth.user.uid);
                } else {
                  store.set((state) => ({
                    config: {
                      ...state.config,
                      webTheme: id,
                      webThemeModified: Math.max(Date.now(), state.config.webThemeModified + 1),
                    },
                  }));
                }
              }}
            />
            <span className="theme-card">
              <span className="theme-preview" data-studio-theme={id} aria-hidden="true">
                <span className="theme-preview-rail"><i /><i /><i /></span>
                <span className="theme-preview-page"><b>Aa</b><i /></span>
              </span>
              <span className="theme-caption">
                <span><strong>{name}</strong><small>{description}</small></span>
                <span className="theme-mark" aria-hidden="true">{selected === id && <Check size={10} strokeWidth={3} />}</span>
              </span>
            </span>
          </label>
        ))}
      </div>
      <div
        className={`appearance-save-state ${preference.state}`}
        role={preference.state === 'error' ? 'alert' : 'status'}
        aria-live="polite"
      >
        <StatusIcon size={14} aria-hidden="true" />
        <span>{statusText}{preference.error && ` ${preference.error}`}</span>
      </div>
    </fieldset>
  );
}
