// Firebase cloud relay client for the Landscape Logics MCP server. Used when a pairing token is present so
// https://app.landscapelogics.com can run tools without a loopback WebSocket.
import { initializeApp } from 'firebase/app';
import { getAuth, signInWithCustomToken } from 'firebase/auth';
import {
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  onSnapshot,
  setDoc,
} from 'firebase/firestore';
import { getStorage, getBytes, ref, deleteObject } from 'firebase/storage';
import { getFirestore } from 'firebase/firestore';
import { randomUUID } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';

const firebaseConfig = {
  apiKey: 'AIzaSyBEScI1v5FL1dj4bnzBAa6Z1iMUIt2DUGg',
  authDomain: 'landscape-logics.firebaseapp.com',
  projectId: 'landscape-logics',
  storageBucket: 'landscape-logics.firebasestorage.app',
  messagingSenderId: '604835957340',
  appId: '1:604835957340:web:258718b2a7128d5b153499',
};

const SIGNIN_URL = process.env.LANDSCAPELOGICS_RELAY_SIGNIN || 'https://us-central1-landscape-logics.cloudfunctions.net/mcpRelaySignIn';
const HEARTBEAT_MS = 8000;
const STALE_MS = 25000;
const TOKEN_PATTERN = /^llr_[A-Za-z0-9_-]{43}$/;

export function relayDir() {
  return join(homedir(), '.landscapelogics');
}

export function relayFile() {
  return join(relayDir(), 'relay.json');
}

export async function loadRelayToken() {
  const env = (process.env.LANDSCAPELOGICS_RELAY_TOKEN || '').trim();
  if (TOKEN_PATTERN.test(env)) return env;
  const i = process.argv.indexOf('--pair');
  if (i >= 0) {
    const given = String(process.argv[i + 1] || '').trim();
    if (!TOKEN_PATTERN.test(given)) {
      throw new Error('The --pair value is not a Landscape Logics relay token (it starts with llr_).');
    }
    await mkdir(relayDir(), { recursive: true, mode: 0o700 });
    await writeFile(relayFile(), JSON.stringify({ token: given, savedAt: Date.now() }, null, 2), { mode: 0o600 });
    return given;
  }
  try {
    const saved = JSON.parse(await readFile(relayFile(), 'utf8'));
    if (typeof saved?.token === 'string' && TOKEN_PATTERN.test(saved.token)) return saved.token;
  } catch {
    /* no saved pairing */
  }
  return null;
}

function isFresh(heartbeat, now = Date.now()) {
  return typeof heartbeat === 'number' && now - heartbeat <= STALE_MS && heartbeat - now <= STALE_MS;
}

function unpack(call, storedJson, imageBase64) {
  const raw = storedJson ?? call.resultJson;
  if (!raw) throw new Error('The relay result was empty.');
  const parsed = JSON.parse(raw);
  const text = typeof parsed.text === 'string' ? parsed.text : raw;
  if (parsed.image?.data) return { text, image: { data: parsed.image.data, mimeType: parsed.image.mimeType || 'image/jpeg' } };
  if (parsed.imageStored && imageBase64) return { text, image: { data: imageBase64, mimeType: call.imageMimeType || parsed.mimeType || 'image/jpeg' } };
  return { text };
}

export async function startRelay({ channel, version, mcpClientName, log }) {
  const token = await loadRelayToken();
  if (!token) return null;

  const app = initializeApp(firebaseConfig, 'landscapelogics-relay');
  const auth = getAuth(app);
  const db = getFirestore(app);
  const storage = getStorage(app);
  const sessionId = randomUUID().replace(/-/g, '').slice(0, 32);

  async function signIn() {
    const res = await fetch(SIGNIN_URL, { method: 'POST', headers: { Authorization: `Bearer ${token}` } });
    const body = await res.json().catch(() => ({}));
    if (!res.ok || !body.customToken || !body.ownerUid) {
      throw new Error(body.error || `Cloud relay sign-in failed (${res.status}). Pair this computer again in Assistants → Set Up AI Assistants.`);
    }
    await signInWithCustomToken(auth, body.customToken);
    return body.ownerUid;
  }

  let uid = await signIn();
  log(`cloud relay paired for this account`);

  let appPresence = null;
  const unsub = onSnapshot(doc(db, 'users', uid, 'mcpRelay', 'app'), (snap) => {
    appPresence = snap.exists() ? snap.data() : null;
  });

  const beat = async () => {
    try {
      await setDoc(doc(db, 'users', uid, 'mcpRelayConnectors', channel), {
        schemaVersion: 1,
        channel,
        sessionId,
        heartbeat: Date.now(),
        version: version ?? null,
        mcpClient: mcpClientName() ?? null,
      });
    } catch (e) {
      log(`cloud relay heartbeat failed: ${e.message}`);
      try {
        uid = await signIn();
      } catch (e2) {
        log(`cloud relay sign-in failed: ${e2.message}`);
      }
    }
  };
  await beat();
  const heartbeat = setInterval(() => void beat(), HEARTBEAT_MS);
  heartbeat.unref?.();

  function appReady() {
    if (!appPresence || !isFresh(appPresence.heartbeat)) return false;
    return appPresence.channels?.[channel] === true;
  }

  async function waitForApp(ms) {
    const until = Date.now() + ms;
    while (Date.now() < until) {
      if (appReady()) return true;
      await new Promise((r) => setTimeout(r, 250));
    }
    return appReady();
  }

  async function readResult(call) {
    let storedJson = call.resultJson ?? null;
    if (call.resultPath) {
      const bytes = await getBytes(ref(storage, call.resultPath));
      storedJson = new TextDecoder().decode(bytes);
    }
    let imageBase64 = null;
    if (call.imagePath) {
      const bytes = await getBytes(ref(storage, call.imagePath));
      imageBase64 = Buffer.from(bytes).toString('base64');
    }
    return unpack(call, storedJson, imageBase64);
  }

  async function cleanup(callId, call) {
    try {
      await deleteDoc(doc(db, 'users', uid, 'mcpRelayCalls', callId));
    } catch {
      /* ignore */
    }
    if (call?.imagePath) await deleteObject(ref(storage, call.imagePath)).catch(() => undefined);
    if (call?.resultPath) await deleteObject(ref(storage, call.resultPath)).catch(() => undefined);
  }

  async function callApp(tool, args, timeoutMs, notConnected) {
    if (!appReady() && !(await waitForApp(12000))) throw new Error(notConnected());
    const id = randomUUID();
    const argsJson = JSON.stringify(args ?? {});
    if (argsJson.length > 100000) throw new Error('Those tool arguments are too large for the cloud relay.');
    const callRef = doc(db, 'users', uid, 'mcpRelayCalls', id);
    await setDoc(callRef, {
      schemaVersion: 1,
      id,
      channel,
      tool,
      argsJson,
      status: 'pending',
      timeoutMs: Math.max(5000, Math.min(180000, Math.round(timeoutMs))),
      createdAt: Date.now(),
      connectorSessionId: sessionId,
      appSessionId: null,
      resultJson: null,
      resultPath: null,
      imagePath: null,
      imageMimeType: null,
      error: null,
      finishedAt: null,
    });
    const until = Date.now() + timeoutMs;
    try {
      while (Date.now() < until) {
        const snap = await getDoc(callRef);
        const call = snap.data();
        if (call?.status === 'done') {
          const result = await readResult(call);
          await cleanup(id, call);
          return result;
        }
        if (call?.status === 'error') {
          const message = call.error || `${tool} failed in the Landscape Logics app (no reason given).`;
          await cleanup(id, call);
          throw new Error(message);
        }
        if (!appReady() && Date.now() > until - timeoutMs + 2000) {
          // Keep waiting until timeout; the app may reconnect.
        }
        await new Promise((r) => setTimeout(r, 200));
      }
      const leftover = await getDoc(callRef).catch(() => null);
      await cleanup(id, leftover?.data?.() ?? leftover?.data);
      throw new Error(
        `Landscape Logics did not finish ${tool} within ${Math.round(timeoutMs / 1000)} s. The app may still be busy (large renders and address lookups are slow) or its tab may be in the background. Call get_design to see what was applied before retrying, and ask the user to keep the Landscape Logics tab visible.`,
      );
    } catch (e) {
      if (e instanceof Error && /did not finish/.test(e.message)) throw e;
      throw e;
    }
  }

  async function stop() {
    clearInterval(heartbeat);
    unsub();
    try {
      await deleteDoc(doc(db, 'users', uid, 'mcpRelayConnectors', channel));
    } catch {
      /* ignore */
    }
    try {
      const leftover = await getDocs(collection(db, 'users', uid, 'mcpRelayCalls'));
      for (const d of leftover.docs) {
        if (d.data()?.connectorSessionId === sessionId) await deleteDoc(d.ref).catch(() => undefined);
      }
    } catch {
      /* ignore */
    }
  }

  return { callApp, waitForApp, appReady, stop, paired: true };
}
