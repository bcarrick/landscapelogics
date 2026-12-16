import { useState, type ReactNode } from "react";
import { ArrowUpRight } from "lucide-react";

// Real captures of the current Studio and Field builds with their built-in sample data, retaken by
// .github/workflows/landing-captures.yml. See SOURCES.md and PRODUCT_CAPTURES.json.
export const capture = (name: string) =>
  `/product-captures/landscape-logics-${name}.webp`;

export const productCaptures = [
  {
    id: "studio",
    label: "Studio design",
    product: "Landscape Logics Studio",
    title: "Plan and 3D, side by side.",
    description:
      "Studio's split site plan and live 3D view of the built-in Sample Backyard.",
    src: capture("studio-split"),
    alt: "Actual Landscape Logics Studio interface showing the built-in Sample Backyard as a 2D site plan beside a live 3D view.",
    width: 2400,
    height: 1500,
  },
  {
    id: "studio-3d",
    label: "3D view",
    product: "Landscape Logics Studio",
    title: "Walk the client through it.",
    description: "The same Sample Backyard in Studio's full 3D view.",
    src: capture("studio-3d"),
    alt: "Actual Landscape Logics Studio interface showing the built-in Sample Backyard in its full 3D view.",
    width: 2400,
    height: 1500,
  },
  {
    id: "pipeline",
    label: "Pipeline",
    product: "Landscape Logics Studio",
    title: "See where every project stands.",
    description:
      "Studio's project pipeline, from lead to construction, with the sample project.",
    src: capture("studio-pipeline"),
    alt: "Actual Landscape Logics Studio project pipeline with pipeline totals, stage columns and the Sample Backyard project in Designing.",
    width: 2400,
    height: 1500,
  },
  {
    id: "field-map",
    label: "Field map",
    product: "Landscape Logics Field",
    title: "Map the site while you're on it.",
    description:
      "Field's site map, zones and tools on its built-in practice property.",
    src: capture("field-desktop-map"),
    alt: "Actual Landscape Logics Field interface showing the practice property's site map, lawn and planting-bed zones, and mapping tools.",
    width: 2400,
    height: 1500,
  },
  {
    id: "field-notes",
    label: "Visit notes",
    product: "Landscape Logics Field",
    title: "Keep the note with the place.",
    description:
      "A note pinned to a zone and the proposal checklist on the practice visit.",
    src: capture("field-desktop-notes"),
    alt: "Actual Landscape Logics Field interface with a note pinned to the Back lawn zone and the proposal checklist on the practice visit.",
    width: 2400,
    height: 1500,
  },
] as const;

export const phoneCaptures = {
  map: {
    src: capture("field-phone-map"),
    alt: "Actual Landscape Logics Field practice-visit site map at phone size, with Back lawn and Entry bed zones.",
  },
  notes: {
    src: capture("field-phone-notes"),
    alt: "Actual Landscape Logics Field visit notes at phone size, with a note pinned to the Back lawn zone.",
  },
} as const;

/** A plain window frame around a real capture. The capture inside is shown whole and unedited. */
export function BrowserFrame({
  title,
  children,
  className = "",
}: {
  title: string;
  children: ReactNode;
  className?: string;
}) {
  return (
    <div className={`browser-frame ${className}`.trim()}>
      <div className="browser-bar" aria-hidden="true">
        <span className="browser-dots">
          <i />
          <i />
          <i />
        </span>
        <span className="browser-title">{title}</span>
      </div>
      {children}
    </div>
  );
}

export function PhonePreview({
  view = "map",
}: {
  view?: keyof typeof phoneCaptures;
}) {
  const shot = phoneCaptures[view];
  return (
    <div
      className="phone-device real-phone-preview"
      aria-label="Actual Landscape Logics Field screenshot at phone size, using the built-in practice visit"
    >
      <img
        className="phone-capture"
        src={shot.src}
        width={860}
        height={1864}
        alt={shot.alt}
        decoding="async"
      />
    </div>
  );
}

export function DesktopPreview() {
  const [activeId, setActiveId] = useState<string>(productCaptures[0].id);
  const active =
    productCaptures.find(item => item.id === activeId) ?? productCaptures[0];
  return (
    <div className="screenshot-gallery">
      <div
        className="capture-navigation"
        role="group"
        aria-label="Choose a real product screenshot"
      >
        {productCaptures.map(item => (
          <button
            type="button"
            key={item.id}
            aria-pressed={active.id === item.id}
            aria-controls="product-capture-image"
            onClick={() => setActiveId(item.id)}
          >
            {item.label}
          </button>
        ))}
      </div>
      <figure className="capture-figure">
        <BrowserFrame title={active.product}>
          <img
            id="product-capture-image"
            key={active.id}
            src={active.src}
            width={active.width}
            height={active.height}
            alt={active.alt}
            loading="lazy"
            decoding="async"
          />
        </BrowserFrame>
        <figcaption className="capture-caption">
          <div aria-live="polite" aria-atomic="true">
            <h3>{active.title}</h3>
            <p>{active.description}</p>
          </div>
          <a
            href={active.src}
            target="_blank"
            rel="noopener noreferrer"
            aria-label={`Open full-size ${active.label.toLowerCase()} screenshot in a new tab`}
          >
            Full-size image <ArrowUpRight size={14} aria-hidden="true" />
          </a>
        </figcaption>
      </figure>
    </div>
  );
}
