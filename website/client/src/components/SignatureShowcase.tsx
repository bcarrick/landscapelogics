import { ClipboardList, Layers3, Route } from "lucide-react";
import { BrowserFrame, PhonePreview, productCaptures } from "./ProductPreview";

const studio = productCaptures[0];

const highlights = [
  {
    icon: <Layers3 size={20} strokeWidth={1.8} />,
    title: "Studio at the desk",
    text: "Site plan and 3D together, with estimates and proposals beside the design.",
  },
  {
    icon: <ClipboardList size={20} strokeWidth={1.8} />,
    title: "Field at the property",
    text: "Zones, pins, photos and notes, kept with the place you found them.",
  },
  {
    icon: <Route size={20} strokeWidth={1.8} />,
    title: "One handoff",
    text: "Bring the visit into Studio and start the design from what you saw.",
  },
];

/** The featured view: Studio's editor with Field on a phone in front of it. Both are real, unedited captures. */
export default function SignatureShowcase() {
  return (
    <div className="signature-showcase" aria-labelledby="signature-heading">
      <div className="signature-intro">
        <span className="eyebrow">STUDIO + FIELD</span>
        <h3 id="signature-heading">
          Plan it at the desk.
          <br />
          Walk it on site.
        </h3>
        <p>
          Two apps, one project: design the whole property in Studio, then take
          the details in hand with Field.
        </p>
      </div>
      <div className="signature-stage">
        <BrowserFrame title={studio.product} className="signature-browser">
          <img
            src={studio.src}
            width={studio.width}
            height={studio.height}
            alt={studio.alt}
            loading="lazy"
            decoding="async"
          />
        </BrowserFrame>
        <div className="signature-phone">
          <PhonePreview view="notes" />
        </div>
      </div>
      <ul className="signature-highlights">
        {highlights.map(item => (
          <li key={item.title}>
            <span className="signature-icon" aria-hidden="true">
              {item.icon}
            </span>
            <div>
              <h4>{item.title}</h4>
              <p>{item.text}</p>
            </div>
          </li>
        ))}
      </ul>
    </div>
  );
}
