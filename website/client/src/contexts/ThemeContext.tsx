import React, {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useRef,
  useState,
} from "react";
import {
  applyTheme,
  getInitialTheme,
  oppositeTheme,
  persistTheme,
  readStoredTheme,
  SYSTEM_THEME_QUERY,
  THEME_STORAGE_KEY,
  type Theme,
} from "@/lib/theme";

interface ThemeContextType {
  theme: Theme;
  toggleTheme?: () => void;
  switchable: boolean;
}

const ThemeContext = createContext<ThemeContextType | undefined>(undefined);

interface ThemeProviderProps {
  children: React.ReactNode;
  defaultTheme?: Theme;
  switchable?: boolean;
}

export function ThemeProvider({
  children,
  defaultTheme = "light",
  switchable = false,
}: ThemeProviderProps) {
  const [theme, setTheme] = useState<Theme>(() =>
    switchable ? getInitialTheme(defaultTheme) : defaultTheme
  );
  const explicitlyChosen = useRef(readStoredTheme() !== null);

  useEffect(() => {
    applyTheme(theme);
  }, [theme]);

  useEffect(() => {
    if (!switchable || typeof window === "undefined") return;

    // Follow OS changes until the visitor explicitly chooses an appearance.
    const onSystemChange = (event: MediaQueryListEvent) => {
      if (!explicitlyChosen.current && !readStoredTheme()) {
        setTheme(event.matches ? "dark" : "light");
      }
    };
    const onStorageChange = (event: StorageEvent) => {
      if (event.key === THEME_STORAGE_KEY || event.key === null) {
        explicitlyChosen.current = readStoredTheme() !== null;
        setTheme(getInitialTheme(defaultTheme));
      }
    };
    let media: MediaQueryList | undefined;
    try {
      media = window.matchMedia?.(SYSTEM_THEME_QUERY);
      media?.addEventListener?.("change", onSystemChange);
    } catch {
      // Theme switching does not depend on media-query subscriptions.
    }
    window.addEventListener("storage", onStorageChange);
    return () => {
      media?.removeEventListener?.("change", onSystemChange);
      window.removeEventListener("storage", onStorageChange);
    };
  }, [defaultTheme, switchable]);

  const toggleTheme = useCallback(() => {
    explicitlyChosen.current = true;
    const next = oppositeTheme(theme);
    persistTheme(next);
    applyTheme(next);
    setTheme(next);
  }, [theme]);

  return (
    <ThemeContext.Provider
      value={{
        theme,
        toggleTheme: switchable ? toggleTheme : undefined,
        switchable,
      }}
    >
      {children}
    </ThemeContext.Provider>
  );
}

export function useTheme() {
  const context = useContext(ThemeContext);
  if (!context) {
    throw new Error("useTheme must be used within ThemeProvider");
  }
  return context;
}
