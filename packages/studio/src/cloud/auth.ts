// Sign-in state for the whole app: who is signed in, and whether they're allowed in.
import { useSyncExternalStore } from 'react';
import { GoogleAuthProvider, onAuthStateChanged, signInWithCredential, signInWithPopup, signInWithRedirect, signOut as fbSignOut, type User } from 'firebase/auth';
import { doc, getDoc } from 'firebase/firestore';
import { auth, db, EMULATOR_HOST, OWNER_EMAIL } from './firebase';
import { isTauri } from '@landscapelogics/platform';
import { cancelDesktopSignIn, signInWithGoogleDesktop } from './desktopSignIn';

export type AuthStatus = 'loading' | 'signed-out' | 'denied' | 'signed-in';
export type Role = 'admin' | 'member';
export interface AuthState {
  status: AuthStatus;
  user: User | null;
  /** The signed-in person's role from the access list (the owner is always an admin). */
  role: Role | null;
  error: string | null;
  /** Landscape Logics for Windows: Google's sign-in page is open in the default browser. */
  waitingForBrowser: boolean;
}

let state: AuthState = { status: 'loading', user: null, role: null, error: null, waitingForBrowser: false };
const listeners = new Set<() => void>();
function setState(p: Partial<AuthState>) {
  state = { ...state, ...p };
  listeners.forEach((l) => l());
}

/** Look the person up on the access list: the owner, or a document at access/{lowercase email}. */
async function lookUpRole(user: User): Promise<Role | null> {
  const email = (user.email ?? '').toLowerCase();
  if (!email || !user.emailVerified) return null;
  if (email === OWNER_EMAIL) return 'admin';
  const snap = await getDoc(doc(db, 'access', email));
  if (!snap.exists()) return null;
  return snap.data().role === 'admin' ? 'admin' : 'member';
}

let checkSeq = 0;
async function checkAccess(user: User | null) {
  const seq = ++checkSeq;
  if (!user) return setState({ user: null, role: null, status: 'signed-out', error: null });
  setState({ user, status: 'loading', error: null });
  try {
    const role = await lookUpRole(user);
    if (seq !== checkSeq) return;
    setState({ role, status: role ? 'signed-in' : 'denied' });
  } catch (e) {
    if (seq !== checkSeq) return;
    const code = (e as { code?: string }).code;
    setState({
      role: null,
      status: 'denied',
      error: code === 'unavailable' ? 'Couldn’t check your access because you’re offline. Connect and try again.' : 'Couldn’t check your access: ' + (e instanceof Error ? e.message : String(e)),
    });
  }
}

onAuthStateChanged(auth, (user) => void checkAccess(user));

/** Check the access list again (after an error, or once an admin has added you). */
export function recheckAccess() {
  void checkAccess(auth.currentUser);
}

export function useAuth(): AuthState {
  return useSyncExternalStore(
    (l) => {
      listeners.add(l);
      return () => listeners.delete(l);
    },
    () => state,
  );
}

export function currentUser(): User | null {
  return state.status === 'signed-in' ? state.user : null;
}

/** Google sign-in in a popup; falls back to a full-page redirect where popups are blocked. In Landscape Logics for Windows it
 *  goes through the default browser instead (desktopSignIn.ts), since Google won't sign in inside the app's window. */
export async function signInWithGoogle(): Promise<void> {
  if (isTauri()) {
    setState({ error: null, waitingForBrowser: true });
    try {
      await signInWithGoogleDesktop();
    } catch (e) {
      setState({ error: e instanceof Error ? e.message : String(e) });
    } finally {
      setState({ waitingForBrowser: false });
    }
    return;
  }
  const provider = new GoogleAuthProvider();
  provider.setCustomParameters({ prompt: 'select_account' });
  setState({ error: null });
  if (EMULATOR_HOST) {
    // End-to-end tests (dev server with VITE_FIREBASE_EMULATORS only): the Auth emulator takes an unsigned token.
    const email = (import.meta.env.VITE_E2E_EMAIL as string | undefined) || 'field-e2e@example.com';
    const token = JSON.stringify({ sub: `e2e-${email.toLowerCase()}`, email, email_verified: true, name: 'Field E2E' });
    try {
      await signInWithCredential(auth, GoogleAuthProvider.credential(token));
    } catch (e) {
      setState({ error: friendlyError((e as { code?: string }).code ?? '', e) });
    }
    return;
  }
  try {
    await signInWithPopup(auth, provider);
  } catch (e) {
    const code = (e as { code?: string }).code ?? '';
    if (code === 'auth/popup-blocked' || code === 'auth/operation-not-supported-in-this-environment') {
      try {
        await signInWithRedirect(auth, provider);
      } catch (e2) {
        setState({ error: friendlyError((e2 as { code?: string }).code ?? '', e2) });
      }
      return;
    }
    if (code === 'auth/popup-closed-by-user' || code === 'auth/cancelled-popup-request') return;
    setState({ error: friendlyError(code, e) });
  }
}

/** Stops a Landscape Logics for Windows sign-in that is waiting for the browser. */
export function cancelSignIn(): void {
  cancelDesktopSignIn();
}

export async function signOut(): Promise<void> {
  await fbSignOut(auth);
}

function friendlyError(code: string, e: unknown): string {
  switch (code) {
    case 'auth/network-request-failed':
      return "Couldn't reach Google. Check your connection and try again.";
    case 'auth/unauthorized-domain':
      return 'This web address isn’t authorized for sign-in yet. Add it under Authentication → Settings → Authorized domains in the Firebase console.';
    case 'auth/configuration-not-found':
      return 'Sign-in isn’t set up for this project yet. In the Firebase console, open Authentication, click Get started, and turn on Google.';
    case 'auth/operation-not-allowed':
      return 'Google sign-in isn’t turned on for this project yet. Enable it under Authentication → Sign-in method in the Firebase console.';
    default:
      return 'Sign-in failed: ' + (e instanceof Error ? e.message : String(e));
  }
}
