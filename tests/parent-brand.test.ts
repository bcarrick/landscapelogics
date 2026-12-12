import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { parse } from "postcss";
import { ParentBrandBanner } from "../client/src/components/Brand";
import { ThemeProvider } from "../client/src/contexts/ThemeContext";
import Home from "../client/src/pages/Home";
import { brand } from "../client/src/lib/brand";

const css = readFileSync(
  new URL("../client/src/theme.css", import.meta.url),
  "utf8"
);
const sheet = parse(css);

function declarations(selector: string) {
  const values: Record<string, string> = {};
  sheet.walkRules(rule => {
    if (rule.parent?.type !== "root" || !rule.selectors.includes(selector)) {
      return;
    }
    rule.walkDecls(declaration => {
      values[declaration.prop] = declaration.value;
    });
  });
  return values;
}

function contrast(first: string, second: string) {
  function luminance(hex: string) {
    const channels = hex.match(/[a-f\d]{2}/gi)!.map(value => {
      const channel = parseInt(value, 16) / 255;
      return channel <= 0.04045
        ? channel / 12.92
        : ((channel + 0.055) / 1.055) ** 2.4;
    });
    return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722;
  }
  const values = [luminance(first), luminance(second)].sort((a, b) => a - b);
  return (values[1] + 0.05) / (values[0] + 0.05);
}

const markup = () =>
  renderToStaticMarkup(
    createElement(ThemeProvider, {
      switchable: true,
      children: createElement(Home),
    })
  );

describe("PRIME Prototypes parent branding", () => {
  it("uses the user-specified HTTPS parent site", () => {
    expect(brand.companyUrl).toBe("https://PRIMEprototypes.com/");
    expect(new URL(brand.companyUrl).hostname).toBe("primeprototypes.com");
  });

  it("renders a linked parent wordmark before the primary navigation", () => {
    const banner = renderToStaticMarkup(createElement(ParentBrandBanner));
    expect(banner).toContain('href="https://PRIMEprototypes.com/"');
    expect(banner).toContain("A product of");
    expect(banner).toContain("PRIME");
    expect(banner).toContain("PROTOTYPES");
    expect(banner).toContain("Landscape Logics is a product of PRIME Prototypes");
    const header = markup().match(/<header[\s\S]*?<\/header>/)![0];
    expect(header.indexOf('class="parent-brand-banner"')).toBeLessThan(
      header.indexOf('class="header-inner"')
    );
    expect(header).toContain("Dark mode");
  });

  it("links the philosophy and prominent footer directly to the parent company", () => {
    const html = markup();
    const philosophy = html.match(
      /<section id="philosophy"[\s\S]*?<\/section>/
    )![0];
    const footer = html.match(/<footer[\s\S]*?<\/footer>/)![0];
    expect(philosophy).toContain('href="https://PRIMEprototypes.com/"');
    expect(philosophy).toContain("A PRIME PROTOTYPES PRODUCT");
    expect(philosophy).toContain("Landscape Logics is a product of PRIME Prototypes");
    expect(footer).toContain("THE COMPANY BEHIND LANDSCAPE LOGICS");
    expect(footer).toContain('class="parent-company-card"');
    expect(
      footer.match(/href="https:\/\/PRIMEprototypes.com\/"/g)
    ).toHaveLength(3);
    expect(footer).not.toContain("A little project by");
    expect(footer).not.toContain('aria-label="About PRIME Prototypes"');
  });

  it("preserves bold type, accessible touch targets and responsive branding", () => {
    expect(css).not.toMatch(/font-weight:\s*[1-7]\d\d/);
    expect(css).toContain(".parent-brand-inner:focus-visible");
    expect(css).toContain(".parent-company-wordmark:focus-visible");
    expect(css).toContain("scroll-padding-top: 172px");
    expect(css).toContain("scroll-padding-top: 148px");
    expect(css).toContain("min-height: 56px");
    for (const selector of [
      ".parent-brand-destination",
      ".parent-brand-reference",
      ".parent-company-wordmark",
      ".parent-company-visit",
    ]) {
      expect(
        parseInt(declarations(selector)["min-height"])
      ).toBeGreaterThanOrEqual(44);
    }
    const existing = readFileSync(
      new URL("../client/src/index.css", import.meta.url),
      "utf8"
    );
    expect(existing).toContain("Archivo:wght@800;900");
    expect(
      declarations(".parent-company-wordmark .prime-brand b")["font-weight"]
    ).toBe("900");
    expect(
      declarations(".parent-brand-reference:focus-visible")["outline-offset"]
    ).toBe("-3px");
    expect(declarations(".parent-company-visit")["max-width"]).toBe("100%");
    expect(declarations(".parent-company-visit > span")["overflow-wrap"]).toBe(
      "anywhere"
    );
    const mobileRules: Record<string, Record<string, string>> = {};
    sheet.walkAtRules("media", media => {
      if (media.params !== "(max-width: 650px)") return;
      media.walkRules(rule => {
        for (const selector of rule.selectors) {
          const values = (mobileRules[selector] ??= {});
          rule.walkDecls(declaration => {
            values[declaration.prop] = declaration.value;
          });
        }
      });
    });
    expect(mobileRules[".parent-brand-destination"]["min-width"]).toBe("44px");
    expect(mobileRules[".parent-brand-destination > span"].display).toBe(
      "none"
    );
    expect(mobileRules[".parent-company-visit"].width).toBe("100%");
    expect(
      mobileRules[".parent-company-wordmark .prime-brand b"]["font-size"]
    ).toBe("38px");
    expect(
      mobileRules[".philosophy-topline .parent-brand-reference"]["font-size"]
    ).toBe("10px");
  });

  it("scopes the distinct cobalt, warm-white and coral palette to PRIME only", () => {
    for (const selector of [
      ".parent-brand-banner",
      ".parent-company-card",
      ".parent-brand-reference",
    ]) {
      const colors = declarations(selector);
      expect(colors["--prime-cobalt"]).toBe("#3525c8");
      expect(colors["--prime-paper"]).toBe("#fff6ed");
      expect(colors["--prime-coral"]).toBe("#ff8d70");
      expect(colors.background).toBe("var(--prime-cobalt)");
      expect(colors.color).toBe("var(--prime-paper)");
    }
    for (const selector of [":root", ":root.dark"]) {
      const colors = declarations(selector);
      expect(Object.keys(colors).some(key => key.startsWith("--prime-"))).toBe(
        false
      );
    }
    expect(declarations(":root")["--inverse-surface"]).toBe("#204c36");
    expect(declarations(":root.dark")["--inverse-surface"]).toBe("#182f23");
    const parentStyles = css.slice(css.indexOf("/* PRIME has"));
    expect(parentStyles).not.toMatch(
      /var\(--(?:inverse-|forest|accent-text|ring)/
    );
    expect(declarations(".parent-company-card")["border-radius"]).toBe("0");
    expect(declarations(".parent-brand-reference")["border-radius"]).toBe("0");
    expect(declarations(".parent-company-card::after").background).toContain(
      "repeating-linear-gradient"
    );
    expect(declarations(".parent-company-card::after")["pointer-events"]).toBe(
      "none"
    );
  });

  it("keeps all parent text and interaction states above 4.5:1 in either theme", () => {
    const colors = declarations(".parent-brand-banner");
    const resolve = (value: string) => {
      const color = value.startsWith("var(")
        ? colors[value.slice(4, -1)]
        : value;
      expect(color).toMatch(/^#[a-f\d]{6}$/i);
      return color;
    };
    const states = [
      [".parent-brand-banner"],
      [".parent-brand-banner", ".parent-brand-descriptor"],
      [".parent-brand-banner", ".parent-brand-banner .prime-brand"],
      [".parent-brand-destination"],
      [
        ".parent-brand-destination",
        ".parent-brand-inner:hover .parent-brand-destination",
      ],
      [
        ".parent-brand-destination",
        ".parent-brand-inner:focus-visible .parent-brand-destination",
      ],
      [".parent-company-card"],
      [".parent-company-card", ".parent-company-card .eyebrow"],
      [".parent-company-card", ".parent-company-card p"],
      [".parent-company-card", ".parent-company-card .prime-brand"],
      [".parent-company-visit"],
      [".parent-company-visit", ".parent-company-visit:hover"],
      [".parent-company-visit", ".parent-company-visit:focus-visible"],
      [".parent-brand-reference"],
      [".parent-brand-reference", ".parent-brand-reference:hover"],
      [".parent-brand-reference", ".parent-brand-reference:focus-visible"],
      [
        ".parent-brand-reference",
        ".parent-brand-reference:hover",
        ".parent-brand-reference:hover:focus-visible",
      ],
    ];
    for (const selectors of states) {
      const state = Object.assign({}, ...selectors.map(declarations));
      expect(
        contrast(resolve(state.color), resolve(state.background)),
        selectors.join(" + ")
      ).toBeGreaterThanOrEqual(4.5);
    }
    for (const [focusSelector, surfaceSelector] of [
      [".parent-brand-inner:focus-visible", ".parent-brand-banner"],
      [".parent-company-wordmark:focus-visible", ".parent-company-card"],
      [".parent-company-visit:focus-visible", ".parent-company-card"],
      [".parent-brand-reference:focus-visible", ".parent-brand-reference"],
      [
        ".parent-brand-reference:hover:focus-visible",
        ".parent-brand-reference:hover",
      ],
    ]) {
      const focus = declarations(focusSelector);
      const outline =
        focus["outline-color"] ?? focus.outline.split(" ").at(-1)!;
      expect(
        contrast(
          resolve(outline),
          resolve(declarations(surfaceSelector).background)
        ),
        focusSelector
      ).toBeGreaterThanOrEqual(4.5);
    }
    // This sublabel must follow the button's inverted hover/focus text color.
    expect(declarations(".parent-company-visit > span > span").color).toBe(
      "inherit"
    );
  });

  it("keeps both header rows in flow and caps the menu below the complete header", () => {
    expect(css).toMatch(/\.site-header\s*\{[^}]*height:\s*auto/);
    expect(css).toMatch(
      /\.header-inner\s*\{[^}]*height:\s*var\(--header-navigation-height\)/
    );
    expect(css).toContain("--header-navigation-height: 98px");
    expect(css).toContain("--header-navigation-height: 80px");
    expect(css).toContain("--header-navigation-height: 76px");
    expect(css).toContain("--parent-brand-row-height: 57px");
    expect(css.replace(/\s+/g, " ")).toContain(
      "- var(--parent-brand-row-height) - 1px"
    );
    expect(css).not.toMatch(/max-height:\s*calc\(100dvh - (98|76|132)px\)/);
  });
});
