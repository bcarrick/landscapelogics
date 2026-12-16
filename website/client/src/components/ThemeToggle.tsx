import { useTheme } from "@/contexts/ThemeContext";
import type { Theme } from "@/lib/theme";

export function ThemeToggleButton({
  theme,
  onToggle,
}: {
  theme: Theme;
  onToggle: () => void;
}) {
  return (
    <button
      type="button"
      className="theme-toggle"
      aria-pressed={theme === "dark"}
      onClick={onToggle}
      title={`Switch to ${theme === "dark" ? "light" : "dark"} mode`}
    >
      <span className="theme-toggle-track" aria-hidden="true">
        <span />
      </span>
      <span className="theme-toggle-label">Dark mode</span>
    </button>
  );
}

export default function ThemeToggle() {
  const { theme, toggleTheme } = useTheme();
  if (!toggleTheme) return null;
  return <ThemeToggleButton theme={theme} onToggle={toggleTheme} />;
}
