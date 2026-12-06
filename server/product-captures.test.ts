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

const root = resolve(import.meta.dirname, "..");

describe("real source-built product screenshots", () => {
  it("renders the actual Studio screenshot by default with accessible alternatives", () => {
    const html = renderToStaticMarkup(createElement(DesktopPreview));
    expect(html).toContain("ACTUAL APP CAPTURES");
    expect(html).toContain("groundwork-studio-sample-backyard_5a8adba1.webp");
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
    expect(html).toContain("groundwork-field-practice-map_53150514.webp");
    expect(html).toContain("browser screenshot at phone size");
    expect(html).toContain('width="860" height="1864"');
    expect(html).not.toContain("Today's jobs");
    expect(html).not.toContain("Illustrative Groundwork");
  });

  it("identifies every gallery view as a browser build and preserves the original aspect ratio", () => {
    expect(new Set(productCaptures.map(capture => capture.id)).size).toBe(4);
    for (const capture of productCaptures) {
      expect(capture.description).toContain("Browser build");
      expect(capture.alt).toContain("Actual Groundwork");
      expect(capture.width / capture.height).toBe(1.6);
      expect(capture.src).toMatch(/^\/manus-storage\/public\/groundwork-/);
    }
  });

  it("retains actual WebP image backups for portable source and accurate provenance", () => {
    for (const name of [
      "groundwork-studio-sample-backyard",
      "groundwork-field-practice-map",
      "groundwork-field-practice-notes",
      "groundwork-field-desktop-map",
      "groundwork-field-desktop-notes",
      "groundwork-studio-projects",
    ]) {
      const bytes = readFileSync(
        resolve(root, `client/public/product-captures/${name}.webp`)
      );
      expect(bytes.toString("ascii", 0, 4)).toBe("RIFF");
      expect(bytes.toString("ascii", 8, 12)).toBe("WEBP");
      expect(bytes.length).toBeGreaterThan(10000);
    }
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
    expect(home).toContain("not native iOS or Android");
    expect(css).toContain("var(--foreground");
    expect(css).toContain("var(--primary-foreground");
    expect(css).not.toMatch(/font-weight:\s*[1-7]00/);
    expect(css).not.toMatch(/filter:/);
  });
});
