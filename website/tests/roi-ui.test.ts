import { describe, expect, it } from "vitest";
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import RoiCalculator from "../client/src/components/RoiCalculator";

const render = () =>
  renderToStaticMarkup(
    createElement(RoiCalculator, { onLaunch: () => undefined })
  );

describe("property-care calculator public markup", () => {
  it("prerenders the default annual estimate without requiring JavaScript", () => {
    const html = render();
    expect(html).toContain('id="calculator"');
    expect(html).toContain("$2,100");
    expect(html).toContain("60");
    expect(html).toContain(
      'aria-label="Estimated annual time value in US dollars"'
    );
    expect(html).toContain('aria-live="polite"');
  });

  it("provides labeled bounded inputs and a seasonal working-week choice", () => {
    const html = render();
    expect(html.match(/type="range"/g)).toHaveLength(4);
    for (const id of [
      "roi-team",
      "roi-admin",
      "roi-reduction",
      "roi-rate",
      "roi-weeks",
    ]) {
      expect(html).toContain(`for="${id}"`);
      expect(html).toContain(`id="${id}"`);
    }
    expect(html).toContain('max="75"');
    expect(html).toContain('value="48" selected=""');
  });

  it("offers period selection, example presets, reset, and launch access", () => {
    const html = render();
    for (const text of [
      "Monthly",
      "Yearly",
      "Solo operator",
      "Small crew",
      "Reset",
      "Help us build a simpler workday",
    ])
      expect(html).toContain(text);
    expect(html).toContain('aria-label="Display estimate by period"');
    expect(html).toContain('aria-pressed="true">Yearly');
  });

  it("labels assumptions honestly and makes the arithmetic available", () => {
    const html = render();
    expect(html).toContain("ILLUSTRATIVE ESTIMATE");
    expect(html).toContain("See how it&#x27;s calculated");
    expect(html).toContain(
      "Landscape Logics&#x27;s time savings have not been measured"
    );
    expect(html).toContain("Monthly estimates are annual totals divided by 12");
    expect(html).toContain("not profit, cash savings, or a percentage ROI");
    expect(html).toContain("aren&#x27;t collected or saved");
  });
});
