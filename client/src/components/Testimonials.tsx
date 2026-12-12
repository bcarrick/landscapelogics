import { Quote, Sprout } from "lucide-react";

const testimonials = [
  {
    name: "Dan Armstrong",
    initials: "DA",
    quote:
      "As a one-person crew, I'd love to spend less time invoicing and following up with clients, and more time on the work outside. That's the simpler workday I'd hope for.",
    theme: "light",
  },
  {
    name: "Katie Short",
    initials: "KS",
    quote:
      "My ideal working day would mean less time on invoicing and back-and-forth with clients. I'd want a simpler way to stay in touch without admin taking over my evening.",
    theme: "sage",
  },
];

export default function Testimonials() {
  return (
    <section
      id="testimonials"
      className="testimonials-section section-width"
      aria-labelledby="testimonials-heading"
      aria-describedby="testimonials-note"
    >
      <div className="testimonials-heading">
        <div>
          <span className="eyebrow">FOR THE ONE-PERSON CREW</span>
          <h2 id="testimonials-heading">
            Small operation.
            <br />
            <span>Big things to get done.</span>
          </h2>
        </div>
        <div className="testimonials-intro">
          <Sprout size={25} />
          <p>
            A business with your name on it.
            <br />
            Tools that put your working day first.
          </p>
        </div>
      </div>
      <div className="testimonials-status">
        <span />
        SAMPLE TESTIMONIALS · PENDING CUSTOMER APPROVAL
      </div>
      <div className="testimonials-grid">
        {testimonials.map(item => (
          <figure
            key={item.name}
            className={`testimonial-card testimonial-${item.theme}`}
          >
            <div className="testimonial-card-top">
              <Quote size={29} strokeWidth={2.5} aria-hidden="true" />
              <span>SAMPLE COPY</span>
            </div>
            <blockquote>
              <p>“{item.quote}”</p>
            </blockquote>
            <figcaption>
              <span className="testimonial-avatar" aria-hidden="true">
                {item.initials}
              </span>
              <div>
                <h3>{item.name}</h3>
                <p>
                  Solo property-care operator<span>Sample profile</span>
                </p>
              </div>
            </figcaption>
          </figure>
        ))}
      </div>
      <p id="testimonials-note" className="testimonials-note">
        These quotes are illustrative draft copy, not verified customer
        feedback. Replace them with Dan and Katie's approved words before
        presenting them as real endorsements. They describe hoped-for time
        savings, not measured results or a claim that Landscape Logics currently
        provides invoicing or client-messaging features.
      </p>
    </section>
  );
}
