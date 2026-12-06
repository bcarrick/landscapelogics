import { afterEach, describe, expect, it, vi } from "vitest";
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";
import { parse } from "postcss";
import { ThemeProvider } from "../client/src/contexts/ThemeContext";
import ThemeToggle, {
  ThemeToggleButton,
} from "../client/src/components/ThemeToggle";
import Home from "../client/src/pages/Home";
import {
  applyTheme,
  getInitialTheme,
  oppositeTheme,
  persistTheme,
  readStoredTheme,
} from "../client/src/lib/theme";

const html = readFileSync(
  new URL("../client/index.html", import.meta.url),
  "utf8"
);
const initialization = html.match(
  /<script id="theme-init">([\s\S]*?)<\/script>/
)![1];
const css = readFileSync(
  new URL("../client/src/theme.css", import.meta.url),
  "utf8"
);

function browser(stored: string | null, dark: boolean, denied = false) {
  return {
    localStorage: {
      getItem: vi.fn(() => {
        if (denied) throw new Error("Storage denied");
        return stored;
      }),
      setItem: vi.fn(() => {
        if (denied) throw new Error("Storage denied");
      }),
    },
    matchMedia: vi.fn(() => ({ matches: dark })),
  };
}

function root() {
  return { classList: { toggle: vi.fn() }, style: { colorScheme: "" } };
}

afterEach(() => vi.unstubAllGlobals());

describe("safe theme initialization and switching", () => {
  it("does not require browser globals for helpers or switchable SSR", () => {
    expect(typeof window).toBe("undefined");
    expect(getInitialTheme()).toBe("light");
    expect(getInitialTheme("dark")).toBe("dark");
    expect(readStoredTheme()).toBeNull();
    expect(() => applyTheme("dark")).not.toThrow();
    expect(() => persistTheme("dark")).not.toThrow();
    const markup = renderToStaticMarkup(
      createElement(ThemeProvider, {
        switchable: true,
        children: createElement(ThemeToggle),
      })
    );
    expect(markup).toContain('aria-pressed="false"');
    expect(markup).toContain("Dark mode");
  });

  it.each([
    ["light", true, "light"],
    ["dark", false, "dark"],
    [null, true, "dark"],
    [null, false, "light"],
    ["invalid", true, "dark"],
    ["system", false, "light"],
  ] as const)(
    "resolves stored %s and system dark=%s to %s",
    (stored, dark, expected) => {
      const win = browser(stored, dark);
      vi.stubGlobal("window", win);
      expect(getInitialTheme()).toBe(expected);
      if (stored === "light" || stored === "dark") {
        expect(win.matchMedia).not.toHaveBeenCalled();
      }
    }
  );

  it("honors system preference even when localStorage access itself throws", () => {
    vi.stubGlobal("window", {
      get localStorage() {
        throw new Error("No storage");
      },
      matchMedia: () => ({ matches: true }),
    });
    expect(getInitialTheme()).toBe("dark");
    expect(() => persistTheme("light")).not.toThrow();
  });

  it("uses its fallback when media queries are missing or throw", () => {
    vi.stubGlobal("window", {
      localStorage: browser(null, false).localStorage,
    });
    expect(getInitialTheme("dark")).toBe("dark");
    vi.stubGlobal("window", {
      ...browser(null, false),
      matchMedia() {
        throw new Error("Unavailable");
      },
    });
    expect(getInitialTheme()).toBe("light");
  });

  it("toggles both directions, persists explicit choices, and updates native color scheme", () => {
    const win = browser(null, false);
    const documentElement = root();
    vi.stubGlobal("window", win);
    vi.stubGlobal("document", { documentElement });
    let current = getInitialTheme();
    for (const expected of ["dark", "light"] as const) {
      current = oppositeTheme(current);
      persistTheme(current);
      applyTheme(current);
      expect(current).toBe(expected);
      expect(win.localStorage.setItem).toHaveBeenLastCalledWith(
        "theme",
        expected
      );
      expect(documentElement.classList.toggle).toHaveBeenLastCalledWith(
        "dark",
        expected === "dark"
      );
      expect(documentElement.style.colorScheme).toBe(expected);
    }
    vi.stubGlobal("window", browser(null, false, true));
    expect(() => {
      persistTheme("dark");
      applyTheme("dark");
    }).not.toThrow();
    expect(documentElement.style.colorScheme).toBe("dark");
  });

  it("exposes a native keyboard-operable button with a stable visible label and pressed state", () => {
    for (const theme of ["light", "dark"] as const) {
      const onToggle = vi.fn();
      const button = ThemeToggleButton({ theme, onToggle });
      const markup = renderToStaticMarkup(button);
      expect(button.type).toBe("button");
      expect(button.props.type).toBe("button");
      expect(markup).toContain(`aria-pressed="${theme === "dark"}"`);
      expect(markup).toContain("Dark mode");
      expect(markup).toContain(`Switch to ${oppositeTheme(theme)} mode`);
      button.props.onClick();
      expect(onToggle).toHaveBeenCalledOnce();
    }
  });

  it("prerenders the full landing page and labeled header toggle without browser globals", () => {
    const markup = renderToStaticMarkup(
      createElement(ThemeProvider, {
        switchable: true,
        children: createElement(Home),
      })
    );
    const header = markup.match(/<header[\s\S]*?<\/header>/)![0];
    expect(header).toContain("Dark mode");
    expect(header).toContain('aria-pressed="false"');
    for (const id of [
      "features",
      "product",
      "calculator",
      "platforms",
      "testimonials",
      "philosophy",
      "faq",
    ]) {
      expect(markup).toContain(`id="${id}"`);
    }
    expect(markup).toContain("Actual Field browser capture");
    expect(markup).toContain("Dan Armstrong");
    expect(markup).toContain("Katie Short");
  });
});

describe("pre-paint theme bootstrap", () => {
  it("runs in the head before the body/application entry", () => {
    expect(html.indexOf('id="theme-init"')).toBeLessThan(
      html.indexOf("</head>")
    );
    expect(html.indexOf('id="theme-init"')).toBeLessThan(
      html.indexOf("/src/main.tsx")
    );
  });

  it.each([
    [null, true, false],
    [null, false, false],
    ["light", true, false],
    ["dark", false, false],
    ["invalid", true, false],
    [null, true, true],
  ] as const)(
    "agrees with React initialization: stored=%s system=%s denied=%s",
    (stored, dark, denied) => {
      const win = browser(stored, dark, denied);
      const documentElement = root();
      vi.stubGlobal("window", win);
      runInNewContext(initialization, {
        window: win,
        document: { documentElement },
      });
      const expected = getInitialTheme();
      expect(documentElement.classList.toggle).toHaveBeenCalledWith(
        "dark",
        expected === "dark"
      );
      expect(documentElement.style.colorScheme).toBe(expected);
      expect(win.localStorage.setItem).not.toHaveBeenCalled();
    }
  );

  it("falls back to light if both storage and matchMedia are unavailable", () => {
    const documentElement = root();
    expect(() =>
      runInNewContext(initialization, {
        window: {},
        document: { documentElement },
      })
    ).not.toThrow();
    expect(documentElement.style.colorScheme).toBe("light");
  });
});

function palette(selector: string) {
  const values: Record<string, string> = {};
  parse(css).walkRules(rule => {
    if (rule.selector === ":root" || rule.selector === selector) {
      rule.walkDecls(declaration => {
        values[declaration.prop] = declaration.value;
      });
    }
  });
  return values;
}
function luminance(hex: string) {
  const channels = hex
    .replace("#", "")
    .match(/../g)!
    .map(value => {
      const channel = parseInt(value, 16) / 255;
      return channel <= 0.04045
        ? channel / 12.92
        : ((channel + 0.055) / 1.055) ** 2.4;
    });
  return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722;
}
function contrast(a: string, b: string) {
  const first = luminance(a);
  const second = luminance(b);
  return (Math.max(first, second) + 0.05) / (Math.min(first, second) + 0.05);
}

describe("complete theme palettes and nonobstructive control", () => {
  it.each([":root", ":root.dark"])(
    "keeps normal text contrast at least 4.5:1 in %s",
    selector => {
      const colors = palette(selector);
      const pairs = [
        ["--foreground", "--background"],
        ["--foreground", "--card"],
        ["--foreground", "--surface-soft"],
        ["--muted-foreground", "--background"],
        ["--muted-foreground", "--card"],
        ["--muted-foreground", "--surface-soft"],
        ["--muted-foreground", "--surface-accent"],
        ["--accent-text", "--surface-accent"],
        ["--display-muted", "--background"],
        ["--display-muted", "--surface-soft"],
        ["--display-muted", "--surface-accent"],
        ["--primary-foreground", "--primary"],
        ["--inverse-text", "--inverse-surface"],
        ["--inverse-muted", "--inverse-surface"],
        ["--sand-text", "--sand-surface"],
        ["--purple-text", "--purple-surface"],
        ["--destructive", "--error-surface"],
      ];
      for (const [text, surface] of pairs) {
        expect(
          contrast(colors[text], colors[surface]),
          `${selector}: ${text} on ${surface}`
        ).toBeGreaterThanOrEqual(4.5);
      }
    }
  );

  it("keeps the header sticky in normal flow and the control at a 44px touch height", () => {
    const sheet = parse(css);
    const declarations: Record<string, Record<string, string>> = {};
    sheet.walkRules(rule => {
      if (!rule.parent || rule.parent.type !== "root") return;
      declarations[rule.selector] = {};
      rule.walkDecls(declaration => {
        declarations[rule.selector][declaration.prop] = declaration.value;
      });
    });
    expect(declarations[".site-shell"].overflow).toBe("clip");
    expect(declarations[".site-header"].position).toBe("sticky");
    expect(declarations[".site-header"].top).toBe("0");
    expect(declarations[".dialog-toolbar"].position).toBe("sticky");
    expect(declarations[".launch-dialog"]["overflow-y"]).toBe("auto");
    expect(declarations[".theme-toggle"]["min-height"]).toBe("44px");
    expect(css).not.toContain("position: fixed");
    expect(css).not.toMatch(/font-weight:\s*[1-7]\d\d/);
    const existing = readFileSync(
      new URL("../client/src/index.css", import.meta.url),
      "utf8"
    );
    expect(existing).toContain("Archivo:wght@800;900");
    expect(existing).toContain("aspect-ratio: 9 / 19.5");
  });
});
