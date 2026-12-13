import { timingSafeEqual } from 'node:crypto';
import { createReadStream, createWriteStream } from 'node:fs';
import { mkdir, readdir, rename, rm, stat } from 'node:fs/promises';
import { join } from 'node:path';
import { Transform } from 'node:stream';
import { pipeline } from 'node:stream/promises';

const limit = 200 * 1024 * 1024;
const idPattern = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
const entryPattern = /^(\d+)\.zip$/;

export function fieldInbox({ directory, key }) {
  if (key && key.length < 24) throw new Error('Use a Landscape Logics team key with at least 24 characters.');
  const writes = new Map();
  const headers = { 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' };
  const allowedNativeOrigins = new Set(['capacitor://localhost', 'https://localhost']);
  const json = (response, status, value) => response.writeHead(status, { ...headers, 'Content-Type': 'application/json' }).end(JSON.stringify(value));

  const latest = async (id) => {
    const files = await readdir(join(directory, id)).catch((e) => {
      if (e.code === 'ENOENT') return [];
      throw e;
    });
    return Math.max(0, ...files.map((name) => Number(entryPattern.exec(name)?.[1] ?? 0)));
  };

  async function serial(id, run) {
    const before = writes.get(id);
    const current = Promise.resolve(before).catch(() => {}).then(run);
    writes.set(id, current);
    try { return await current; } finally { if (writes.get(id) === current) writes.delete(id); }
  }

  return async function inbox(request, response, pathname) {
    const parts = pathname.split('/').filter(Boolean);
    if (parts[0] !== 'api' || parts[1] !== 'field-visits') return false;
    const origin = request.headers.origin;
    if (origin && allowedNativeOrigins.has(origin)) {
      response.setHeader('Access-Control-Allow-Origin', origin);
      response.setHeader('Vary', 'Origin');
      if (request.method === 'OPTIONS') {
        response.writeHead(204, {
          'Access-Control-Allow-Methods': 'GET, PUT, OPTIONS',
          'Access-Control-Allow-Headers': 'Authorization, Content-Type',
          'Access-Control-Max-Age': '600',
        }).end();
        return true;
      }
    }
    if (!key) { json(response, 503, { error: 'Landscape Logics sync is disabled on this server.' }); return true; }
    const supplied = Buffer.from(request.headers.authorization ?? '');
    const expected = Buffer.from(`Bearer ${key}`);
    if (supplied.length !== expected.length || !timingSafeEqual(supplied, expected)) {
      json(response, 401, { error: 'The Landscape Logics team key was declined.' });
      return true;
    }

    const id = parts[2];
    const revision = Number(parts[3]);
    try {
      if (request.method === 'GET' && parts.length === 2) {
        const dirs = await readdir(directory).catch((e) => { if (e.code === 'ENOENT') return []; throw e; });
        const rows = await Promise.all(dirs.filter((name) => idPattern.test(name)).map(async (visitId) => {
          const latestRevision = await latest(visitId);
          if (!latestRevision) return null;
          const info = await stat(join(directory, visitId, `${latestRevision}.zip`)).catch((e) => {
            if (e.code === 'ENOENT') return null;
            throw e;
          });
          return info ? { id: visitId, revision: latestRevision, updated: info.mtimeMs, bytes: info.size } : null;
        }));
        json(response, 200, rows.filter(Boolean).sort((a, b) => b.updated - a.updated));
      } else if (parts.length !== 4 || !idPattern.test(id ?? '') || !Number.isSafeInteger(revision) || revision < 1) {
        json(response, 404, { error: 'Visit not found.' });
      } else if (request.method === 'GET') {
        const path = join(directory, id, `${revision}.zip`);
        const stream = createReadStream(path);
        await new Promise((resolve) => {
          stream.once('open', () => {
            response.writeHead(200, { ...headers, 'Content-Type': 'application/zip' });
            stream.pipe(response);
            resolve();
          });
          stream.once('error', (e) => {
            if (!response.headersSent) json(response, e.code === 'ENOENT' ? 404 : 500, { error: 'Visit package is unavailable.' });
            else response.destroy(e);
            resolve();
          });
          response.once('close', () => stream.destroy());
        });
      } else if (request.method === 'PUT') {
        const length = Number(request.headers['content-length']);
        if (request.headers['content-type'] !== 'application/zip' || !Number.isInteger(length) || length <= 4 || length > limit) {
          json(response, 413, { error: 'Send a Landscape Logics ZIP no larger than 200 MB.' });
          return true;
        }
        const folder = join(directory, id);
        await mkdir(folder, { recursive: true, mode: 0o700 });
        const stage = join(folder, `.${crypto.randomUUID()}.tmp`);
        let received = 0;
        let signature = Buffer.alloc(0);
        try {
          await pipeline(request, new Transform({
            transform(chunk, _encoding, done) {
              received += chunk.length;
              if (signature.length < 4) signature = Buffer.concat([signature, chunk.subarray(0, 4 - signature.length)]);
              done(received > limit ? new Error('Visit size limit exceeded.') : null, chunk);
            },
          }), createWriteStream(stage, { flags: 'wx', mode: 0o600 }));
          if (received !== length || signature.toString('hex') !== '504b0304') {
            json(response, 400, { error: 'The upload was not a complete ZIP archive.' });
            return true;
          }
          await serial(id, async () => {
            const current = await latest(id);
            if (current < revision) {
              await rename(stage, join(folder, `${revision}.zip`));
              const files = await readdir(folder);
              // Retain the previous committed revision for a reader that just loaded the inbox.
              const previous = files.filter((name) => entryPattern.test(name)).sort((a, b) => parseInt(b, 10) - parseInt(a, 10));
              await Promise.all(previous.slice(2).map((name) => rm(join(folder, name), { force: true })));
            }
            json(response, 200, { revision: Math.max(current, revision) });
          });
        } finally {
          await rm(stage, { force: true });
        }
      } else {
        json(response, 405, { error: 'Method unavailable.' });
      }
    } catch (error) {
      console.error('Field inbox:', error.message);
      if (!response.headersSent && !response.destroyed) json(response, 500, { error: 'Landscape Logics could not save or read the visit. Try again.' });
    }
    return true;
  };
}
