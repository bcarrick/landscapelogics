import { useState, type FormEvent } from "react";
import { ArrowRight, Check, Loader2, ShieldCheck } from "lucide-react";
import { LogoMark } from "@/components/Brand";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogTitle,
} from "@/components/ui/dialog";
import ThemeToggle from "@/components/ThemeToggle";
import {
  joinWaitlist,
  WaitlistError,
  type JoinStatus,
  type Platform,
  type WaitlistWriter,
} from "@/lib/waitlist";

// Firebase loads only when someone actually joins, so the landing page itself stays light.
const writeToFirestore: WaitlistWriter = async (email, platform) =>
  (await import("@/lib/firebaseWaitlist")).writeToFirestore(email, platform);

export default function LaunchDialog({
  open,
  onOpenChange,
  platform = "web",
  restoreFocus,
  write = writeToFirestore,
}: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  platform?: Platform;
  restoreFocus: () => void;
  write?: WaitlistWriter;
}) {
  const [email, setEmail] = useState("");
  const [preferred, setPreferred] = useState<Platform>(platform);
  const [website, setWebsite] = useState("");
  const [consent, setConsent] = useState(false);
  const [success, setSuccess] = useState<JoinStatus | null>(null);
  const [localError, setLocalError] = useState("");
  const [pending, setPending] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setLocalError("");
    if (!consent) {
      setLocalError("Please agree to receive Landscape Logics launch updates.");
      return;
    }
    setPending(true);
    try {
      const result = await joinWaitlist(
        { email: email.trim(), platform: preferred, website },
        write
      );
      setSuccess(result.status);
    } catch (error) {
      setLocalError(
        error instanceof WaitlistError
          ? error.message
          : "Something went wrong. Please try again."
      );
    } finally {
      setPending(false);
    }
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent
        className="launch-dialog"
        aria-describedby="launch-description"
        onCloseAutoFocus={event => {
          event.preventDefault();
          restoreFocus();
        }}
      >
        <div className="dialog-toolbar">
          <span className="dialog-mark">
            <LogoMark size={28} />
          </span>
          <ThemeToggle />
        </div>
        {success ? (
          <div className="signup-success">
            <span className="success-check">
              <Check size={28} />
            </span>
            <DialogTitle>
              {success === "already_joined"
                ? "You're already on the list."
                : "Good things start here."}
            </DialogTitle>
            <DialogDescription id="launch-description">
              {success === "already_joined"
                ? "This email is already registered for Landscape Logics launch access. You're all set—no need to sign up again."
                : "You're on the Landscape Logics launch list. Thanks for helping us build something useful for the real world."}
            </DialogDescription>
            <p className="signup-note">
              Your request is saved. Invites go out in small batches: iPhone
              and Mac through TestFlight, and Studio on the web by email.
            </p>
            <button
              className="button button-primary"
              onClick={() => onOpenChange(false)}
            >
              Back to Landscape Logics <ArrowRight size={17} />
            </button>
          </div>
        ) : (
          <>
            <span className="eyebrow">A LITTLE LESS BUSYWORK</span>
            <DialogTitle>Get in on the ground floor.</DialogTitle>
            <DialogDescription id="launch-description">
              Join the free launch list and ask for an invite. Tell us where
              you'd like to use Landscape Logics, and help shape what comes
              next.
            </DialogDescription>
            <form onSubmit={submit} className="launch-form">
              <label htmlFor="launch-email">Your email</label>
              <input
                id="launch-email"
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
              <label htmlFor="launch-platform">Your preferred platform</label>
              <select
                id="launch-platform"
                value={preferred}
                onChange={e => setPreferred(e.target.value as Platform)}
                disabled={pending}
              >
                <option value="web">Web (Studio beta)</option>
                <option value="ios">iPhone or Mac (TestFlight invite)</option>
                <option value="android">Android</option>
              </select>
              <div className="honeypot" aria-hidden="true">
                <label htmlFor="company-site">Leave this empty</label>
                <input
                  id="company-site"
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
                  I agree to receive Landscape Logics access and launch updates from
                  PRIME Prototypes.
                </span>
              </label>
              {localError && (
                <p role="alert" className="form-error">
                  {localError}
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
                    Saving your spot…
                  </>
                ) : (
                  <>
                    Join the launch list <ArrowRight size={17} />
                  </>
                )}
              </button>
              <p className="form-privacy">
                <ShieldCheck size={13} /> No payment. No account. Just a simpler
                start.
              </p>
              <p className="form-data-note">
                We store your email and platform preference to manage launch
                interest. No data is sold. No download is provided at signup.
              </p>
            </form>
          </>
        )}
      </DialogContent>
    </Dialog>
  );
}
