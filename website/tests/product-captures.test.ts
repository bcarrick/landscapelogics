import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";
import {
  DesktopPreview,
  PhonePreview,
  phoneCaptures,
  productCaptures,
} from "../client/src/components/ProductPreview";
import SignatureShowcase from "../client/src/components/SignatureShowcase";

const root = resolve(import.meta.dirname, "..");
const read = (path: string) => readFileSync(resolve(root, path), "utf8");
const webp = (src: string) => resolve(root, `client/public${src}`);

describe("real product screenshots of the current build", () => {
  it("renders the Studio split view by default with accessible controls", () => {
    const html = renderToStaticMarkup(createElement(DesktopPreview));
    expect(html).toContain("/product-captures/landscape-logics-studio-split.webp");
    expect(html).toContain("Landscape Logics Studio");
    expect(html).toContain('aria-label="Choose a real product screenshot"');
    expect(html.match(/aria-pressed="true"/g)).toHaveLength(1);
    expect(html.match(/aria-pressed="false"/g)).toHaveLength(
      productCaptures.length - 1
    );
    expect(html).toContain("Full-size image");
    expect(html).toContain('rel="noopener noreferrer"');
    expect(html).toContain('class="browser-frame"');
  });

  it("uses a real Field phone capture at its native size", () => {
    const html = renderToStaticMarkup(createElement(PhonePreview));
    expect(html).toContain("/product-captures/landscape-logics-field-phone-map.webp");
    expect(html).toContain('width="860" height="1864"');
    expect(html).not.toContain("Today's jobs");
  });

  it("describes every gallery view as an actual capture and keeps its aspect ratio", () => {
    expect(new Set(productCaptures.map(c => c.id)).size).toBe(
      productCaptures.length
    );
    expect(productCaptures.length).toBeGreaterThanOrEqual(4);
    for (const capture of productCaptures) {
      expect(capture.alt).toContain("Actual Landscape Logics");
      expect(capture.width / capture.height).toBe(1.6);
      expect(capture.src).toMatch(/^\/product-captures\/landscape-logics-/);
    }
  });

  it("ships every referenced capture as a real WebP", () => {
    const sources = [
      ...productCaptures.map(c => c.src),
      ...Object.values(phoneCaptures).map(c => c.src),
    ];
    for (const src of sources) {
      const bytes = readFileSync(webp(src));
      expect(bytes.toString("ascii", 0, 4)).toBe("RIFF");
      expect(bytes.toString("ascii", 8, 12)).toBe("WEBP");
      expect(bytes.length).toBeGreaterThan(20000);
    }
  });

  it("no longer ships the old Groundwork-era captures", () => {
    for (const name of [
      "studio-glamour",
      "field-glamour",
      "studio-sample-backyard",
      "field-practice-map",
      "field-practice-notes",
    ]) {
      expect(
        existsSync(webp(`/product-captures/landscape-logics-${name}.webp`))
      ).toBe(false);
    }
    expect(read("PRODUCT_CAPTURES.json")).not.toMatch(/groundwork/i);
  });

  it("features Studio and Field together, both unedited", () => {
    const html = renderToStaticMarkup(createElement(SignatureShowcase));
    expect(html).toContain("/product-captures/landscape-logics-studio-split.webp");
    expect(html).toContain("/product-captures/landscape-logics-field-phone-notes.webp");
    expect(html).toContain('class="browser-frame signature-browser"');
    const home = read("client/src/pages/Home.tsx");
    expect(home.indexOf("<SignatureShowcase />")).toBeLessThan(
      home.indexOf("<DesktopPreview />")
    );
    expect(home).toContain("the interfaces");
    expect(home).toContain("inside them are untouched");
  });

  it("keeps heavy typography and never filters the screenshots", () => {
    for (const path of [
      "client/src/components/ProductPreview.css",
      "client/src/components/SignatureShowcase.css",
    ]) {
      const css = read(path);
      expect(css).not.toMatch(/font-weight:\s*[1-7]00/);
      expect(css).not.toMatch(/filter:/);
    }
    expect(read("client/src/components/ProductPreview.css")).toContain(
      "var(--primary-foreground"
    );
  });
});

describe("how each platform is offered", () => {
  const home = read("client/src/pages/Home.tsx");

  it("marks iPhone and Mac as invite-only through TestFlight, with no download", () => {
    expect(home).toContain("Invite only · TestFlight");
    expect(home).toContain("Request a TestFlight invite");
    expect(home).toMatch(/name: "Mac"/);
    expect(home).not.toMatch(/apps\.apple\.com|testflight\.apple\.com/);
  });

  it("says the web app is live and links to it", () => {
    expect(home).toContain("Live · invite-only beta");
    expect(home).toContain("Open Studio");
    expect(home).not.toContain("public web app are linked yet");
    expect(read("client/src/lib/brand.ts")).not.toContain(
      "public web release yet"
    );
  });
});
