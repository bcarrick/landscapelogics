import { useState, type FormEvent } from "react";
import { ArrowRight, Check, Loader2, ShieldCheck, Sprout } from "lucide-react";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogTitle,
} from "@/components/ui/dialog";
import { trpc } from "@/lib/trpc";
import ThemeToggle from "@/components/ThemeToggle";

type Platform = "ios" | "android" | "web";

export default function LaunchDialog({
  open,
  onOpenChange,
  platform = "web",
  restoreFocus,
}: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  platform?: Platform;
  restoreFocus: () => void;
}) {
  const [email, setEmail] = useState("");
  const [preferred, setPreferred] = useState<Platform>(platform);
  const [website, setWebsite] = useState("");
  const [consent, setConsent] = useState(false);
  const [success, setSuccess] = useState<"joined" | "already_joined" | null>(
    null
  );
  const [localError, setLocalError] = useState("");
  const join = trpc.waitlist.join.useMutation({
    onSuccess: result => setSuccess(result.status),
  });

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setLocalError("");
    if (!consent) {
      setLocalError("Please agree to receive Landscape Logics launch updates.");
      return;
    }
    join.mutate({ email: email.trim(), platform: preferred, website });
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
            <Sprout size={28} />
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
              Your interest is saved. Download links and a launch date haven't
              been announced yet.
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
              Join the free launch list. Tell us where you'd like to use
              Landscape Logics, and help shape what comes next.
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
                disabled={join.isPending}
              />
              <label htmlFor="launch-platform">Your preferred platform</label>
              <select
                id="launch-platform"
                value={preferred}
                onChange={e => setPreferred(e.target.value as Platform)}
                disabled={join.isPending}
              >
                <option value="web">Web / desktop</option>
                <option value="ios">iPhone / iOS</option>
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
              {(localError || join.error) && (
                <p role="alert" className="form-error">
                  {localError ||
                    join.error?.message ||
                    "Something went wrong. Please try again."}
                </p>
              )}
              <button
                className="button button-primary signup-button"
                type="submit"
                disabled={join.isPending}
              >
                {join.isPending ? (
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
