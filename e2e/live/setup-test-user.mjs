#!/usr/bin/env node
// One-time, idempotent setup of the live tests' user in landscape-logics. Dry run unless --apply is given.
//
//   GOOGLE_ACCESS_TOKEN=$(gcloud --account <project owner> auth print-access-token) \
//   LL_LIVE_TEST_UID=<fixed uid> LL_LIVE_TEST_EMAIL=<email> node e2e/live/setup-test-user.mjs [--apply]
//
// - Looks the email up in Firebase Auth. An existing user is reused as is: its password, providers and profile are
//   never touched; only emailVerified is set to true if it is false. Its real uid is reported (use that for
//   LL_LIVE_TEST_UID). With no user, one is created with LL_LIVE_TEST_UID, the email, emailVerified true and no password.
// - Checks access/{email}. When missing it is created with role member; an existing entry is left as is.
// Prints uids, roles and what it did; never a token.
const PROJECT = 'landscape-logics';
const apply = process.argv.includes('--apply');
const token = process.env.GOOGLE_ACCESS_TOKEN ?? '';
const uid = (process.env.LL_LIVE_TEST_UID ?? '').trim();
const email = (process.env.LL_LIVE_TEST_EMAIL ?? '').trim().toLowerCase();
if (!token || !email) throw new Error('Set GOOGLE_ACCESS_TOKEN and LL_LIVE_TEST_EMAIL (and LL_LIVE_TEST_UID for a new user).');

const headers = { Authorization: 'Bearer ' + token, 'x-goog-user-project': PROJECT, 'Content-Type': 'application/json' };
const idt = 'https://identitytoolkit.googleapis.com/v1/projects/' + PROJECT;
const fs = 'https://firestore.googleapis.com/v1/projects/' + PROJECT + '/databases/(default)/documents';
async function call(url, init = {}) {
  const res = await fetch(url, { ...init, headers });
  const body = await res.json().catch(() => ({}));
  return { status: res.status, body };
}
const say = (s) => console.log((apply ? '' : '[dry run] ') + s);

const found = await call(idt + '/accounts:lookup', { method: 'POST', body: JSON.stringify({ email: [email] }) });
if (found.status !== 200) throw new Error('Auth lookup failed: HTTP ' + found.status + ' ' + (found.body.error?.message ?? ''));
const user = found.body.users?.[0];
if (user) {
  say('Auth user exists: uid ' + user.localId + ', providers ' + (user.providerUserInfo ?? []).map((p) => p.providerId).join(',') + ', emailVerified ' + !!user.emailVerified);
  if (uid && uid !== user.localId) console.log('note: LL_LIVE_TEST_UID differs; use ' + user.localId);
  if (!user.emailVerified) {
    say('setting emailVerified true');
    if (apply) {
      const r = await call(idt + '/accounts:update', { method: 'POST', body: JSON.stringify({ localId: user.localId, emailVerified: true }) });
      if (r.status !== 200) throw new Error('update failed: ' + (r.body.error?.message ?? r.status));
    }
  }
} else {
  if (!uid) throw new Error('No user with that email; set LL_LIVE_TEST_UID to create one.');
  say('creating Auth user uid ' + uid + ' (emailVerified true, no password)');
  if (apply) {
    const r = await call(idt + '/accounts', { method: 'POST', body: JSON.stringify({ localId: uid, email, emailVerified: true }) });
    if (r.status !== 200) throw new Error('create failed: ' + (r.body.error?.message ?? r.status));
  }
}

const docUrl = fs + '/access/' + encodeURIComponent(email);
const access = await call(docUrl);
if (access.status === 200) {
  say('access/' + email + ' exists with role ' + (access.body.fields?.role?.stringValue ?? '?') + '; left as is');
} else if (access.status === 404) {
  say('creating access/' + email + ' with role member');
  if (apply) {
    const fields = {
      email: { stringValue: email },
      role: { stringValue: 'member' },
      addedBy: { stringValue: 'live-test setup' },
      addedAt: { integerValue: String(Date.now()) },
    };
    const r = await call(fs + '/access?documentId=' + encodeURIComponent(email), { method: 'POST', body: JSON.stringify({ fields }) });
    if (r.status !== 200) throw new Error('access create failed: ' + (r.body.error?.message ?? r.status));
  }
} else {
  throw new Error('access lookup failed: HTTP ' + access.status + ' ' + (access.body.error?.message ?? ''));
}
