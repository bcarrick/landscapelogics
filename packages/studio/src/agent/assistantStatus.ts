import { ASSISTANT_APPS_SHORT, ASSISTANT_IDS, ASSISTANT_NAMES } from './assistantSetup';

// Plain-language status for an assistant connection (Claude, ChatGPT, Gemini): one short title, a detail
// line, and what to do about it. Pure, so the menu, the setup dialog and the tests all say the same thing.

export type AssistantTone = 'off' | 'searching' | 'ok' | 'busy' | 'error';

export interface AssistantStatusInput {
  enabled: boolean;
  status: 'off' | 'connecting' | 'connected' | 'waiting';
  port: number;
  lastTool: string | null;
  lastAt: number | null;
  calls: number;
  /** A connection problem (why the link dropped), not a tool failure. */
  error: string | null;
  busy?: { tool: string; since: number } | null;
  lastError?: { tool: string | null; message: string; at: number } | null;
  connector?: { version?: string; mcpClient?: string | null } | null;
  searchingSince?: number | null;
  /** Another window or tab took the assistant over; this one waits for Retry now. */
  takenOver?: boolean;
  /** Loopback WebSocket, or the Firebase cloud relay on https pages. */
  transport?: 'local' | 'relay';
}

export interface AssistantStatus {
  tone: AssistantTone;
  title: string;
  detail: string;
  /** What the user can do, when something needs doing. */
  fix?: string;
}

export interface StatusContext {
  now: number;
  /** "web" serves the connector with Node, "windows" bundles landscapelogics-mcp.exe. */
  host: 'web' | 'windows';
  /** True when the page is on an https site, which browsers may block from reaching local apps. */
  hostedPage?: boolean;
}

/** How long the app looks for a connector before it says "not found" instead of "looking". */
export const NOT_FOUND_AFTER_MS = 10000;
/** How long a failed action keeps the status red. */
export const ERROR_VISIBLE_MS = 90000;

export const TOOL_LABELS: Record<string, string> = {
  get_design: 'reading the design',
  search_catalog: 'searching the catalog',
  new_project: 'starting a project',
  set_site: 'setting up the lot',
  load_lot_from_address: 'loading the lot',
  add_object: 'adding an element',
  add_opening: 'adding a door or window',
  place_plants: 'placing plants',
  place_items: 'placing objects',
  update_object: 'editing',
  delete_objects: 'deleting',
  set_terrain: 'shaping terrain',
  set_environment: 'changing lighting',
  render_3d: 'rendering 3D',
  render_plan: 'checking the plan',
  get_quantities: 'reading quantities',
  save_project: 'saving',
  export_ar: 'exporting',
  undo: 'undoing',
};

export const toolLabel = (tool: string | null | undefined) => (tool ? (TOOL_LABELS[tool] ?? tool.replace(/_/g, ' ')) : 'working');

export function ago(ms: number): string {
  const s = Math.max(0, Math.round(ms / 1000));
  if (s < 5) return 'just now';
  if (s < 60) return `${s} s ago`;
  const m = Math.round(s / 60);
  return m < 60 ? `${m} min ago` : `${Math.round(m / 60)} h ago`;
}

function setupHint(name: string, ctx: StatusContext): string {
  const id = ASSISTANT_IDS.find((k) => ASSISTANT_NAMES[k] === name) ?? 'claude';
  const app = ASSISTANT_APPS_SHORT[id];
  const connector = ctx.host === 'windows' ? 'the Landscape Logics connector (landscapelogics-mcp.exe)' : 'the Landscape Logics connector (mcp/server.mjs)';
  const base = `Open a chat in ${app} with ${connector} added (Set Up shows how). Landscape Logics finds it automatically.`;
  const hosted = ctx.hostedPage
    ? ' This page is on https://app.landscapelogics.com, so Landscape Logics uses the cloud relay: pair this computer in Set Up AI Assistants, start the connector with that pairing, and keep this tab open.'
    : '';
  return base + hosted;
}

export function describeAssistant(st: AssistantStatusInput, name: string, ctx: StatusContext): AssistantStatus {
  const { now } = ctx;
  if (!st.enabled) return { tone: 'off', title: `${name} is off`, detail: `Turn ${name} on to let it design in Landscape Logics.` };

  const via = st.connector?.mcpClient ? ` (${st.connector.mcpClient})` : '';
  const recentError = st.lastError && now - st.lastError.at < ERROR_VISIBLE_MS ? st.lastError : null;

  if (st.status === 'connected') {
    if (st.busy) {
      const secs = Math.round((now - st.busy.since) / 1000);
      return {
        tone: 'busy',
        title: `${name} is ${toolLabel(st.busy.tool)}…`,
        detail: secs >= 3 ? `Working for ${secs} s${secs >= 45 ? '. Large renders and address lookups can take a minute or two.' : '.'}` : `Connected${via}.`,
      };
    }
    if (recentError) {
      return {
        tone: 'error',
        title: `${name}'s last action failed`,
        detail: `${recentError.tool ? `${capitalize(toolLabel(recentError.tool))}: ` : ''}${recentError.message}`,
        fix: `${name} was told why and can try again. Still connected${via}.`,
      };
    }
    const last = st.lastTool && st.lastAt ? ` Last: ${toolLabel(st.lastTool)}, ${ago(now - st.lastAt)}.` : ' Ask it to design something.';
    const where = st.transport === 'relay' || ctx.hostedPage ? 'Ready through the cloud relay.' : `Ready on port ${st.port}.`;
    return { tone: 'ok', title: `${name} connected${via}`, detail: `${where}${last}` };
  }

  // Enabled but not connected.
  if (st.takenOver) {
    return {
      tone: 'error',
      title: `${name} is in another window`,
      detail: st.error ?? `Another Landscape Logics window or tab is using ${name}.`,
      fix: `Press Retry now to use ${name} here. The other window then lets go.`,
    };
  }
  if (st.error) {
    return { tone: 'error', title: `${name} disconnected`, detail: st.error, fix: `Landscape Logics keeps trying to reconnect. ${setupHint(name, ctx)}` };
  }
  const searchingFor = st.searchingSince ? now - st.searchingSince : 0;
  if (searchingFor < NOT_FOUND_AFTER_MS) {
    const looking = st.transport === 'relay' || ctx.hostedPage
      ? `Waiting for ${name}'s paired Landscape Logics connector to reach the cloud relay.`
      : `Checking for ${name}'s Landscape Logics connector on this computer.`;
    return { tone: 'searching', title: `Looking for ${name}…`, detail: looking };
  }
  const missing = st.transport === 'relay' || ctx.hostedPage
    ? `No ${name} connector has reached the cloud relay for ${Math.round(searchingFor / 1000)} s. Landscape Logics keeps checking.`
    : `No ${name} connector is running on this computer (checked ports ${st.port} and nearby for ${Math.round(searchingFor / 1000)} s). Landscape Logics keeps checking.`;
  return {
    tone: 'error',
    title: `${name} not found`,
    detail: missing,
    fix: setupHint(name, ctx),
  };
}

export const TONE_COLORS: Record<AssistantTone, string> = {
  off: '#868e96',
  searching: '#fab005',
  ok: '#51cf66',
  busy: '#4dabf7',
  error: '#ff6b6b',
};

function capitalize(s: string) {
  return s ? s[0].toUpperCase() + s.slice(1) : s;
}
