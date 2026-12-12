import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";
import {
  DesktopPreview,
  PhonePreview,
  productCaptures,
} from "../client/src/components/ProductPreview";
import SignatureShowcase, {
  signatureCaptures,
} from "../client/src/components/SignatureShowcase";

const root = resolve(import.meta.dirname, "..");

describe("real source-built product screenshots", () => {
  it("renders the actual Studio screenshot by default with accessible alternatives", () => {
    const html = renderToStaticMarkup(createElement(DesktopPreview));
    expect(html).toContain("ACTUAL APP CAPTURES");
    expect(html).toContain("/product-captures/landscape-logics-studio-sample-backyard.webp");
    expect(html).toContain("Built-in Sample Backyard");
    expect(html).toContain('aria-label="Choose a real product screenshot"');
    expect(html.match(/aria-pressed="true"/g)).toHaveLength(1);
    expect(html.match(/aria-pressed="false"/g)).toHaveLength(3);
    expect(html).toContain("Full-size image");
    expect(html).toContain('rel="noopener noreferrer"');
    expect(html).not.toContain("Oliver Residence");
    expect(html).not.toContain("Interactive concept");
  });

  it("uses the real Field phone capture rather than the invented job-list interface", () => {
    const html = renderToStaticMarkup(createElement(PhonePreview));
    expect(html).toContain("/product-captures/landscape-logics-field-practice-map.webp");
    expect(html).toContain("browser screenshot at phone size");
    expect(html).toContain('width="860" height="1864"');
    expect(html).not.toContain("Today's jobs");
    expect(html).not.toContain("Illustrative Landscape Logics");
  });

  it("identifies every gallery view as a browser build and preserves the original aspect ratio", () => {
    expect(new Set(productCaptures.map(capture => capture.id)).size).toBe(4);
    for (const capture of productCaptures) {
      expect(capture.description).toContain("Browser build");
      expect(capture.alt).toContain("Actual Landscape Logics");
      expect(capture.width / capture.height).toBe(1.6);
      expect(capture.src).toMatch(/^\/product-captures\/landscape-logics-/);
    }
  });

  it("retains actual WebP image backups for portable source and accurate provenance", () => {
    for (const name of [
      "landscape-logics-studio-sample-backyard",
      "landscape-logics-field-practice-map",
      "landscape-logics-field-practice-notes",
      "landscape-logics-field-desktop-map",
      "landscape-logics-field-desktop-notes",
      "landscape-logics-studio-projects",
    ]) {
      const bytes = readFileSync(
        resolve(root, `client/public/product-captures/${name}.webp`)
      );
      expect(bytes.toString("ascii", 0, 4)).toBe("RIFF");
      expect(bytes.toString("ascii", 8, 12)).toBe("WEBP");
      expect(bytes.length).toBeGreaterThan(10000);
    }
  });

  it("features both glamorized presentation captures and links their untouched originals", () => {
    const html = renderToStaticMarkup(createElement(SignatureShowcase));
    expect(html).toContain("/product-captures/landscape-logics-studio-glamour.webp");
    expect(html).toContain("/product-captures/landscape-logics-field-glamour.webp");
    expect(html.match(/width="2560" height="1440"/g)).toHaveLength(2);
    expect(html.match(/aria-label="Open the untouched Landscape Logics/g)).toHaveLength(
      2
    );
    expect(html).toContain("/product-captures/landscape-logics-studio-sample-backyard.webp");
    expect(html).toContain("/product-captures/landscape-logics-field-desktop-map.webp");
    expect(html).toContain("The app UI is unchanged");
    expect(html).not.toContain("Oliver Residence");
    expect(signatureCaptures).toHaveLength(2);
    for (const capture of signatureCaptures) {
      expect(capture.alt).toContain("actual Landscape Logics");
      expect(capture.width / capture.height).toBeCloseTo(16 / 9, 5);
      expect(capture.src).toMatch(/^\/product-captures\/landscape-logics-/);
      expect(capture.original).toMatch(/^\/product-captures\/landscape-logics-/);
    }
    for (const name of [
      "landscape-logics-studio-glamour",
      "landscape-logics-field-glamour",
    ]) {
      const bytes = readFileSync(
        resolve(root, `client/public/product-captures/${name}.webp`)
      );
      expect(bytes.toString("ascii", 0, 4)).toBe("RIFF");
      expect(bytes.toString("ascii", 8, 12)).toBe("WEBP");
      expect(bytes.length).toBeGreaterThan(50000);
    }
  });

  it("places the featured showcase above the raw capture gallery", () => {
    const home = readFileSync(
      resolve(root, "client/src/pages/Home.tsx"),
      "utf8"
    );
    const showcase = readFileSync(
      resolve(root, "client/src/components/SignatureShowcase.css"),
      "utf8"
    );
    expect(home).toContain("<SignatureShowcase />");
    expect(home.indexOf("<SignatureShowcase />")).toBeLessThan(
      home.indexOf("<DesktopPreview />")
    );
    expect(home).toContain("the interfaces inside them are");
    expect(showcase).not.toMatch(/font-weight:\s*[1-7]00/);
    expect(showcase).toContain("var(--foreground");
  });

  it("removes obsolete screenshot blockers and keeps theme-aware heavy gallery typography", () => {
    const home = readFileSync(
      resolve(root, "client/src/pages/Home.tsx"),
      "utf8"
    );
    const css = readFileSync(
      resolve(root, "client/src/components/ProductPreview.css"),
      "utf8"
    );
    expect(home).not.toContain("will be added when repository access");
    expect(home).toMatch(/not native\s+iOS or Android/);
    expect(css).toContain("var(--foreground");
    expect(css).toContain("var(--primary-foreground");
    expect(css).not.toMatch(/font-weight:\s*[1-7]00/);
    expect(css).not.toMatch(/filter:/);
  });
});
