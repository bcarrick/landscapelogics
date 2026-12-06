import { Quote, Sprout } from "lucide-react";

const testimonials = [
  {
    name: "Dan Armstrong",
    initials: "DA",
    quote:
      "When you're the crew and the office, simple matters. A clear place for jobs and customer details is exactly the kind of tool I'd want in my pocket.",
    theme: "light",
  },
  {
    name: "Katie Short",
    initials: "KS",
    quote:
      "I don't need software that runs a big company. I need something that helps me keep the day's work and my customers straight—without becoming another job.",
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
        presenting them as real endorsements.
      </p>
    </section>
  );
}
