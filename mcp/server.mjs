#!/usr/bin/env node
// Landscape Logics MCP server: lets Claude, ChatGPT (Codex) or Gemini (Antigravity) design landscapes in the
// Landscape Logics app.
//
// The assistant launches this over stdio. It also listens on ws://127.0.0.1:<port> for the Landscape Logics
// app, which connects when you turn that assistant on in the app's Assistants menu. When a pairing token is
// saved (`--pair`, LANDSCAPELOGICS_RELAY_TOKEN, or ~/.landscapelogics/relay.json), tool calls can also travel
// through the Firebase cloud relay so https://app.landscapelogics.com works in Safari and other browsers.
// Every tool call is forwarded to the app and runs in the live editor.
//
//   node server.mjs                    Claude  (port 7520)
//   node server.mjs --client chatgpt   ChatGPT (port 7531)
//   node server.mjs --client gemini    Gemini  (port 7541)
//   node server.mjs --client grok      Grok    (port 7551)
//   node server.mjs --client copilot   GitHub Copilot (port 7561)
//
// The ports match the channels the app (and Landscape Logics for Windows) looks for. LANDSCAPELOGICS_PORT overrides.
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { WebSocketServer } from 'ws';
import { z } from 'zod';
import { randomUUID } from 'node:crypto';
import { createServer } from 'node:http';
import { readFile, stat } from 'node:fs/promises';
import { dirname, extname, join, normalize, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { startRelay } from './relay.mjs';

const CLIENTS = {
  claude: { label: 'Claude', port: 7520, menu: 'Set Up AI Assistants…, pick Claude and press "Turn On"' },
  chatgpt: { label: 'ChatGPT', port: 7531, menu: 'Set Up AI Assistants…, pick ChatGPT and press "Share This Project"' },
  gemini: { label: 'Gemini', port: 7541, menu: 'Set Up AI Assistants…, pick Gemini and press "Turn On"' },
  grok: { label: 'Grok', port: 7551, menu: 'Set Up AI Assistants…, pick Grok and press "Turn On"' },
  copilot: { label: 'GitHub Copilot', port: 7561, menu: 'Set Up AI Assistants…, pick GitHub Copilot and press "Turn On"' },
};
const clientArg = (() => {
  const i = process.argv.indexOf('--client');
  return i >= 0 ? String(process.argv[i + 1] || '').toLowerCase() : 'claude';
})();
if (!CLIENTS[clientArg]) {
  console.error(`[landscapelogics-mcp] Unknown --client "${clientArg}". Use claude, chatgpt, gemini, grok or copilot.`);
  process.exit(2);
}
const CLIENT = CLIENTS[clientArg];
// The app scans five ports per assistant, so if the first is taken (say by Landscape Logics for Mac's helper)
// the connector moves to the next free one. An explicit LANDSCAPELOGICS_PORT is used as-is.
const FIXED_PORT = process.env.LANDSCAPELOGICS_PORT ? Number(process.env.LANDSCAPELOGICS_PORT) : null;
let PORT = FIXED_PORT ?? CLIENT.port;
const DIST = resolve(process.env.LANDSCAPELOGICS_DIST || join(dirname(fileURLToPath(import.meta.url)), '..', 'apps', 'web', 'dist'));
// Any connector may serve the app, so a page from one connector's port can reach another's socket.
const APP_PORTS = new Set([PORT, ...Object.values(CLIENTS).flatMap((c) => [0, 1, 2, 3, 4].map((i) => c.port + i))]);
const ALLOWED_ORIGINS = new Set([
  ...[...APP_PORTS].flatMap((p) => [`http://localhost:${p}`, `http://127.0.0.1:${p}`]),
  'http://localhost:5178',
  'http://127.0.0.1:5178',
  'https://app.landscapelogics.com',
  'https://landscapelogics.com',
  'https://www.landscapelogics.com',
  'https://landscape-logics.web.app',
  'https://landscape-logics.firebaseapp.com',
  'https://groundwork-apc.web.app',
  'https://groundwork-apc.firebaseapp.com',
  'https://groundwork-3d.web.app',
  'https://groundwork-3d.firebaseapp.com',
  ...(process.env.LANDSCAPELOGICS_ALLOWED_ORIGINS || '').split(',').map((s) => s.trim()).filter(Boolean),
]);

const log = (...a) => console.error('[landscapelogics-mcp]', ...a); // stdout is reserved for MCP

// ------------------------------------------------------------------ app connection
let app = null; // the connected browser tab
const pending = new Map();
const VERSION = '0.2.0';
// How long a tool call waits for the app to connect before giving up. The app retries every few
// seconds, so a call made right after the user turns the assistant on still goes through.
const CONNECT_GRACE_MS = 12000;
const HEARTBEAT_MS = 15000;
let everConnected = false;
let lastDisconnect = null; // { at, reason }

// The connector also serves the built Landscape Logics app at http://localhost:<port>, so the page and
// the WebSocket share one local origin (no browser local-network permission needed).
const MIME = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml', '.png': 'image/png', '.jpg': 'image/jpeg', '.json': 'application/json', '.woff2': 'font/woff2', '.ico': 'image/x-icon' };
const http = createServer(async (req, res) => {
  try {
    const url = new URL(req.url || '/', 'http://localhost');
    let file = normalize(join(DIST, decodeURIComponent(url.pathname)));
    if (!file.startsWith(DIST)) {
      res.writeHead(403).end();
      return;
    }
    let st = await stat(file).catch(() => null);
    if (!st || st.isDirectory()) {
      file = join(DIST, 'index.html');
      st = await stat(file).catch(() => null);
    }
    if (!st) {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      res.end('<p style="font-family:sans-serif">The Landscape Logics app is not built yet. In the landscapelogics folder run <code>npm install</code> then <code>npm run build</code>, and reload this page.</p>');
      return;
    }
    res.writeHead(200, { 'Content-Type': MIME[extname(file)] || 'application/octet-stream', 'Cache-Control': file.endsWith('index.html') ? 'no-cache' : 'public, max-age=86400' });
    res.end(await readFile(file));
  } catch (e) {
    res.writeHead(500).end(String(e));
  }
});
http.on('error', (e) => {
  if (e.code === 'EADDRINUSE' && FIXED_PORT == null && PORT < CLIENT.port + 4) {
    log(`port ${PORT} is in use; trying ${PORT + 1}`);
    PORT += 1;
    http.listen(PORT, '127.0.0.1');
    return;
  }
  log(`HTTP server error: ${e.message}${e.code === 'EADDRINUSE' ? ` (ports ${CLIENT.port}-${CLIENT.port + 4} are in use; set LANDSCAPELOGICS_PORT)` : ''}`);
});
http.on('listening', () => log(`Landscape Logics app: http://localhost:${PORT} (${CLIENT.label} channel)`));
http.listen(PORT, '127.0.0.1');

const wss = new WebSocketServer({
  server: http,
  verifyClient: (info, cb) => {
    const origin = info.origin || info.req.headers.origin;
    if (ALLOWED_ORIGINS.has(origin)) cb(true);
    else {
      log(`rejected connection from origin ${origin}. Open Landscape Logics at http://localhost:${PORT} instead, or add the origin to LANDSCAPELOGICS_ALLOWED_ORIGINS.`);
      cb(false, 403, 'Origin not allowed');
    }
  },
});
wss.on('error', (e) => e.code !== 'EADDRINUSE' && log(`WebSocket server error: ${e.message}`)); // port clashes are handled above

/** Who is on the other end of MCP (e.g. "Claude Desktop"), once the assistant has introduced itself. */
function mcpClientName() {
  const info = server?.server?.getClientVersion?.();
  if (!info?.name) return null;
  const n = String(info.name);
  const pretty = /claude-ai|claude desktop/i.test(n) ? 'Claude Desktop' : /claude-code/i.test(n) ? 'Claude Code' : /codex/i.test(n) ? 'Codex' : /antigravity|gemini/i.test(n) ? 'Antigravity' : n;
  return info.version ? `${pretty} ${info.version}` : pretty;
}

function sendWelcome(sock) {
  try {
    sock.send(JSON.stringify({ type: 'welcome', connector: 'landscapelogics-mcp', version: VERSION, client: clientArg, clientLabel: CLIENT.label, mcpClient: mcpClientName(), port: PORT }));
  } catch {
    /* the socket closed already */
  }
}

function rejectPending(message) {
  for (const [id, p] of pending) {
    clearTimeout(p.timer);
    p.reject(new Error(message));
    pending.delete(id);
  }
}

wss.on('connection', (sock) => {
  if (app) app.close(4000, 'Another Landscape Logics window connected to this assistant');
  app = sock;
  everConnected = true;
  sock.isAlive = true;
  log('Landscape Logics app connected');
  sendWelcome(sock);
  sock.on('pong', () => (sock.isAlive = true));
  sock.on('message', (raw) => {
    sock.isAlive = true;
    let msg;
    try {
      msg = JSON.parse(String(raw));
    } catch {
      return;
    }
    if (msg.type === 'hello') log(`app hello: project=${msg.project ?? 'none'}`);
    if (msg.type === 'result' && pending.has(msg.id)) {
      const p = pending.get(msg.id);
      pending.delete(msg.id);
      clearTimeout(p.timer);
      msg.ok ? p.resolve(msg.result) : p.reject(new Error(msg.error || `${p.tool} failed in the Landscape Logics app (no reason given).`));
    }
  });
  sock.on('close', (code, reason) => {
    if (app !== sock) return;
    app = null;
    const why = code === 4000 ? 'another Landscape Logics window took over' : code === 1001 ? 'the Landscape Logics tab was closed or reloaded' : 'the Landscape Logics app went away';
    lastDisconnect = { at: Date.now(), reason: why };
    log(`Landscape Logics app disconnected (${why}${reason?.length ? `: ${reason}` : ''})`);
    // Fail calls now instead of letting them sit until their timeout.
    rejectPending(`Landscape Logics disconnected while working (${why}). Nothing after the last finished step was applied. Ask the user to check that Landscape Logics is open with ${CLIENT.label} turned on, then try again.`);
  });
});

// Drop connections that stopped answering (laptop slept, tab frozen), so status and errors stay honest.
const heartbeat = setInterval(() => {
  for (const sock of wss.clients) {
    if (sock.isAlive === false) {
      log('Landscape Logics app stopped responding; closing the connection');
      sock.terminate();
      continue;
    }
    sock.isAlive = false;
    try {
      sock.ping();
    } catch {
      /* closing */
    }
  }
}, HEARTBEAT_MS);
heartbeat.unref?.();

function notConnectedMessage() {
  const where = `http://localhost:${PORT}`;
  const steps = `1) Open Landscape Logics (${where} works best). 2) In the top bar, open Assistants, choose ${CLIENT.menu} (no Assistants button? turn on Settings > Features > AI assistants). The dot turns green when it is connected. Then try again.`;
  if (lastDisconnect && Date.now() - lastDisconnect.at < 10 * 60000) {
    return `The Landscape Logics app disconnected ${Math.round((Date.now() - lastDisconnect.at) / 1000)} s ago (${lastDisconnect.reason}) and has not come back. Ask the user to: ${steps}`;
  }
  if (everConnected) return `The Landscape Logics app is not connected right now. Ask the user to: ${steps}`;
  return `The Landscape Logics app has not connected to this ${CLIENT.label} connector yet (it is listening on port ${PORT}). Ask the user to: ${steps} If Landscape Logics shows "Not found", the app and this connector may be using different ports; see Assistants > Set Up AI Assistants.`;
}

async function waitForApp(ms) {
  const until = Date.now() + ms;
  while (Date.now() < until) {
    if (app && app.readyState === 1) return true;
    await new Promise((r) => setTimeout(r, 250));
  }
  return !!(app && app.readyState === 1);
}

let relay = null;

async function callApp(tool, args, timeoutMs = 60000) {
  if (app && app.readyState === 1) {
    return callAppSocket(tool, args, timeoutMs);
  }
  if (relay) {
    return relay.callApp(tool, args, timeoutMs, () => notConnectedRelayMessage());
  }
  if (!(await waitForApp(CONNECT_GRACE_MS))) throw new Error(notConnectedMessage());
  return callAppSocket(tool, args, timeoutMs);
}

function notConnectedRelayMessage() {
  const steps = `1) Open https://app.landscapelogics.com and sign in. 2) In Assistants → Set Up AI Assistants…, turn ${CLIENT.label} on (pair this computer if asked). The dot turns green when it is connected. Then try again.`;
  if (lastDisconnect && Date.now() - lastDisconnect.at < 10 * 60000) {
    return `The Landscape Logics app disconnected ${Math.round((Date.now() - lastDisconnect.at) / 1000)} s ago (${lastDisconnect.reason}) and has not come back. Ask the user to: ${steps}`;
  }
  if (everConnected) return `The Landscape Logics app is not connected right now. Ask the user to: ${steps}`;
  return `The Landscape Logics app has not connected to this ${CLIENT.label} connector yet. Ask the user to: ${steps}`;
}

async function callAppSocket(tool, args, timeoutMs = 60000) {
  if (!(app && app.readyState === 1) && !(await waitForApp(CONNECT_GRACE_MS))) throw new Error(notConnectedMessage());
  return new Promise((resolve, reject) => {
    const id = randomUUID();
    const timer = setTimeout(() => {
      pending.delete(id);
      reject(
        new Error(
          `Landscape Logics did not finish ${tool} within ${Math.round(timeoutMs / 1000)} s. The app may still be busy (large renders and address lookups are slow) or its tab may be in the background. Call get_design to see what was applied before retrying, and ask the user to keep the Landscape Logics tab visible.`,
        ),
      );
    }, timeoutMs);
    pending.set(id, { resolve, reject, timer, tool });
    try {
      app.send(JSON.stringify({ type: 'call', id, tool, args, timeoutMs }));
    } catch (e) {
      clearTimeout(timer);
      pending.delete(id);
      reject(new Error(`Could not send ${tool} to Landscape Logics (${e.message}). ${notConnectedMessage()}`));
    }
  });
}

// ------------------------------------------------------------------ MCP server
const INSTRUCTIONS = `Landscape Logics is a 3D landscape design app open in the user's browser. These tools edit the live design.

Coordinates and units
- Plan coordinates use the project's units (feet for imperial, meters for metric). Origin = site center. x = east (right), y = north (up). get_design reports the site's x_range and y_range.
- Any length or coordinate may be a number (project units) or a string with units, e.g. "12'6\\"", "18in", "3.5m".
- Points are [x, y]. In a path, an optional third number is an arc bulge for the segment that starts there (tan(sweep/4); 0.41 ≈ quarter circle, positive bows to the right of travel).
- Shapes: {"rect": {"x", "y", "width", "depth"}} centered on x,y (width along x, depth along y), {"circle": {"x", "y", "radius"}}, or {"points": [[x,y], ...]}.
- Heights: hardscape height is the top surface above the ground at its center (0 = at grade; patios usually 0 to 2 in). House height = wall height. Decks: surface height above grade.
- Object rotation 0 faces south (toward -y); rotation_deg turns counter-clockwise.

Recommended workflow
1. get_design to see the site and existing objects (or new_project).
2. For a real property, optionally load_lot_from_address (sends the address to OpenStreetMap; loads aerial imagery, terrain, and building footprints), then render_plan to see the aerial and trace from it.
3. Add the house first, then hardscapes (patio, walks, driveway), decks, walls/fences, structures, then plants and objects. Use search_catalog to find plant, item, and material ids before using them.
4. After a few changes, render_plan (top view with dimensions) and render_3d (perspective) to check your work, then fix problems with update_object or delete_objects.
5. get_quantities for areas, materials, plant counts, and a cost estimate. save_project when the user is happy.

Every change is one undo step in the app; the user can see and adjust everything you do.`;

const server = new McpServer({ name: 'landscapelogics', version: VERSION }, { instructions: INSTRUCTIONS });

const len = z.union([z.number(), z.string()]).describe('number in project units, or a string with units like "12\'6\\"" or "3.5m"');
const point = z.array(z.union([z.number(), z.string()])).min(2).max(4).describe('[x, y] or [x, y, bulge]');
const shape = z
  .object({
    rect: z.object({ x: len, y: len, width: len, depth: len }).optional().describe('rectangle centered on x,y'),
    circle: z.object({ x: len, y: len, radius: len }).optional(),
    points: z.array(point).optional().describe('polygon or polyline points'),
  })
  .describe('exactly one of rect, circle, points');

const common = {
  name: z.string().optional(),
  kind: z.string().optional().describe('hardscape: patio|walkway|driveway|step|lawn|bed|gravel|kitchen|other. wall: wall|retaining|fence|railing|hedge'),
  height: len.optional().describe('height (house: wall height; steps: total top height)'),
  thickness: len.optional().describe('wall width, planter wall width, or slab thickness'),
  elevation: len.optional().describe('base elevation offset (custom shapes, pergolas, kitchens, objects) or house floor height above grade'),
  material: z.string().optional().describe('main material id (search_catalog catalog "materials"); e.g. hardscape surface, deck boards, wall face, house siding'),
  secondary_material: z.string().optional().describe('secondary material id: hardscape coping, planter fill, house roof, wall cap, kitchen countertop, custom shape sides, pergola cover'),
  follow_terrain: z.boolean().optional().describe('hardscape/planter follows the slope (true) or sits level (false)'),
  coping: z.boolean().optional().describe('hardscape border/coping on or off'),
  railing: z.boolean().optional().describe('deck, hardscape, or steps railing'),
  roof_style: z.enum(['hip', 'gable', 'shed', 'flat', 'none']).optional(),
  roof_pitch: z.union([z.string(), z.number()]).optional().describe('e.g. "6/12"'),
  fence_style: z
    .enum(['privacy', 'board-on-board', 'picket', 'horizontal', 'split-rail', 'wrought-iron', 'chain-link', 'vinyl', 'lattice-top', 'glass', 'cable', 'baluster', 'ranch'])
    .optional(),
  preset: z.string().optional().describe('wall/fence preset id, e.g. cedar-privacy-6, white-picket-4, black-iron-5, stone-seat-wall, block-retaining, boxwood-hedge'),
  closed: z.boolean().optional().describe('close a wall/fence/terrain line into a loop'),
  text: z.string().optional(),
  steps: z.number().optional().describe('number of steps (steps type)'),
  rotation_deg: z.number().optional(),
  properties: z.record(z.string(), z.any()).optional().describe('advanced: raw object fields (meters) merged into the object, e.g. {"coping": {"width": 0.4}}'),
};

function toContent(result) {
  const content = [{ type: 'text', text: result?.text ?? JSON.stringify(result) }];
  if (result?.image?.data) content.push({ type: 'image', data: result.image.data, mimeType: result.image.mimeType || 'image/jpeg' });
  return { content };
}

function tool(name, description, inputSchema, opts = {}) {
  server.registerTool(name, { title: opts.title, description, inputSchema, annotations: opts.annotations }, async (args) => {
    try {
      return toContent(await callApp(name, args, opts.timeout));
    } catch (e) {
      return { content: [{ type: 'text', text: `Error: ${e.message}` }], isError: true };
    }
  });
}

const RO = { readOnlyHint: true };

tool('get_design', 'Summary of the open design: units, site size and extents, environment, saved views, and every object with id, type, center, size, area and key properties.', {}, { annotations: RO });

tool(
  'search_catalog',
  'Search the plant (403 species), object (220 items: furniture, kitchen appliances, fire features, lights, decor, play, vehicles...) or material (270) catalogs. Returns ids to pass to other tools.',
  {
    catalog: z.enum(['plants', 'items', 'materials']),
    query: z.string().optional().describe('words to match, e.g. "japanese maple", "fire pit", "flagstone"'),
    category: z.string().optional().describe('plants: shade-tree, ornamental-tree, conifer, palm, shrub, flowering-shrub, hedge, perennial, grass, groundcover, succulent... items: lounge, dining, kitchen, fire, lighting, shade, pots, decor, structures, play, utility, rocks... materials: pavers, brick, concrete, natural-stone, tile, wood-decking, composite-decking, wall-stone, block, stucco, siding, roofing, grass, mulch, gravel, countertop...'),
    zone: z.number().optional().describe('USDA hardiness zone filter for plants'),
    limit: z.number().optional(),
  },
  { annotations: RO },
);

tool(
  'new_project',
  'Start a new design (replaces what is open in the app; the user keeps their saved projects). template "sample" opens a complete example backyard.',
  { name: z.string().optional(), template: z.enum(['empty', 'sample']).optional(), width: len.optional().describe('lot width (east-west)'), depth: len.optional().describe('lot depth (north-south)'), units: z.enum(['imperial', 'metric']).optional() },
);

tool('set_site', 'Change lot size, north rotation, USDA zone, address, client, or project name.', {
  width: len.optional(),
  depth: len.optional(),
  north_deg: z.number().optional(),
  usda_zone: z.number().optional(),
  address: z.string().optional(),
  client: z.string().optional(),
  project_name: z.string().optional(),
});

tool(
  'load_lot_from_address',
  "Load a real property: geocodes the address with OpenStreetMap (the address is sent to that service), then places aerial imagery to scale, terrain elevation, and building footprints (as houses). Ask the user before sending their home address.",
  { address: z.string(), imagery: z.boolean().optional(), terrain: z.boolean().optional(), buildings: z.boolean().optional() },
  { timeout: 120000 },
);

tool(
  'add_object',
  'Add a design element. types: house, hardscape (patio/walkway/driveway/step/lawn/bed/gravel/kitchen base), deck, wall (garden/seat/retaining/hedge via kind), fence, planter, custom (extruded shape: benches, bars, columns, fire pit surrounds), pergola, kitchen (outdoor kitchen island; shape is the back line as points), steps (position + direction_deg), string_lights (points), terrain_line (contour; elevation_value), property_line, label (position + text). Water: pool, spa, pond (shape; water depth, coping and tint are editable with properties), stream (a path). Irrigation (markup layer): irrigation_pipe (points), sprinkler (position; properties.radius in project units, properties.bearing and properties.sweep in degrees), irrigation_valve (position; text = zone name).',
  {
    type: z.enum([
      'house', 'hardscape', 'pool', 'spa', 'pond', 'stream', 'deck', 'wall', 'fence', 'planter', 'custom', 'pergola', 'kitchen',
      'steps', 'string_lights', 'terrain_line', 'property_line', 'label', 'irrigation_pipe', 'sprinkler', 'irrigation_valve',
    ]),
    shape: shape.optional(),
    position: point.optional().describe('steps: top edge center; label, sprinkler, irrigation_valve: location'),
    direction_deg: z.number().optional().describe('steps: direction they go down (0 east, 90 north, 180 west, 270 south)'),
    width: len.optional().describe('steps width'),
    elevation_value: len.optional().describe('terrain_line elevation'),
    ...common,
  },
);

tool(
  'add_opening',
  'Add a door, window, or garage door to a house wall. Pick the wall by compass side (north/south/east/west) or edge index (edge i runs from corner i to corner i+1; see get_design corners).',
  {
    house_id: z.string(),
    wall: z.enum(['north', 'south', 'east', 'west']).optional(),
    edge: z.number().optional(),
    kind: z.enum(['window', 'picture', 'door', 'french', 'slider', 'garage', 'opening']).optional(),
    offset: len.optional().describe('distance from the wall start corner to the opening center (default: middle of the wall)'),
    width: len.optional(),
    height: len.optional(),
    sill: len.optional().describe('bottom of the opening above the floor'),
    recess: len.optional().describe('how far the opening is set back into the wall (deep-set windows and doors)'),
    color: z.string().optional(),
  },
);

tool(
  'place_plants',
  'Place plants by species id (or common name). Give explicit positions or a straight row with a count. scale 1 = mature size; smaller values show newly planted size.',
  {
    species: z.string(),
    positions: z.array(point).optional(),
    row: z.object({ from: point, to: point, count: z.number() }).optional(),
    scale: z.number().optional(),
    container: z.string().optional().describe('1gal, 3gal, 5gal, 15gal, 24box, 36box, bb, flat...'),
  },
);

tool(
  'place_items',
  'Place objects (furniture, grills, fire pits, lights, pots, play equipment, vehicles, people...). Positions are [x, y, rotation_deg]; rotation 0 faces south. Objects sit on patios, decks, and counters automatically.',
  { item: z.string(), positions: z.array(point), colors: z.record(z.string(), z.string()).optional().describe('color slot -> hex, see search_catalog colors'), scale: z.number().optional() },
);

tool(
  'update_object',
  'Change an existing object: any add_object option, a new shape, a new position (plants/objects/labels), move by [dx, dy], or rotate_deg about its center.',
  { id: z.string(), shape: shape.optional(), position: point.optional(), move: point.optional().describe('[dx, dy]'), rotate_deg: z.number().optional(), ...common },
);

tool('delete_objects', 'Delete objects by id.', { ids: z.array(z.string()) }, { annotations: { destructiveHint: true } });

tool(
  'set_terrain',
  'Shape the ground: an overall slope (which side is low and the total drop across the lot), elevation points [x, y, elevation, blend_radius?] for mounds and dips, or clear them. ground_material changes the lawn.',
  {
    slope: z.object({ downhill: z.enum(['north', 'south', 'east', 'west']), drop: len }).nullable().optional().describe('null turns the slope off'),
    elevation_points: z.array(point).optional(),
    clear_points: z.boolean().optional(),
    ground_material: z.string().optional(),
  },
);

tool('set_environment', 'Time of day (0-24, e.g. 13 day, 19.6 dusk, 22 night), season, sky, surroundings, landscape lights, fire features.', {
  time: z.number().optional(),
  season: z.enum(['spring', 'summer', 'fall', 'winter']).optional(),
  sky: z.enum(['clear', 'partly-cloudy', 'overcast']).optional(),
  surroundings: z.enum(['suburban', 'forest', 'meadow', 'mountains', 'desert', 'ocean', 'none']).optional(),
  lights: z.enum(['auto', 'on', 'off']).optional(),
  fire: z.boolean().optional(),
});

tool(
  'render_3d',
  'Render a 3D image of the design to check your work. view: overview (default), north/south/east/west/southeast/... (looking from that side), a saved view name, or a custom eye [x, y, height] and target [x, y, height]. Optional time of day just for this render.',
  {
    view: z.string().optional(),
    eye: point.optional(),
    target: point.optional(),
    time: z.number().optional(),
    width: z.number().optional(),
    height: z.number().optional(),
  },
  { annotations: RO, timeout: 90000 },
);

tool('render_plan', 'Render the 2D site plan (north up, with grid and dimensions) to check positions and layout.', { width: z.number().optional(), height: z.number().optional(), dimensions: z.boolean().optional(), style: z.enum(['color', 'bw']).optional() }, { annotations: RO });

tool('get_quantities', 'Quantities for the design (areas, volumes, wall faces and blocks, deck boards, fence posts, plant schedule, lighting count, cut/fill) plus a rough installed-cost estimate.', {}, { annotations: RO });

tool('save_project', "Save the design in the app's browser storage (it appears under Recent projects).", {});

tool(
  'export_ar',
  "Export the design as a 3D model the user's browser downloads: glb (default) for Blender, Unity, Android AR and the web; usdz for AR Quick Look on iPhone, iPad and Vision Pro; obj for other 3D apps; blender for a ZIP (GLB, aerial photo, build_blend.py and double-click launchers) that builds an organized, ready-to-render .blend file with collections, sun, cameras for saved views and lights.",
  { format: z.enum(['glb', 'usdz', 'obj', 'blender']).optional(), include_terrain: z.boolean().optional().describe('include the ground (default true for glb/obj, false for usdz; always included for blender)') },
  { timeout: 120000 },
);

tool('undo', 'Undo the last change(s) in the app.', { steps: z.number().optional() });

// ------------------------------------------------------------------ start
const transport = new StdioServerTransport();
server.server.oninitialized = () => {
  log(`assistant connected over MCP: ${mcpClientName() ?? 'unknown client'}`);
  if (app && app.readyState === 1) sendWelcome(app);
};
await server.connect(transport);
log('MCP server ready (stdio)');

try {
  relay = await startRelay({ channel: clientArg, version: VERSION, mcpClientName, log });
  if (relay) log('cloud relay ready (https://app.landscapelogics.com)');
} catch (e) {
  log(`cloud relay not started: ${e.message}`);
}

const shutdown = () => {
  clearInterval(heartbeat);
  // Tell the app why it is losing the connection, so it can say "Claude closed" instead of a bare disconnect.
  try {
    app?.close(4001, `${CLIENT.label} closed the Landscape Logics connector`);
  } catch {
    /* ignore */
  }
  void relay?.stop();
  wss.close();
  http.close();
  process.exit(0);
};
process.stdin.on('close', shutdown);
process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);
