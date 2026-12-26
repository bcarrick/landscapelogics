// The one "Set Up AI Assistants" dialog: each assistant's steps and configs, and the connector channels every app
// has to agree on (web bridge, mcp/server.mjs, the Windows helper and the Mac helper).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import {
  ASSISTANT_IDS,
  ASSISTANT_NAMES,
  addCommand,
  clientArgs,
  mcpServersJson,
  mcpServersToml,
  setupApps,
  tunnelCommand,
  type ConnectorLaunch,
} from '../../src/agent/assistantSetup';
import { describeAssistant, type AssistantStatusInput } from '../../src/agent/assistantStatus';

const repo = (p: string) => fileURLToPath(new URL(`../../../../${p}`, import.meta.url));
const node: ConnectorLaunch = { command: 'node', args: ['/Users/me/Developer/landscapelogics/mcp/server.mjs'], serverName: 'landscapelogics', windows: false };
const win: ConnectorLaunch = {
  command: 'C:\\Users\\me\\AppData\\Local\\Programs\\Landscape Logics\\landscapelogics-mcp.exe',
  args: [],
  serverName: 'landscapelogics-windows',
  windows: true,
};

test('five assistants, each with at least one app, steps and an official guide', () => {
  assert.deepEqual(ASSISTANT_IDS, ['claude', 'chatgpt', 'gemini', 'grok', 'copilot']);
  for (const id of ASSISTANT_IDS) {
    for (const launch of [node, win]) {
      const apps = setupApps(id, launch);
      assert.ok(apps.length >= 1, id);
      for (const app of apps) {
        assert.ok(app.steps.length >= 1, `${id}/${app.id}`);
        assert.match(app.docs.url, /^https:\/\//);
        for (const step of app.steps) if (step.code) assert.ok(step.copyLabel, `${id}/${app.id} copy label`);
      }
    }
  }
});

test('each assistant gets its own channel; Claude is the default', () => {
  assert.deepEqual(clientArgs('claude'), []);
  for (const id of ['chatgpt', 'gemini', 'grok', 'copilot'] as const) {
    assert.deepEqual(clientArgs(id), ['--client', id]);
    const everyCode = setupApps(id, node)
      .flatMap((a) => a.steps.map((s) => s.code ?? ''))
      .join('\n');
    assert.ok(everyCode.includes(id), `${id} configs pass --client ${id}`);
  }
});

test('configs have the shapes the assistants document', () => {
  const json = JSON.parse(mcpServersJson(node, 'gemini'));
  assert.deepEqual(json, { mcpServers: { landscapelogics: { command: 'node', args: [node.args[0], '--client', 'gemini'] } } });
  assert.equal(
    mcpServersToml(node, 'grok'),
    `[mcp_servers.landscapelogics]\ncommand = "node"\nargs = ["${node.args[0]}", "--client", "grok"]`,
  );
  assert.equal(addCommand('claude', node, 'claude'), `claude mcp add landscapelogics -- node ${node.args[0]}`);
  assert.equal(addCommand('copilot', node, 'copilot'), `copilot mcp add landscapelogics -- node ${node.args[0]} --client copilot`);
  // A Windows path with spaces is quoted, and JSON keeps its backslashes escaped.
  assert.equal(addCommand('grok', win, 'grok'), `grok mcp add landscapelogics-windows -- "${win.command}" --client grok`);
  assert.equal(JSON.parse(mcpServersJson(win, 'claude')).mcpServers['landscapelogics-windows'].command, win.command);
});

test('the ChatGPT web tunnel asks for its key instead of holding it', () => {
  const sh = tunnelCommand(node);
  assert.match(sh, /read -rs -p "Tunnel runtime key: "/);
  assert.match(sh, /--sample sample_mcp_stdio_local/);
  assert.match(sh, /--client chatgpt'/);
  const ps = tunnelCommand(win);
  assert.match(ps, /Read-Host "Tunnel runtime key"/);
  assert.match(ps, /tunnel-client run --profile landscapelogics/);
});

test('not found names the right apps for the new assistants', () => {
  const base: AssistantStatusInput = { enabled: true, status: 'waiting', port: 7551, lastTool: null, lastAt: null, calls: 0, error: null, searchingSince: 1 };
  const ctx = { now: 60_000, host: 'web' as const };
  assert.match(describeAssistant(base, ASSISTANT_NAMES.grok, ctx).fix ?? '', /Grok Build/);
  assert.match(describeAssistant(base, ASSISTANT_NAMES.copilot, ctx).fix ?? '', /VS Code or Copilot CLI/);
  assert.match(describeAssistant(base, ASSISTANT_NAMES.claude, ctx).fix ?? '', /Claude Desktop/);
});

test('every connector and the apps agree on the channels and their ports', () => {
  const server = readFileSync(repo('mcp/server.mjs'), 'utf8');
  const bridge = readFileSync(repo('packages/studio/src/agent/bridge.ts'), 'utf8');
  const rust = readFileSync(repo('apps/winui/mcp-helper/src/main.rs'), 'utf8');
  const macHelper = readFileSync(repo('apps/mac/Sources/LandscapeLogicsConnector/main.swift'), 'utf8');
  const macApp = readFileSync(repo('apps/mac/Sources/LandscapeLogicsApp/AssistantBridge.swift'), 'utf8');
  const ports = { chatgpt: 7531, gemini: 7541, grok: 7551, copilot: 7561 };
  for (const [id, port] of Object.entries(ports)) {
    assert.match(server, new RegExp(`${id}: \\{ label: '[^']+', port: ${port}`), `server.mjs ${id}`);
    assert.match(bridge, new RegExp(`\\[${port}, ${port + 1}, ${port + 2}, ${port + 3}, ${port + 4}\\]`), `bridge.ts ${id}`);
    assert.match(rust, new RegExp(`"${id}" => return ClientKind::`), `Windows helper --client ${id}`);
    assert.match(macHelper, new RegExp(`case \\.${id}: \\d\\s*\\*\\s*portsPerClient|case \\.${id}: portsPerClient`), `Mac helper ${id}`);
  }
  // The Mac app and Mac helper use the same bank offsets (10 ports each from 7521).
  for (const [id, offset] of Object.entries({ grok: 30, copilot: 40 })) assert.match(macApp, new RegExp(`case \\.${id}: ${offset}`), `Mac app ${id}`);
});
