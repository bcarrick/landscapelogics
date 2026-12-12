import { ArrowUpRight } from "lucide-react";

const signatures = [
  {
    id: "studio",
    index: "01",
    product: "Landscape Logics Studio",
    title: "See the whole picture.",
    description:
      "A split 2D site plan and 3D landscape view of the built-in Sample Backyard.",
    src: "/manus-storage/public/groundwork-studio-glamour_ee2edc11.webp",
    original:
      "/manus-storage/public/groundwork-studio-sample-backyard_5a8adba1.webp",
    alt: "Glamorized presentation of the actual Landscape Logics Studio browser editor, showing the Sample Backyard's 2D site plan and 3D landscape view inside a dark forest-green frame.",
    width: 2560,
    height: 1440,
  },
  {
    id: "field",
    index: "02",
    product: "Landscape Logics Field",
    title: "Bring the site into focus.",
    description:
      "Mapped zones, pins, and field tools on a fictional practice property.",
    src: "/manus-storage/public/groundwork-field-glamour_64eef6aa.webp",
    original:
      "/manus-storage/public/groundwork-field-desktop-map_0d8b5460.webp",
    alt: "Glamorized presentation of the actual Landscape Logics Field browser map, showing the practice property's lawn and entry-bed zones inside an ivory and sage frame.",
    width: 2560,
    height: 1440,
  },
] as const;

export const signatureCaptures = signatures;

export default function SignatureShowcase() {
  return (
    <div className="signature-showcase" aria-labelledby="signature-heading">
      <div className="signature-intro">
        <span className="eyebrow">SIGNATURE VIEWS</span>
        <h3 id="signature-heading">
          The work,
          <br />
          in focus.
        </h3>
        <p>
          Two views of the same idea: plan the whole property, then walk it with
          the details in hand.
        </p>
      </div>
      <div className="signature-list">
        {signatures.map(item => (
          <figure className="signature-card" key={item.id}>
            <div className="signature-label">
              <span>
                {item.index} / {item.product}
              </span>
              <span>Actual browser capture</span>
            </div>
            <img
              src={item.src}
              width={item.width}
              height={item.height}
              alt={item.alt}
              loading="lazy"
              decoding="async"
            />
            <figcaption>
              <div className="signature-copy">
                <h4>{item.title}</h4>
                <p>{item.description}</p>
              </div>
              <div className="signature-meta">
                <span>
                  Presentation frame added around the interface. The app UI is
                  unchanged.
                </span>
                <a
                  href={item.original}
                  target="_blank"
                  rel="noopener noreferrer"
                  aria-label={`Open the untouched ${item.product} browser capture in a new tab`}
                >
                  Untouched capture <ArrowUpRight size={14} aria-hidden="true" />
                </a>
              </div>
            </figcaption>
          </figure>
        ))}
      </div>
    </div>
  );
}
