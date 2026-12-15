import { test } from 'node:test';
import assert from 'node:assert/strict';
import type { CallableRequest } from 'firebase-functions/v2/https';
import { HttpsError } from 'firebase-functions/v2/https';
import { APP_CHECK_TRACKING_UNAVAILABLE, checkAppCheck, trackToken, type GuardLogger, type TokenStore } from './guard.js';

const JTI = 'jti-secret-value';
const RAW = 'raw-app-check-header-value';

/** A Firestore stand-in: records by path, with scripted create() failures. */
class FakeDb implements TokenStore {
  records = new Map<string, Record<string, unknown>>();
  failures: unknown[] = [];
  getFails = false;
  creates = 0;
  doc(path: string) {
    return {
      create: async (data: Record<string, unknown>) => {
        this.creates += 1;
        const failure = this.failures.shift();
        if (failure && (failure as { commitAnyway?: boolean }).commitAnyway) {
          this.records.set(path, data);
          throw failure;
        }
        if (failure) throw failure;
        if (this.records.has(path)) throw Object.assign(new Error('ALREADY_EXISTS'), { code: 6 });
        this.records.set(path, data);
      },
      get: async () => {
        if (this.getFails) throw new Error('UNAVAILABLE');
        const d = this.records.get(path);
        return { exists: !!d, get: (f: string) => d?.[f] };
      },
    };
  }
}

class Logs implements GuardLogger {
  lines: { level: string; message: string; data: Record<string, unknown> }[] = [];
  warn(message: string, data: Record<string, unknown>) { this.lines.push({ level: 'warn', message, data }); }
  error(message: string, data: Record<string, unknown>) { this.lines.push({ level: 'error', message, data }); }
  text() { return JSON.stringify(this.lines); }
}

const unavailable = () => Object.assign(new Error('UNAVAILABLE: Firestore is down'), { code: 14 });

function request(): CallableRequest<unknown> {
  return {
    app: { appId: 'app', token: { jti: JTI, exp: Math.floor(Date.now() / 1000) + 300 }, alreadyConsumed: false },
    auth: { uid: 'u1', token: {} },
    rawRequest: { header: (name: string) => (name === 'X-Firebase-AppCheck' ? RAW : undefined) },
    data: {},
  } as unknown as CallableRequest<unknown>;
}

const opts = (log: Logs) => ({ fn: 'test', log, backoffMs: 1 });

test('a fresh token is allowed, and the same token again is refused', async () => {
  const db = new FakeDb();
  const log = new Logs();
  await checkAppCheck(request(), 'test', { db, enforce: true, log });
  await assert.rejects(checkAppCheck(request(), 'test', { db, enforce: true, log }),
    (e: unknown) => e instanceof HttpsError && e.code === 'unauthenticated');
  assert.ok(!log.text().includes(JTI) && !log.text().includes(RAW));
});

test('ALREADY_EXISTS on the first write is a replay', async () => {
  const db = new FakeDb();
  db.records.set('appCheckTokens/x', { nonce: 'someone-else' });
  assert.equal(await trackToken(db, 'x', {}, opts(new Logs())), 'replayed');
});

test('a failed write is retried once', async () => {
  const db = new FakeDb();
  db.failures = [unavailable()];
  assert.equal(await trackToken(db, 'x', {}, opts(new Logs())), 'fresh');
  assert.equal(db.creates, 2);
});

test('ALREADY_EXISTS on the retry: our own committed write is fresh, another request\'s is a replay', async () => {
  const mine = new FakeDb();
  mine.failures = [Object.assign(unavailable(), { commitAnyway: true })];
  assert.equal(await trackToken(mine, 'x', {}, opts(new Logs())), 'fresh');

  const theirs = new FakeDb();
  theirs.failures = [unavailable(), Object.assign(new Error('ALREADY_EXISTS'), { code: 6 })];
  theirs.records.set('appCheckTokens/x', { nonce: 'another-request' });
  assert.equal(await trackToken(theirs, 'x', {}, opts(new Logs())), 'replayed');

  const unreadable = new FakeDb();
  unreadable.failures = [unavailable(), Object.assign(new Error('ALREADY_EXISTS'), { code: 6 })];
  unreadable.getFails = true;
  assert.equal(await trackToken(unreadable, 'x', {}, opts(new Logs())), 'tracking-failed');
});

test('a write error is refused under enforcement', async () => {
  const db = new FakeDb();
  db.failures = [unavailable(), unavailable()];
  const log = new Logs();
  await assert.rejects(checkAppCheck(request(), 'test', { db, enforce: true, log }), (e: unknown) => {
    assert.ok(e instanceof HttpsError);
    assert.equal(e.code, 'unavailable');
    assert.equal(e.message, 'Could not verify this request right now. Please try again.');
    assert.deepEqual(e.details, { code: APP_CHECK_TRACKING_UNAVAILABLE });
    return true;
  });
  assert.ok(!log.text().includes(JTI) && !log.text().includes(RAW));
});

test('a write error is allowed and logged in monitoring mode', async () => {
  const db = new FakeDb();
  db.failures = [unavailable(), unavailable()];
  const log = new Logs();
  await checkAppCheck(request(), 'test', { db, enforce: false, log });
  assert.ok(log.lines.some((l) => l.data.appCheck === 'tracking-failed'));
  assert.ok(!log.text().includes(JTI) && !log.text().includes(RAW));
});

test('a missing token is refused under enforcement and allowed in monitoring mode', async () => {
  const req = { ...request(), app: undefined } as unknown as CallableRequest<unknown>;
  await assert.rejects(checkAppCheck(req, 'test', { db: new FakeDb(), enforce: true, log: new Logs() }),
    (e: unknown) => e instanceof HttpsError && e.code === 'unauthenticated');
  await checkAppCheck(req, 'test', { db: new FakeDb(), enforce: false, log: new Logs() });
});
