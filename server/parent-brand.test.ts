import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { ParentBrandBanner } from "../client/src/components/Brand";
import { ThemeProvider } from "../client/src/contexts/ThemeContext";
import Home from "../client/src/pages/Home";
import { brand } from "../client/src/lib/brand";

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
    expect(banner).toContain("Groundwork is a product of PRIME Prototypes");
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
    expect(philosophy).toContain("Groundwork is a product of PRIME Prototypes");
    expect(footer).toContain("THE COMPANY BEHIND GROUNDWORK");
    expect(footer).toContain('class="parent-company-card"');
    expect(
      footer.match(/href="https:\/\/PRIMEprototypes.com\/"/g)
    ).toHaveLength(3);
    expect(footer).not.toContain("A little project by");
    expect(footer).not.toContain('aria-label="About PRIME Prototypes"');
  });

  it("preserves bold type, accessible touch targets and responsive branding", () => {
    const css = readFileSync(
      new URL("../client/src/theme.css", import.meta.url),
      "utf8"
    );
    expect(css).not.toMatch(/font-weight:\s*[1-7]\d\d/);
    expect(css).toContain(".parent-brand-inner:focus-visible");
    expect(css).toContain(".parent-company-wordmark:focus-visible");
    expect(css).toContain("scroll-padding-top: 172px");
    expect(css).toContain("scroll-padding-top: 148px");
    expect(css).toContain("min-height: 56px");
    expect(css).toContain("var(--inverse-text)");
    expect(css).toContain("var(--inverse-surface)");
  });

  it("keeps both header rows in flow and caps the menu below the complete header", () => {
    const css = readFileSync(
      new URL("../client/src/theme.css", import.meta.url),
      "utf8"
    );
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
