import assert from 'node:assert/strict';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { strToU8, zipSync } from 'fflate';
import { fieldInbox } from '../server/field-inbox.mjs';

const dir = await mkdtemp(join(tmpdir(), 'field-inbox-test-'));
const key = 'field-inbox-regression-key';
const id = '71d026aa-7d63-44ef-86b3-27b5418a779b';
const route = '/api/field-visits';
const auth = { Authorization: `Bearer ${key}` };
const zipTime = new Date('2026-01-01T00:00:00Z');
const inbox = fieldInbox({ directory: dir, key });
const server = createServer(async (req, res) => {
  if (!await inbox(req, res, req.url)) res.writeHead(404).end();
});
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const url = `http://127.0.0.1:${server.address().port}${route}`;

try {
  assert.equal((await fetch(url)).status, 401);
  for (const origin of ['capacitor://localhost', 'https://localhost']) {
    const response = await fetch(url + '/' + id + '/2', {
      method: 'OPTIONS', headers: { Origin: origin, 'Access-Control-Request-Method': 'PUT', 'Access-Control-Request-Headers': 'authorization,content-type' },
    });
    assert.equal(response.status, 204);
    assert.equal(response.headers.get('Access-Control-Allow-Origin'), origin);
    assert.match(response.headers.get('Access-Control-Allow-Headers'), /Authorization/);
  }
  const denied = await fetch(url, { method: 'OPTIONS', headers: { Origin: 'https://example.com' } });
  assert.equal(denied.headers.get('Access-Control-Allow-Origin'), null);
  const zip = (revision) => zipSync({ 'metadata.json': strToU8(JSON.stringify({ revision })) }, { mtime: zipTime });
  const put = (revision, body = zip(revision)) => fetch(`${url}/${id}/${revision}`, {
    method: 'PUT', headers: { ...auth, 'Content-Type': 'application/zip' }, body,
  });
  assert.equal((await put(1, strToU8('invalid content'))).status, 400);
  const commits = await Promise.all([put(2), put(1), put(3), put(2)]);
  assert(commits.every((result) => result.status === 200));
  const rows = await (await fetch(url, { headers: auth })).json();
  assert.equal(rows.length, 1);
  assert.equal(rows[0].id, id);
  assert.equal(rows[0].revision, 3);
  assert.equal((await put(2)).status, 200);
  const packageResponse = await fetch(`${url}/${id}/3`, { headers: auth });
  assert.deepEqual(new Uint8Array(await packageResponse.arrayBuffer()), zip(3));
  console.log('Inbox authorization, native CORS, invalid ZIP rejection, and concurrent revision ordering passed.');
} finally {
  server.closeAllConnections();
  await new Promise((resolve) => server.close(resolve));
  await rm(dir, { recursive: true, force: true });
}
