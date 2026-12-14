// Seeds and cleans up the Firebase emulators for one end-to-end run. Emulator only: every request goes to the
// local emulators ("Bearer owner" is the emulators' admin token and means nothing to the real Firebase).
//   node scripts/emulator-data.mjs seed     gives the test account Studio access (access/{email}, role member)
//   node scripts/emulator-data.mjs cleanup  deletes everything the run created, then checks nothing is left
const PROJECT_ID = 'landscape-logics';
const BUCKET = 'landscape-logics.firebasestorage.app';
const HOST = process.env.EMULATOR_HOST_FOR_TESTS ?? '127.0.0.1';
const EMAIL = (process.env.E2E_EMAIL ?? 'field-e2e@example.com').toLowerCase();
const ADMIN = { Authorization: 'Bearer owner' };
const FIRESTORE = `http://${HOST}:8080/emulator/v1/projects/${PROJECT_ID}/databases/(default)/documents`;
const DOCS = `http://${HOST}:8080/v1/projects/${PROJECT_ID}/databases/(default)/documents`;
const AUTH = `http://${HOST}:9099/emulator/v1/projects/${PROJECT_ID}/accounts`;
const STORAGE = `http://${HOST}:9199/v0/b/${BUCKET}/o`;

async function call(method, url, body) {
  // The Firestore emulator sometimes answers a whole-database DELETE with 499 CANCELLED while a client's
  // listener is closing; the delete still goes through, so a short retry is enough.
  for (let attempt = 1; ; attempt++) {
    const res = await fetch(url, {
      method,
      headers: { ...ADMIN, ...(body ? { 'Content-Type': 'application/json' } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    });
    if (res.ok || res.status === 404) {
      return res.status === 204 || res.status === 404 ? null : res.json().catch(() => null);
    }
    const text = await res.text();
    if (attempt < 4 && (res.status === 499 || res.status >= 500)) {
      console.log(`${method} ${url}: ${res.status}, trying again`);
      await new Promise((r) => setTimeout(r, 2000 * attempt));
      continue;
    }
    throw new Error(`${method} ${url}: ${res.status} ${text}`);
  }
}

async function seed() {
  await call('PATCH', `${DOCS}/access/${encodeURIComponent(EMAIL)}`, {
    fields: { role: { stringValue: 'member' } },
  });
  console.log(`Seeded Studio access for ${EMAIL} (emulator only).`);
}

async function storageNames() {
  const out = await call('GET', `${STORAGE}?prefix=`);
  return (out?.items ?? []).map((i) => i.name);
}

async function cleanup() {
  for (const name of await storageNames()) await call('DELETE', `${STORAGE}/${encodeURIComponent(name)}`);
  await call('DELETE', FIRESTORE);
  await call('DELETE', AUTH);

  const left = {
    storage: (await storageNames()).length,
    users: (await call('GET', `http://${HOST}:9099/identitytoolkit.googleapis.com/v1/projects/${PROJECT_ID}/accounts:batchGet?maxResults=10`))?.users?.length ?? 0,
    access: (await call('GET', `${DOCS}/access`))?.documents?.length ?? 0,
  };
  console.log(`Cleanup: ${JSON.stringify(left)} left`);
  if (left.storage || left.users || left.access) throw new Error('Test data was left behind');
}

const cmd = process.argv[2];
if (cmd === 'seed') await seed();
else if (cmd === 'cleanup') await cleanup();
else throw new Error('Usage: node scripts/emulator-data.mjs seed|cleanup');
