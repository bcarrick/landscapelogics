#!/usr/bin/env node
// Prints the connector's instructions and tool list as JSON ({ instructions, tools }), exactly as an assistant
// sees them: it starts server.mjs on a free port and asks over MCP (initialize, then tools/list). Landscape Logics'
// other tool lists are checked against this one: the in-app Gemini assistant (tests/unit/assistantTools.test.ts),
// Landscape Logics for Windows (generated from it by scripts/mcp/sync-tool-schemas.mjs there) and Landscape Logics for Mac
// (compared by scripts/check-tool-schemas.mjs there).
//
//   node mcp/list-tools.mjs
import { spawn } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const server = join(dirname(fileURLToPath(import.meta.url)), 'server.mjs');

/** The connector's { instructions, tools }. Needs `npm install` in this folder. */
export function listConnectorTools() {
  return new Promise((resolve, reject) => {
    const child = spawn(process.execPath, [server], { env: { ...process.env, LANDSCAPELOGICS_PORT: '0' }, stdio: ['pipe', 'pipe', 'pipe'] });
    const replies = new Map();
    let buf = '';
    let stderr = '';
    let settled = false;
    const timer = setTimeout(() => done(new Error('The connector did not answer within 15 s.')), 15000);
    child.stderr.on('data', (d) => (stderr += d));
    child.on('error', (e) => done(e));
    child.on('exit', (code) => done(new Error(`The connector exited (${code}) before listing its tools.\n${stderr}`)));
    child.stdout.on('data', (d) => {
      buf += d;
      let i;
      while ((i = buf.indexOf('\n')) >= 0) {
        const line = buf.slice(0, i).trim();
        buf = buf.slice(i + 1);
        if (!line) continue;
        const msg = JSON.parse(line);
        if (msg.error) return done(new Error(`The connector returned an error: ${msg.error.message}`));
        replies.set(msg.id, msg.result);
        if (msg.id === 1) {
          send({ jsonrpc: '2.0', method: 'notifications/initialized' });
          send({ jsonrpc: '2.0', id: 2, method: 'tools/list' });
        }
        if (replies.has(1) && replies.has(2)) done(null, { instructions: replies.get(1).instructions, tools: replies.get(2).tools });
      }
    });
    send({ jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'list-tools', version: '1' } } });

    function send(msg) {
      child.stdin.write(JSON.stringify(msg) + '\n');
    }
    function done(err, value) {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      child.kill();
      if (err) reject(err);
      else resolve(value);
    }
  });
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    process.stdout.write(JSON.stringify(await listConnectorTools(), null, 2) + '\n');
  } catch (e) {
    console.error(e.message);
    process.exit(1);
  }
}
