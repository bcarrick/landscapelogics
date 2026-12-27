import { useLayoutEffect } from 'react';
import { useStore } from '../app/store';
import { readStudioTheme, type StudioTheme } from '../app/themes';

export function useSelectedStudioTheme(): StudioTheme {
  return useStore((s) => readStudioTheme(s.config.webTheme ?? s.config.theme));
}

export function useStudioTheme() {
  const theme = useSelectedStudioTheme();
  useLayoutEffect(() => {
    const root = document.documentElement;
    root.dataset.studioTheme = theme;
    const color = getComputedStyle(root).getPropertyValue('--bg').trim();
    if (color) document.querySelector('meta[name="theme-color"]')?.setAttribute('content', color);
  }, [theme]);
}
