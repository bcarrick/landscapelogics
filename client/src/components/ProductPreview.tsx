import { useState } from "react";
import { ArrowUpRight, Camera, Check } from "lucide-react";

export const productCaptures = [
  {
    id: "studio",
    label: "Studio design",
    title: "From a site plan to the bigger picture.",
    description: "Landscape Logics Studio · Browser build · Built-in Sample Backyard",
    src: "/manus-storage/public/groundwork-studio-sample-backyard_5a8adba1.webp",
    alt: "Actual Landscape Logics Studio browser interface showing the built-in Sample Backyard in a split 2D site plan and 3D landscape editor.",
    width: 1440,
    height: 900,
  },
  {
    id: "field-map",
    label: "Field map",
    title: "A real place for the details you find outside.",
    description: "Landscape Logics Field · Browser build · Fictional practice visit",
    src: "/manus-storage/public/groundwork-field-desktop-map_0d8b5460.webp",
    alt: "Actual Landscape Logics Field browser interface showing a fictional practice property's site map, lawn and planting-bed zones, and field mapping tools.",
    width: 1600,
    height: 1000,
  },
  {
    id: "field-notes",
    label: "Visit notes",
    title: "Keep the observation. Keep the context.",
    description:
      "Landscape Logics Field · Browser build · Practice visit notes and checklist",
    src: "/manus-storage/public/groundwork-field-desktop-notes_c0bfaef9.webp",
    alt: "Actual Landscape Logics Field browser interface with visit notes, a zone selector, record-memo control, and a proposal checklist on a fictional practice visit.",
    width: 1600,
    height: 1000,
  },
  {
    id: "pipeline",
    label: "Project pipeline",
    title: "See where the next project stands.",
    description:
      "Landscape Logics Studio · Browser build · Empty local project workspace",
    src: "/manus-storage/public/groundwork-studio-projects_6e1f1bdb.webp",
    alt: "Actual Landscape Logics Studio browser home screen with its project pipeline, client directory navigation, property capture, sample design, and project-file controls.",
    width: 1600,
    height: 1000,
  },
] as const;

export function PhonePreview() {
  return (
    <div
      className="phone-device real-phone-preview"
      aria-label="Actual Landscape Logics Field browser screenshot at phone size, using a fictional practice visit"
    >
      <img
        className="phone-capture"
        src="/manus-storage/public/groundwork-field-practice-map_53150514.webp"
        width={860}
        height={1864}
        alt="Real Landscape Logics Field practice-map screen captured from the compiled browser app, with Back lawn and Entry bed zones."
        decoding="async"
      />
    </div>
  );
}

export function DesktopPreview() {
  const [activeId, setActiveId] = useState<string>(productCaptures[0].id);
  const active =
    productCaptures.find(capture => capture.id === activeId) ??
    productCaptures[0];
  return (
    <div className="desktop-preview screenshot-gallery">
      <div className="capture-toolbar">
        <span>
          <Camera size={14} aria-hidden="true" /> ACTUAL APP CAPTURES
        </span>
        <span className="capture-source-status">
          <Check size={13} aria-hidden="true" /> Built from source
        </span>
      </div>
      <div
        className="capture-navigation"
        role="group"
        aria-label="Choose a real product screenshot"
      >
        {productCaptures.map(capture => (
          <button
            type="button"
            key={capture.id}
            aria-pressed={active.id === capture.id}
            aria-controls="product-capture-image"
            onClick={() => setActiveId(capture.id)}
          >
            {capture.label}
          </button>
        ))}
      </div>
      <figure className="capture-figure">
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
