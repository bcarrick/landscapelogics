import { useState, type FormEvent } from "react";
import {
  ArrowLeft,
  Check,
  Loader2,
  ShieldCheck,
  Smartphone,
} from "lucide-react";
import { Brand } from "@/components/Brand";
import ThemeToggle from "@/components/ThemeToggle";
import {
  joinWaitlist,
  WaitlistError,
  type JoinStatus,
  type WaitlistWriter,
} from "@/lib/waitlist";

// The Android beta is invite-only: this page never links an APK. A request goes into the same launch list as the
// home page (Firestore waitlist/{email}, platform "android"), and testers are invited from Firebase App
// Distribution, where the Publish downloads workflow sends each new build to the field-testers group.
const writeToFirestore: WaitlistWriter = async (email, platform) =>
  (await import("@/lib/firebaseWaitlist")).writeToFirestore(email, platform);

export default function AndroidBeta({
  write = writeToFirestore,
}: {
  write?: WaitlistWriter;
}) {
  const [email, setEmail] = useState("");
  const [website, setWebsite] = useState("");
  const [consent, setConsent] = useState(false);
  const [success, setSuccess] = useState<JoinStatus | null>(null);
  const [error, setError] = useState("");
  const [pending, setPending] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError("");
    if (!consent) {
      setError("Please agree to receive Landscape Logics beta updates.");
      return;
    }
    setPending(true);
    try {
      const result = await joinWaitlist(
        { email: email.trim(), platform: "android", website },
        write
      );
      setSuccess(result.status);
    } catch (caught) {
      setError(
        caught instanceof WaitlistError
          ? caught.message
          : "Something went wrong. Please try again."
      );
    } finally {
      setPending(false);
    }
  }

  return (
    <div className="site-shell beta-page">
      <header className="beta-header section-width">
        <Brand />
        <ThemeToggle />
      </header>
      <main id="main" className="beta-main section-width">
        <article className="launch-dialog beta-card">
          <span className="dialog-mark">
            <Smartphone size={26} strokeWidth={1.6} />
          </span>
          {success ? (
            <div className="signup-success">
              <span className="success-check">
                <Check size={28} />
              </span>
              <h2>
                {success === "already_joined"
                  ? "You're already on the list."
                  : "Request received."}
              </h2>
              <p data-slot="dialog-description">
                When we add you to the Android beta, Firebase App Distribution
                emails you an invite with the download.
              </p>
              <a className="button button-primary" href="/">
                Back to Landscape Logics
              </a>
            </div>
          ) : (
            <>
              <span className="eyebrow">ANDROID BETA · INVITE ONLY</span>
              <h1 className="beta-title">Try Landscape Logics on Android.</h1>
              <p data-slot="dialog-description">
                The Android app is in a private beta. Leave your email and we'll
                invite you through Firebase App Distribution, Google's app for
                testers, which installs and updates the beta for you.
              </p>
              <form onSubmit={submit} className="launch-form">
                <label htmlFor="beta-email">Your email</label>
                <input
                  id="beta-email"
                  name="email"
                  type="email"
                  autoComplete="email"
                  placeholder="you@yourbusiness.com"
                  maxLength={320}
                  required
                  value={email}
                  onChange={e => setEmail(e.target.value)}
                  disabled={pending}
                />
                <div className="honeypot" aria-hidden="true">
                  <label htmlFor="beta-company-site">Leave this empty</label>
                  <input
                    id="beta-company-site"
                    tabIndex={-1}
                    autoComplete="off"
                    value={website}
                    onChange={e => setWebsite(e.target.value)}
                  />
                </div>
                <label className="consent-label">
                  <input
                    type="checkbox"
                    required
                    checked={consent}
                    onChange={e => setConsent(e.target.checked)}
                  />
                  <span>
                    I agree to receive Landscape Logics beta and launch updates
                    from PRIME Prototypes.
                  </span>
                </label>
                {error && (
                  <p role="alert" className="form-error">
                    {error}
                  </p>
                )}
                <button
                  className="button button-primary signup-button"
                  type="submit"
                  disabled={pending}
                >
                  {pending ? (
                    <>
                      <Loader2 className="spin" size={17} />
                      Sending your request…
                    </>
                  ) : (
                    "Request an invite"
                  )}
                </button>
                <p className="form-privacy">
                  <ShieldCheck size={13} /> No payment. No account. We'll email
                  you when your invite is ready.
                </p>
                <p className="form-data-note">
                  We store your email to manage beta invites. No data is sold.
                  No download is provided on this page.
                </p>
              </form>
            </>
          )}
        </article>
        <a className="beta-back" href="/">
          <ArrowLeft size={15} /> Back to Landscape Logics
        </a>
      </main>
    </div>
  );
}
