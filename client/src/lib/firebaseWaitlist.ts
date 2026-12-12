import { initializeApp, getApps } from "firebase/app";
import {
  initializeAppCheck,
  ReCaptchaEnterpriseProvider,
} from "firebase/app-check";
import {
  doc,
  getFirestore,
  serverTimestamp,
  setDoc,
} from "firebase/firestore";
import type { WaitlistWriter } from "./waitlist";

// Landscape Logics' own Firebase project. These web values are public by design (they ship in every copy of the
// app too); Firestore's security rules decide what a browser may do, not secrecy of this config.
const firebaseConfig = {
  apiKey: "AIzaSyBEScI1v5FL1dj4bnzBAa6Z1iMUIt2DUGg",
  authDomain: "landscape-logics.firebaseapp.com",
  projectId: "landscape-logics",
  storageBucket: "landscape-logics.firebasestorage.app",
  messagingSenderId: "604835957340",
  appId: "1:604835957340:web:258718b2a7128d5b153499",
};

// The same reCAPTCHA Enterprise key the app uses for App Check. The landing page's domains must be on the key's
// domain list (Google Cloud console > Security > reCAPTCHA) or its requests won't carry a valid token.
const APP_CHECK_SITE_KEY = "6LfZXEAuAAAAAMtaj-zRjWvtip38ePwkT3u0A-Ev";

function firestore() {
  const existing = getApps()[0];
  if (existing) return getFirestore(existing);
  const app = initializeApp(firebaseConfig);
  if (/^(localhost|127\.0\.0\.1|\[::1\])$/.test(location.hostname)) {
    (self as { FIREBASE_APPCHECK_DEBUG_TOKEN?: boolean }).FIREBASE_APPCHECK_DEBUG_TOKEN = true;
  }
  initializeAppCheck(app, {
    provider: new ReCaptchaEnterpriseProvider(APP_CHECK_SITE_KEY),
    isTokenAutoRefreshEnabled: false,
  });
  return getFirestore(app);
}

export const writeToFirestore: WaitlistWriter = async (email, platform) => {
  try {
    await setDoc(doc(firestore(), "waitlist", email), {
      email,
      platform,
      createdAt: serverTimestamp(),
    });
    return "created";
  } catch (error) {
    if ((error as { code?: unknown })?.code === "permission-denied") {
      return "exists";
    }
    throw error;
  }
};
