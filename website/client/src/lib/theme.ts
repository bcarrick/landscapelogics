export type Theme = "light" | "dark";

export const THEME_STORAGE_KEY = "theme";
export const SYSTEM_THEME_QUERY = "(prefers-color-scheme: dark)";

export function readStoredTheme(): Theme | null {
  if (typeof window === "undefined") return null;
  try {
    const stored = window.localStorage.getItem(THEME_STORAGE_KEY);
    return stored === "light" || stored === "dark" ? stored : null;
  } catch {
    // Private browsing and embedded contexts can deny storage access.
    return null;
  }
}

export function getInitialTheme(fallback: Theme = "light"): Theme {
  const stored = readStoredTheme();
  if (stored) return stored;
  if (typeof window === "undefined") return fallback;
  try {
    if (typeof window.matchMedia === "function") {
      return window.matchMedia(SYSTEM_THEME_QUERY).matches ? "dark" : "light";
    }
  } catch {
    // Keep the page usable when media queries are unavailable.
  }
  return fallback;
}

export function applyTheme(theme: Theme): void {
  if (typeof document === "undefined") return;
  document.documentElement.classList.toggle("dark", theme === "dark");
  document.documentElement.style.colorScheme = theme;
}

export function persistTheme(theme: Theme): void {
  if (typeof window === "undefined") return;
  try {
    window.localStorage.setItem(THEME_STORAGE_KEY, theme);
  } catch {
    // The in-memory choice still works if persistence is blocked.
  }
}

export function oppositeTheme(theme: Theme): Theme {
  return theme === "light" ? "dark" : "light";
}
