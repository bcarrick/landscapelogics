// Sign-in gate: shown until the allowed Google account is signed in (and while its projects first sync).
import { useState } from 'react';
import { LogOut, Loader2 } from 'lucide-react';
import { signInWithGoogle, signOut, recheckAccess, cancelSignIn, type AuthState } from '../cloud/auth';
import { BrandMark } from './BrandMark';
import './signin.css';

function GoogleMark() {
  return (
    <svg width="18" height="18" viewBox="0 0 48 48" aria-hidden="true">
      <path fill="#FFC107" d="M43.6 20.5H42V20H24v8h11.3C33.7 32.7 29.2 36 24 36c-6.6 0-12-5.4-12-12s5.4-12 12-12c3.1 0 5.8 1.1 8 3l5.7-5.7C34.6 6.1 29.3 4 24 4 12.9 4 4 12.9 4 24s8.9 20 20 20 20-8.9 20-20c0-1.3-.1-2.4-.4-3.5z" />
      <path fill="#FF3D00" d="m6.3 14.7 6.6 4.8C14.7 15.1 19 12 24 12c3.1 0 5.8 1.1 8 3l5.7-5.7C34.6 6.1 29.3 4 24 4 16.3 4 9.7 8.3 6.3 14.7z" />
      <path fill="#4CAF50" d="M24 44c5.2 0 9.9-2 13.4-5.2l-6.2-5.2C29.2 35.1 26.7 36 24 36c-5.2 0-9.6-3.3-11.3-8l-6.5 5C9.5 39.6 16.2 44 24 44z" />
      <path fill="#1976D2" d="M43.6 20.5H42V20H24v8h11.3c-.8 2.2-2.2 4.2-4.1 5.6l6.2 5.2C37 39.2 44 34 44 24c0-1.3-.1-2.4-.4-3.5z" />
    </svg>
  );
}

function Shell({ children }: { children: React.ReactNode }) {
  return (
    <main className="signin-shell">
      <div className="signin-card">
        <div className="signin-brand">
          <div className="signin-mark-frame">
            <BrandMark size={40} className="signin-mark" />
          </div>
          <div>
            <div className="signin-title">Landscape Logics</div>
            <div className="signin-sub">3D Landscape Studio</div>
          </div>
        </div>
        {children}
      </div>
    </main>
  );
}

/** Spinner screen while sign-in state loads or the first sync runs. */
export function SignInBusy({ message }: { message: string }) {
  return (
    <Shell>
      <div className="signin-busy" role="status" aria-live="polite">
        <span className="signin-spinner" aria-hidden="true" />
        <span>{message}</span>
      </div>
    </Shell>
  );
}

export function SignIn({ auth }: { auth: AuthState }) {
  const [busy, setBusy] = useState(false);

  const runAuth = (job: () => Promise<unknown>) => {
    if (busy) return;
    setBusy(true);
    void job()
      .catch(() => undefined)
      .finally(() => setBusy(false));
  };

  if (auth.waitingForBrowser) {
    return (
      <Shell>
        <h1>Finish signing in in your browser</h1>
        <p>Google’s sign-in page opened in your web browser. Choose your account there, then return to Landscape Logics.</p>
        <div className="signin-busy" role="status" aria-live="polite">
          <span className="signin-spinner" aria-hidden="true" />
          <span>Waiting for Google…</span>
        </div>
        <button type="button" className="btn btn-lg" onClick={cancelSignIn}>
          Cancel
        </button>
      </Shell>
    );
  }
  if (auth.status === 'denied') {
    return (
      <Shell>
        <h1>This account doesn’t have access</h1>
        <p>
          You’re signed in as <b>{auth.user?.email}</b>. Landscape Logics is private: ask its owner to add this address, or sign in with an account that has access.
        </p>
        {auth.error && (
          <div className="signin-error" role="alert">
            {auth.error}
          </div>
        )}
        <button
          type="button"
          className="btn btn-lg signin-google"
          disabled={busy}
          onClick={() => runAuth(() => signOut().then(() => signInWithGoogle()))}
        >
          {busy ? <Loader2 size={16} className="spin" /> : <GoogleMark />} Use a different account
        </button>
        <button type="button" className="btn btn-lg" disabled={busy} onClick={recheckAccess}>
          Check again
        </button>
        <button type="button" className="link-btn subtle signin-out" disabled={busy} onClick={() => runAuth(signOut)}>
          <LogOut size={12} /> Sign out
        </button>
      </Shell>
    );
  }
  return (
    <Shell>
      <h1>Sign in to Studio</h1>
      <p>Designs, client proposals, and site captures stay synced across your web, desktop, and field devices.</p>
      <button type="button" className="btn btn-lg signin-google" disabled={busy} onClick={() => runAuth(signInWithGoogle)}>
        {busy ? <Loader2 size={16} className="spin" /> : <GoogleMark />} Continue with Google
      </button>
      {auth.error && (
        <div className="signin-error" role="alert">
          {auth.error}
        </div>
      )}
      <div className="signin-foot-note">Private workspace access is managed by your account administrator.</div>
    </Shell>
  );
}
