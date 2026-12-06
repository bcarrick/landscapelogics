import { describe, expect, it } from "vitest";
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import Testimonials from "../client/src/components/Testimonials";

const render = () => renderToStaticMarkup(createElement(Testimonials));

describe("solo-operator testimonials", () => {
  it("includes both requested names and exactly two testimonial cards", () => {
    const html = render();
    expect(html).toContain("Dan Armstrong");
    expect(html).toContain("Katie Short");
    expect(html.match(/<blockquote>/g)).toHaveLength(2);
    expect(html.match(/Solo property-care operator/g)).toHaveLength(2);
  });

  it("prominently distinguishes drafted sample quotes from verified feedback", () => {
    const html = render();
    expect(html).toContain("PENDING CUSTOMER APPROVAL");
    expect(html.match(/SAMPLE COPY/g)).toHaveLength(2);
    expect(html.match(/Sample profile/g)).toHaveLength(2);
    expect(html).toContain("not verified customer feedback");
    expect(html).toContain("approved words");
  });

  it("uses accessible quote markup without invented customer photos or ratings", () => {
    const html = render();
    expect(html).toContain('id="testimonials"');
    expect(html).toContain('aria-describedby="testimonials-note"');
    expect(html.match(/<figcaption>/g)).toHaveLength(2);
    expect(html).not.toContain("<img");
    expect(html).not.toContain("Verified customer");
    expect(html).not.toContain("5 stars");
  });
});
