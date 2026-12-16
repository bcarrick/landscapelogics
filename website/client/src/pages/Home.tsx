import { useRef, useState } from "react";
import {
  ArrowDown,
  ArrowRight,
  ArrowUpRight,
  Check,
  CheckCheck,
  ChevronDown,
  ClipboardList,
  Code2,
  Download,
  Feather,
  Github,
  Globe,
  Hammer,
  Laptop,
  Leaf,
  Menu,
  Monitor,
  Smartphone,
  Sprout,
  Users,
  X,
} from "lucide-react";
import {
  Brand,
  PrimeBrand,
  ParentBrandBanner,
  AppleIcon,
} from "@/components/Brand";
import { DesktopPreview, PhonePreview } from "@/components/ProductPreview";
import SignatureShowcase from "@/components/SignatureShowcase";
import LaunchDialog from "@/components/LaunchDialog";
import RoiCalculator from "@/components/RoiCalculator";
import ThemeToggle from "@/components/ThemeToggle";
import { brand, faqs } from "@/lib/brand";
import { formatBuildDate, type Downloads } from "@/lib/downloads";

type Platform = "ios" | "web";
const navigation = [
  { label: "The product", href: "#product" },
  { label: "Features", href: "#features" },
  { label: "Calculator", href: "#calculator" },
  { label: "Our philosophy", href: "#philosophy" },
  { label: "FAQ", href: "#faq" },
];

export default function Home({
  downloads = null,
}: {
  downloads?: Downloads | null;
}) {
  const windows = downloads?.windows ?? null;
  const android = downloads?.android ?? null;
  const [menuOpen, setMenuOpen] = useState(false);
  const [launchOpen, setLaunchOpen] = useState(false);
  const [platform, setPlatform] = useState<Platform>("web");
  const [openFaq, setOpenFaq] = useState<number | null>(0);
  const launchOpener = useRef<HTMLElement | null>(null);
  const cta = brand.launchModel === "dollar" ? "Get it for $1" : "Get it free";
  const launch = (preferred: Platform = "web") => {
    launchOpener.current =
      document.activeElement instanceof HTMLElement
        ? document.activeElement
        : null;
    setPlatform(preferred);
    setLaunchOpen(true);
    setMenuOpen(false);
  };
  const restoreLaunchFocus = () => {
    const opener = launchOpener.current;
    if (opener?.isConnected) opener.focus();
    else
      document.querySelector<HTMLButtonElement>(".mobile-menu-toggle")?.focus();
  };

  return (
    <div id="top" className="site-shell">
      <a className="skip-link" href="#main">
        Skip to content
      </a>
      <header className="site-header">
        <ParentBrandBanner />
        <div className="header-inner">
          <Brand />
          <nav className="desktop-nav" aria-label="Main navigation">
            {navigation.map(item => (
              <a key={item.href} href={item.href}>
                {item.label}
              </a>
            ))}
          </nav>
          <div className="header-actions">
            <ThemeToggle />
            <a
              className="github-icon"
              href={brand.githubUrl}
              target="_blank"
              rel="noopener noreferrer"
              aria-label="Find the Landscape Logics maker on GitHub"
            >
              <Github size={20} />
            </a>
            <a className="header-login" href={brand.appUrl}>
              Log in
            </a>
            <button
              className="button button-primary header-cta"
              onClick={() => launch()}
            >
              {cta}
              <ArrowUpRight size={16} />
            </button>
            <button
              className="mobile-menu-toggle"
              onClick={() => setMenuOpen(!menuOpen)}
              aria-expanded={menuOpen}
              aria-controls="mobile-navigation"
              aria-label={menuOpen ? "Close menu" : "Open menu"}
            >
              {menuOpen ? <X /> : <Menu />}
            </button>
          </div>
        </div>
        {menuOpen && (
          <nav
            id="mobile-navigation"
            className="mobile-nav"
            aria-label="Mobile navigation"
          >
            {navigation.map(item => (
              <a
                key={item.href}
                href={item.href}
                onClick={() => setMenuOpen(false)}
              >
                {item.label}
                <ArrowUpRight size={16} />
              </a>
            ))}
            <a href={brand.appUrl} onClick={() => setMenuOpen(false)}>
              Log in to the app
              <ArrowUpRight size={16} />
            </a>
            <button className="button button-primary" onClick={() => launch()}>
              {cta} <ArrowRight size={16} />
            </button>
          </nav>
        )}
      </header>
      <main id="main">
        <section className="hero section-width" aria-labelledby="hero-heading">
          <div className="hero-copy">
            <div className="launch-badge">
              <span /> SMALL TEAMS. BIG DAYS. MEET LANDSCAPE LOGICS.
            </div>
            <h1 id="hero-heading">
              Less admin.
              <br />
              More{" "}
              <span>
                ground
                <br className="desktop-break" /> covered.
              </span>
            </h1>
            <p className="hero-description">
              Your jobs. Your customers. Your day, under control.
              <br className="wide-break" /> Lightweight field-service software
              for the people
              <br className="wide-break" /> who'd rather be out doing the work.
            </p>
            <div className="hero-actions">
              <button
                className="button button-primary button-large"
                onClick={() => launch()}
              >
                {cta} <ArrowUpRight size={18} />
              </button>
              <a className="button button-plain" href={brand.appUrl}>
                Open the app <ArrowUpRight size={16} />
              </a>
              <a className="button button-plain" href="#product">
                Take a look around <ArrowDown size={16} />
              </a>
            </div>
            <p className="hero-small">
              <Check size={13} /> No big-software baggage. Just clear thinking.
            </p>
            <div className="hero-platforms">
              <div className="platform-icons">
                <AppleIcon size={17} />
                <Smartphone size={17} />
                <Monitor size={17} />
              </div>
              <span>
                Built for iOS, Android, Windows & Web
                <span className="coming-soon-dot"> · </span>
                <a href="#platforms">Studio is live · apps by invite</a>
              </span>
            </div>
          </div>
          <div className="hero-visual">
            <img
              className="hero-landscape"
              src={brand.heroImage}
              alt="An illustrated aerial view of a carefully maintained garden"
              fetchPriority="high"
            />
            <div className="hero-photo-shade" />
            <span className="photo-caption">
              <span /> MADE FOR LIFE OUTSIDE THE OFFICE
            </span>
            <div className="hero-phone">
              <PhonePreview />
            </div>
            <span className="hero-preview-label">
              Actual Field capture · Practice visit
            </span>
          </div>
        </section>
        <section
          className="audience-strip section-width"
          aria-label="Who Landscape Logics is built for"
        >
          <span>
            GOOD TOOLS FOR
            <br />
            <b>HANDS-ON PEOPLE.</b>
          </span>
          <div>
            <Leaf size={20} />
            Property care
          </div>
          <div>
            <Hammer size={20} />
            Field-service teams
          </div>
          <div>
            <Users size={20} />
            Small businesses
          </div>
          <div>
            <Sprout size={20} />
            Solo operators
          </div>
        </section>
        <section
          id="features"
          className="features-section section-width section-space"
        >
          <div className="section-heading">
            <span className="eyebrow">THE ESSENTIALS, WITHOUT THE EXCESS</span>
            <h2>
              You run the business.
              <br />
              <span>Not the software.</span>
            </h2>
            <p>
              Big field-service tools come with big complexity.
              <br />
              Landscape Logics takes a different approach: start with what matters.
            </p>
          </div>
          <div className="features-grid">
            <article className="feature">
              <span className="feature-icon">
                <ClipboardList size={24} strokeWidth={1.7} />
              </span>
              <span className="feature-number">01 / YOUR WORK</span>
              <h3>Keep the whole site in view.</h3>
              <p>
                Map zones and pins in Landscape Logics Field, then keep photos and
                observations with the visit. The details you find outside,
                together in one place.
              </p>
              <span className="feature-tag">
                Notes with context <ArrowUpRight size={14} />
              </span>
            </article>
            <article className="feature">
              <span className="feature-icon">
                <Users size={24} strokeWidth={1.7} />
              </span>
              <span className="feature-number">02 / YOUR PEOPLE</span>
              <h3>Know your customers.</h3>
              <p>
                Client details, project stages, and proposal tools in Studio.
                Keep the context for the conversation, not just a name in a
                list.
              </p>
              <span className="feature-tag">
                Built around relationships <ArrowUpRight size={14} />
              </span>
            </article>
            <article className="feature">
              <span className="feature-icon">
                <Feather size={24} strokeWidth={1.7} />
              </span>
              <span className="feature-number">03 / YOUR WAY</span>
              <h3>From site visit to Studio.</h3>
              <p>
                Capture observations in Field and bring the visit into Studio
                for landscape designs and proposals. A connected workflow for
                hands-on property work.
              </p>
              <span className="feature-tag">
                Fieldwork meets the bigger picture <ArrowUpRight size={14} />
              </span>
            </article>
          </div>
        </section>
        <section id="product" className="product-section section-space">
          <div className="section-width">
            <div className="product-heading">
              <div>
                <span className="eyebrow">A CLEARER PICTURE</span>
                <h2>
                  The actual apps.
                  <br />
                  <span>Right from the source.</span>
                </h2>
              </div>
              <div className="product-heading-copy">
                <p>
                  Landscape Logics Studio at your desk.
                  <br />
                  Landscape Logics Field at the property.
                </p>
                <span className="preview-note">
                  <span /> Real screenshots · Explore the views below
                </span>
              </div>
            </div>
            <SignatureShowcase />
            <div className="raw-captures-head">
              <div>
                <span className="eyebrow">EVERY VIEW</span>
                <h3>Every pixel, straight from the build.</h3>
              </div>
              <p>
                Step through Studio and Field, or open any view at full size.
                Each one is a real capture of the current build.
              </p>
            </div>
            <DesktopPreview />
            <p className="showcase-disclaimer">
              Real captures of the current Studio and Field builds, not mockups.
              The window and phone frames are presentation only; the interfaces
              inside them are untouched. Studio shows its built-in Sample
              Backyard, and Field shows a fictional practice visit.
            </p>
            <div className="product-bottom">
              <span>
                <Smartphone size={17} /> In the field. At your desk. In your
                corner.
              </span>
              <a href="#platforms">
                Find your platform <ArrowRight size={16} />
              </a>
            </div>
          </div>
        </section>
        <RoiCalculator onLaunch={() => launch()} />
        <section
          id="platforms"
          className="platform-section section-width section-space"
        >
          <div className="section-heading">
            <span className="eyebrow">WHEREVER THE WORK TAKES YOU</span>
            <h2>
              In your pocket.
              <br />
              <span>Or on your desktop.</span>
            </h2>
            <p>
              Studio runs in your browser today. The iPhone and Mac apps are
              invite-only through TestFlight.
              <br />
              One practical idea. On the platform that works for you.
            </p>
          </div>
          <div className="platform-grid">
            <article className="platform-card platform-card-live" id="web">
              <div className="platform-card-top">
                <span className="platform-card-icon">
                  <Globe size={32} strokeWidth={1.6} />
                </span>
                <span className="status-pill status-pill-live">
                  <i />
                  Live · invite-only beta
                </span>
              </div>
              <h3>Web</h3>
              <h4>The full studio in your browser.</h4>
              <p>
                Design, estimate and send proposals at app.landscapelogics.com.
                Sign in with an invited Google account.
              </p>
              <a className="platform-card-link" href={brand.appUrl}>
                Open Studio <ArrowUpRight size={17} />
              </a>
            </article>
            {(
              [
                {
                  id: "ios",
                  name: "iPhone",
                  title: "Field, in your pocket.",
                  description:
                    "Field for iPhone is invite-only through Apple's TestFlight. There's no App Store download.",
                  icon: <AppleIcon size={32} />,
                },
                {
                  id: "mac",
                  name: "Mac",
                  title: "Studio, on your Mac.",
                  description:
                    "Studio for Mac is invite-only through TestFlight too. There's no public download.",
                  icon: <Laptop size={32} strokeWidth={1.6} />,
                },
              ] as const
            ).map(item => (
              <article className="platform-card" key={item.id} id={item.id}>
                <div className="platform-card-top">
                  <span className="platform-card-icon">{item.icon}</span>
                  <span className="status-pill">
                    <i />
                    Invite only · TestFlight
                  </span>
                </div>
                <h3>{item.name}</h3>
                <h4>{item.title}</h4>
                <p>{item.description}</p>
                <button onClick={() => launch("ios")}>
                  Request a TestFlight invite <ArrowUpRight size={17} />
                </button>
              </article>
            ))}
            <article className="platform-card" id="android">
              <div className="platform-card-top">
                <span className="platform-card-icon">
                  <Smartphone size={30} strokeWidth={1.6} />
                </span>
                <span className="status-pill">
                  <i />
                  {android ? "Beta download" : "Coming soon"}
                </span>
              </div>
              <h3>Android</h3>
              <h4>Your work. Your kind of phone.</h4>
              <p>
                {android
                  ? `Version ${android.version}, built ${formatBuildDate(android.date)} from our latest code.`
                  : "The first Android build is on its way. Check back soon."}
              </p>
              {android && (
                <div className="platform-downloads">
                  <a className="platform-card-link" href={android.url} download>
                    Download for Android <Download size={17} />
                  </a>
                  <small>
                    Debug-signed beta, so Android may ask before it installs.
                    The app asks you to sign in.
                  </small>
                </div>
              )}
            </article>
            <article className="platform-card" id="windows">
              <div className="platform-card-top">
                <span className="platform-card-icon">
                  <Monitor size={32} strokeWidth={1.6} />
                </span>
                <span className="status-pill">
                  <i />
                  {windows ? "Beta download" : "Coming soon"}
                </span>
              </div>
              <h3>Windows</h3>
              <h4>The full studio on your PC.</h4>
              <p>
                {windows && downloads
                  ? `Version ${downloads.version}, built ${formatBuildDate(downloads.date)} from our latest code.`
                  : "The first Windows build is on its way. Check back soon."}
              </p>
              {windows && (
                <div className="platform-downloads">
                  <a className="platform-card-link" href={windows.x64} download>
                    Download for Windows (x64) <Download size={17} />
                  </a>
                  <a className="platform-card-link" href={windows.arm64} download>
                    Windows on Arm (arm64) <Download size={17} />
                  </a>
                  <small>
                    No-install zip:{" "}
                    <a href={windows.x64Portable} download>
                      x64
                    </a>{" "}
                    ·{" "}
                    <a href={windows.arm64Portable} download>
                      Arm64
                    </a>
                    . Unsigned beta, so Windows may warn before it opens.
                  </small>
                </div>
              )}
            </article>
          </div>
          <p className="platform-note">
            Studio is live at app.landscapelogics.com for invited accounts.
            iPhone and Mac are invite-only through TestFlight, so there's no App
            Store or Mac download link. Windows and Android beta builds follow
            the latest main build.
          </p>
        </section>
        <section id="philosophy" className="philosophy-section section-width">
          <div className="philosophy-topline">
            <a
              className="eyebrow parent-brand-reference"
              href={brand.companyUrl}
            >
              A PRIME PROTOTYPES PRODUCT
              <ArrowUpRight size={16} aria-hidden="true" />
            </a>
            <span className="philosophy-flower" aria-hidden="true">
              <Sprout size={33} strokeWidth={1.5} />
            </span>
          </div>
          <div className="philosophy-content">
            <div>
              <h2>
                Good software should
                <br />
                earn its place.
                <br />
                <span>Not empty your pocket.</span>
              </h2>
              <p>
                Landscape Logics is a product of PRIME Prototypes.
                <br className="wide-break" /> Why free? Because we believe
                useful beats complicated.
                <br className="wide-break" /> The plan is simple: prove it out
                in the real world, not a pitch deck.
              </p>
              <a
                href={brand.githubUrl}
                target="_blank"
                rel="noopener noreferrer"
                className="philosophy-github"
              >
                <Github size={18} /> Meet the maker on GitHub{" "}
                <ArrowUpRight size={16} />
              </a>
            </div>
            <div className="philosophy-steps">
              <div>
                <span>01</span>
                <div>
                  <h3>Ship it simply.</h3>
                  <p>Start with the essentials. Leave the bloat behind.</p>
                </div>
              </div>
              <div>
                <span>02</span>
                <div>
                  <h3>Put it to real work.</h3>
                  <p>Get it into the hands of people who need it.</p>
                </div>
              </div>
              <div>
                <span>03</span>
                <div>
                  <h3>Make it better. Together.</h3>
                  <p>Listen to real feedback. Build what actually helps.</p>
                </div>
              </div>
            </div>
          </div>
          <div className="philosophy-footnote">
            <span>
              <Check size={15} /> No pricing maze. No enterprise sales call.
            </span>
            <span>
              Free launch planned. A simple $1 model is also being considered.
            </span>
          </div>
        </section>
        <section id="faq" className="faq-section section-width section-space">
          <div className="faq-intro">
            <span className="eyebrow">A FEW THINGS WORTH KNOWING</span>
            <h2>
              Good questions.
              <br />
              <span>Straight answers.</span>
            </h2>
            <p>No fine-print treasure hunt.</p>
            <Sprout className="faq-sprout" size={72} strokeWidth={1} />
          </div>
          <div className="faq-list">
            {faqs.map((faq, index) => (
              <div
                className={`faq-item ${openFaq === index ? "is-open" : ""}`}
                key={faq.question}
              >
                <h3>
                  <button
                    aria-expanded={openFaq === index}
                    aria-controls={`faq-answer-${index}`}
                    id={`faq-question-${index}`}
                    onClick={() => setOpenFaq(openFaq === index ? null : index)}
                  >
                    {faq.question}
                    <span>{openFaq === index ? "−" : "+"}</span>
                  </button>
                </h3>
                <div
                  id={`faq-answer-${index}`}
                  role="region"
                  aria-labelledby={`faq-question-${index}`}
                  hidden={openFaq !== index}
                >
                  <p>{faq.answer}</p>
                </div>
              </div>
            ))}
          </div>
        </section>
        <section className="closing-section section-width">
          <div className="closing-orbit" aria-hidden="true" />
          <span className="eyebrow">LESS FRICTION. MORE FORWARD.</span>
          <h2>
            You've got work to do.
            <br />
            <span>Let's map it out.</span>
          </h2>
          <p>Be part of a simpler way to run your working day.</p>
          <div className="closing-actions">
            <button
              className="button button-lime button-large"
              onClick={() => launch()}
            >
              {cta}
              <ArrowUpRight size={18} />
            </button>
            <a
              className="closing-github"
              href={brand.githubUrl}
              target="_blank"
              rel="noopener noreferrer"
            >
              <Github size={18} />
              Find us on GitHub <ArrowUpRight size={15} />
            </a>
          </div>
          <span className="closing-note">
            Join the launch list. No payment required.
          </span>
        </section>
      </main>
      <footer className="site-footer section-width">
        <div className="parent-company-card">
          <div>
            <span className="eyebrow">THE COMPANY BEHIND LANDSCAPE LOGICS</span>
            <a className="parent-company-wordmark" href={brand.companyUrl}>
              <PrimeBrand />
            </a>
            <p>Landscape Logics is a product of PRIME Prototypes.</p>
          </div>
          <a className="parent-company-visit" href={brand.companyUrl}>
            <span>
              Visit PRIME Prototypes
              <span>PRIMEprototypes.com</span>
            </span>
            <ArrowUpRight size={23} aria-hidden="true" />
          </a>
        </div>
        <div className="footer-top">
          <div>
            <Brand />
            <p>Good tools. Real work. Less in the way.</p>
          </div>
          <nav aria-label="Footer navigation">
            <a href="#product">Product</a>
            <a href="#platforms">Platforms</a>
            <a href="#calculator">Calculator</a>
            <a href="#philosophy">Our philosophy</a>
            <a href="#faq">FAQ</a>
            <a href={brand.githubUrl} target="_blank" rel="noopener noreferrer">
              GitHub <ArrowUpRight size={12} />
            </a>
          </nav>
        </div>
        <div className="footer-bottom">
          <span>
            © {new Date().getFullYear()} PRIME Prototypes. Built with purpose.
          </span>
          <a href={brand.companyUrl}>
            A PRIME Prototypes product{" "}
            <ArrowUpRight size={13} aria-hidden="true" />
          </a>
          <a href="#top">
            Back to the top <ArrowUpRight size={13} />
          </a>
        </div>
      </footer>
      {launchOpen && (
        <LaunchDialog
          key={platform}
          open={launchOpen}
          onOpenChange={setLaunchOpen}
          platform={platform}
          restoreFocus={restoreLaunchFocus}
        />
      )}
    </div>
  );
}
