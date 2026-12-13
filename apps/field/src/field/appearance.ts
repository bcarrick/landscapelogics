import { useCallback, useEffect } from 'react';
import { SystemBars, SystemBarsStyle } from '@capacitor/core';
import { store, useStore } from '@landscapelogics/studio/app/store';
import { readStudioTheme, type StudioTheme } from '@landscapelogics/studio/app/themes';
import { useAuth } from '@landscapelogics/studio/cloud/auth';
import { saveStudioPreference, startStudioPreferences, stopStudioPreferences, useStudioPreferenceStatus } from '@landscapelogics/studio/cloud/studioPreferences';
import { isNativeField } from './native';

const storageKey = 'groundwork-field-appearance';

export function useAppearance() {
  const appearance = useStore((state) => readStudioTheme(state.config.webTheme ?? state.config.theme));
  const auth = useAuth();
  const preference = useStudioPreferenceStatus();
  const uid = auth.status === 'signed-in' ? auth.user?.uid ?? null : null;

  useEffect(() => {
    const legacy = readStudioTheme(localStorage.getItem(storageKey));
    if (!localStorage.getItem('groundwork.config.v1') && store.get().config.webThemeModified === 0 && localStorage.getItem(storageKey)) {
      store.set((state) => ({ config: { ...state.config, webTheme: legacy } }));
    }
    if (uid) startStudioPreferences(uid);
    else stopStudioPreferences();
    return () => stopStudioPreferences();
  }, [uid]);

  useEffect(() => {
    const root = document.documentElement;
    root.dataset.studioTheme = appearance;
    const color = getComputedStyle(root).getPropertyValue('--bg').trim();
    document.querySelector('meta[name="theme-color"]')?.setAttribute('content', color);
    if (isNativeField) {
      const dark = getComputedStyle(root).colorScheme.includes('dark');
      void SystemBars.setStyle({ style: dark ? SystemBarsStyle.Dark : SystemBarsStyle.Light }).catch(() => {});
    }
    localStorage.setItem(storageKey, appearance);
  }, [appearance]);

  const setAppearance = useCallback((theme: StudioTheme) => {
    localStorage.setItem(storageKey, theme);
    store.set((state) => ({
      config: {
        ...state.config,
        webTheme: theme,
        webThemeModified: Math.max(Date.now(), state.config.webThemeModified + 1),
      },
    }));
    if (uid) void saveStudioPreference(theme, uid).catch(() => undefined);
  }, [uid]);

  const accountEmail = auth.status === 'signed-in' ? auth.user?.email : null;
  const appearanceStatus = accountEmail
    ? preference.state === 'synced'
      ? `Theme follows ${accountEmail} across Studio devices.`
      : preference.state === 'saving'
        ? 'Saving this theme to your Google account…'
        : preference.state === 'offline'
          ? 'Theme saved on this device. Account sync resumes online.'
          : preference.state === 'error'
            ? 'Theme saved on this device; account sync will retry.'
            : 'Using this device’s theme while your account preference loads.'
    : 'Saved on this device. Sign in to Studio in the browser for optional Google-account sync.';

  return { appearance, setAppearance, appearanceStatus };
}
