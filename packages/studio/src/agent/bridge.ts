// Bridge between Landscape Logics (web and Windows) and local AI assistant connectors (mcp/server.mjs, `landscapelogics-mcp.exe`):
// - Claude channel: scans loopback ports 7520..7525 (7520 web connector + 7521.. native helper)
// - ChatGPT channel: scans loopback ports 7531..7535 (enabled explicitly when user clicks "Share This Project")
// - Gemini channel: scans loopback ports 7541..7545
// - Grok channel (Grok Build): scans loopback ports 7551..7555
// - GitHub Copilot channel: scans loopback ports 7561..7565
import { useSyncExternalStore } from 'react';
import { runAgentTool, AGENT_TOOL_NAMES } from './agentTools';
import { edition } from '@landscapelogics/edition';
import { store } from '../app/store';
import { toolLabel } from './assistantStatus';
import { isRelayChannel, type RelayChannel } from './relayProtocol';

export const DEFAULT_PORT = 7521;
const CLAUDE_PORTS = [7521, 7520, 7522, 7523, 7524, 7525];
const CHATGPT_PORTS = [7531, 7532, 7533, 7534, 7535];
const GEMINI_PORTS = [7541, 7542, 7543, 7544, 7545];
const GROK_PORTS = [7551, 7552, 7553, 7554, 7555];
const COPILOT_PORTS = [7561, 7562, 7563, 7564, 7565];
const KEY = 'groundwork.claudeBridge.v1';
const GEMINI_KEY = 'groundwork.geminiBridge.v1';
const GROK_KEY = 'landscapelogics.grokBridge.v1';
const COPILOT_KEY = 'landscapelogics.copilotBridge.v1';

export interface BridgeState {
  enabled: boolean;
  status: 'off' | 'connecting' | 'connected' | 'waiting';
  port: number;
  lastTool: string | null;
  lastAt: number | null;
  calls: number;
  /** Why the connection dropped, in plain words (null while connected or never connected). */
  error: string | null;
  sharedProjectName?: string | null;
  /** The tool running now, if any. */
  busy: { tool: string; since: number } | null;
  /** The last tool that failed, shown in the menu for a while. */
  lastError: { tool: string | null; message: string; at: number } | null;
  /** Another window or tab took this assistant over; this one stops reconnecting until the user asks for it here again. */
  takenOver?: boolean;
  /** What the connector said about itself when it connected (newer connectors only). */
  connector: { version?: string; mcpClient?: string | null } | null;
  /** When the app started looking without finding a connector. */
  searchingSince: number | null;
  /** Loopback WebSocket (localhost / native) or the Firebase cloud relay (https pages). */
  transport: 'local' | 'relay';
}

/** A tool call the connector gave up on still finishes in the app; this is how long the app waits by default. */
const DEFAULT_TOOL_TIMEOUT_MS = 120000;

function withTimeout<T>(p: Promise<T>, ms: number, tool: string): Promise<T> {
  return new Promise((resolve, reject) => {
    const t = setTimeout(
      () =>
        reject(
          new Error(
            `Landscape Logics took longer than ${Math.round(ms / 1000)} s ${toolLabel(tool)}. It may still finish in the app; call get_design to see what was applied before trying again.`,
          ),
        ),
      ms,
    );
    p.then(
      (v) => {
        clearTimeout(t);
        resolve(v);
      },
      (e) => {
        clearTimeout(t);
        reject(e);
      },
    );
  });
}

function closeReason(code: number, name: string): string | null {
  if (code === 4000) return `Another Landscape Logics window or tab took over ${name}. Press Retry now to use ${name} here instead.`;
  if (code === 4001) return `${name} closed its Landscape Logics connector (the chat ended or ${name} quit). Open ${name} again to reconnect.`;
  return null;
}

// Windows and tabs of this app tell each other when they let an assistant go (closed, turned it off, lost it), so a
// window that another one took over can pick the assistant up again without the user pressing Retry now.
type HandoffMessage = { kind: 'released'; name: string };
const handoff: BroadcastChannel | null = (() => {
  try {
    if (typeof BroadcastChannel !== 'function') return null;
    const ch = new BroadcastChannel('landscapelogics-assistants');
    // Node (the unit tests) keeps running while a channel is open; browsers have no unref.
    (ch as BroadcastChannel & { unref?: () => void }).unref?.();
    return ch;
  } catch {
    return null;
  }
})();

export interface AssistantsState {
  claude: BridgeState;
  chatgpt: BridgeState;
  gemini: BridgeState;
  grok: BridgeState;
  copilot: BridgeState;
}

function channelId(name: string): RelayChannel {
  if (name === 'ChatGPT') return 'chatgpt';
  if (name === 'Gemini') return 'gemini';
  if (name === 'Grok') return 'grok';
  if (name === 'GitHub Copilot') return 'copilot';
  return 'claude';
}

function hostedHttps(): boolean {
  return typeof location !== 'undefined' && location.protocol === 'https:';
}

class AssistantChannel {
  private readonly name: string;
  readonly id: RelayChannel;
  private readonly ports: number[];
  private readonly persistKey: string | null;
  state: BridgeState;
  private sockets = new Map<number, WebSocket>();
  private retryTimer: number | null = null;
  private onChange: () => void;
  private relayWatch: number | null = null;

  constructor(name: string, ports: number[], persistKey: string | null, onChange: () => void) {
    this.name = name;
    this.id = channelId(name);
    this.ports = ports;
    this.persistKey = persistKey;
    this.onChange = onChange;
    handoff?.addEventListener('message', (ev: MessageEvent<HandoffMessage>) => {
      if (ev.data?.kind === 'released' && ev.data.name === this.name && this.state.enabled && this.state.takenOver) this.retryNow();
    });
    let savedEnabled = false;
    let savedPort = ports[0];
    if (persistKey) {
      try {
        const s = JSON.parse(localStorage.getItem(persistKey) || '{}') as Partial<BridgeState>;
        savedEnabled = !!s.enabled;
        if (typeof s.port === 'number') savedPort = s.port;
      } catch {
        /* ignore */
      }
    }
    this.state = {
      enabled: savedEnabled,
      status: 'off',
      port: savedPort,
      lastTool: null,
      lastAt: null,
      calls: 0,
      error: null,
      sharedProjectName: null,
      busy: null,
      lastError: null,
      connector: null,
      searchingSince: null,
      transport: hostedHttps() ? 'relay' : 'local',
    };
  }

  private setState(patch: Partial<BridgeState>) {
    this.state = { ...this.state, ...patch };
    if (this.persistKey) {
      try {
        localStorage.setItem(this.persistKey, JSON.stringify({ enabled: this.state.enabled, port: this.state.port }));
      } catch {
        /* ignore */
      }
    }
    this.onChange();
  }

  /** Tell other windows that this one let the assistant go, if it held it. */
  release() {
    const held = [...this.sockets.values()].some((s) => s.readyState === WebSocket.OPEN);
    if (!held) return;
    for (const s of this.sockets.values()) {
      try {
        s.close();
      } catch {
        /* ignore */
      }
    }
    try {
      handoff?.postMessage({ kind: 'released', name: this.name } satisfies HandoffMessage);
    } catch {
      /* ignore */
    }
  }

  setEnabled(on: boolean, sharedProjectName?: string | null) {
    if (!on) {
      this.release();
      if (this.retryTimer) {
        clearTimeout(this.retryTimer);
        this.retryTimer = null;
      }
      if (this.relayWatch) {
        clearInterval(this.relayWatch);
        this.relayWatch = null;
      }
      for (const s of this.sockets.values()) {
        try {
          s.close();
        } catch {
          /* ignore */
        }
      }
      this.sockets.clear();
      void this.setRelayEnabled(false);
      this.setState({ enabled: false, status: 'off', error: null, sharedProjectName: null, busy: null, searchingSince: null, connector: null, takenOver: false });
      return;
    }
    const open = [...this.sockets.values()].some((s) => s.readyState === WebSocket.OPEN);
    this.setState({
      enabled: true,
      status: open ? 'connected' : 'connecting',
      searchingSince: open ? null : (this.state.searchingSince ?? Date.now()),
      error: null,
      takenOver: false,
      sharedProjectName: sharedProjectName ?? (store.get().screen === 'editor' ? store.get().project.name : null),
      transport: hostedHttps() && edition.cloud ? 'relay' : 'local',
    });
    this.probe();
  }

  setPort(port: number) {
    this.setState({ port });
    if (this.state.enabled) {
      this.setEnabled(false);
      this.setEnabled(true);
    }
  }

  /** Look for the connector now instead of waiting for the next scheduled check. */
  retryNow() {
    if (!this.state.enabled) return;
    if (this.retryTimer) {
      clearTimeout(this.retryTimer);
      this.retryTimer = null;
    }
    this.setState({ searchingSince: this.state.status === 'connected' ? null : Date.now(), error: null, takenOver: false });
    this.probe();
  }

  applyRelayView(view: { connected: boolean; connector: { version?: string; mcpClient?: string | null } | null; takenOver: boolean; error: string | null }) {
    if (!this.state.enabled || this.state.transport !== 'relay') return;
    if (view.takenOver) {
      if (!this.state.takenOver) store.toast(`${this.name} disconnected. ${view.error}`, 'info');
      this.setState({ status: 'waiting', busy: null, error: view.error, searchingSince: null, connector: null, takenOver: true });
      return;
    }
    if (view.connected) {
      const wasConnected = this.state.status === 'connected';
      this.setState({ status: 'connected', error: null, searchingSince: null, connector: view.connector, takenOver: false });
      if (!wasConnected) store.toast(`${this.name} connected to Landscape Logics`, 'success');
      return;
    }
    if (this.state.status === 'connected') {
      const reason = `${this.name}'s connector stopped (the chat may have ended or ${this.name} quit). Landscape Logics will reconnect when it comes back.`;
      store.toast(`${this.name} disconnected. ${reason}`, 'info');
      this.setState({ status: 'waiting', busy: null, error: reason, searchingSince: Date.now(), connector: null });
      return;
    }
    this.setState({ status: 'waiting', searchingSince: this.state.searchingSince ?? Date.now(), takenOver: false });
  }

  markRelayTool(tool: string | null, error: string | null) {
    if (tool && !error) {
      this.setState({ lastTool: tool, lastAt: Date.now(), calls: this.state.calls + 1, busy: { tool, since: Date.now() } });
      return;
    }
    if (error) this.setState({ busy: null, lastAt: Date.now(), lastError: { tool, message: error, at: Date.now() } });
    else this.setState({ busy: null, lastAt: Date.now() });
  }

  private async setRelayEnabled(on: boolean) {
    if (!hostedHttps() || !edition.cloud) return;
    const relay = await import('./cloudRelay');
    if (!relay.prefersCloudRelay()) return;
    if (on) {
      relay.cloudRelayApp.start();
      relay.cloudRelayApp.setChannel(this.id, true);
    } else {
      relay.cloudRelayApp.setChannel(this.id, false);
    }
  }

  private probe() {
    if (!this.state.enabled || this.state.takenOver) return;
    if (hostedHttps() && edition.cloud) {
      void this.probeRelay();
      return;
    }
    const targets = Array.from(new Set([this.state.port, ...this.ports]));
    for (const port of targets) {
      const existing = this.sockets.get(port);
      if (existing && (existing.readyState === WebSocket.OPEN || existing.readyState === WebSocket.CONNECTING)) {
        continue;
      }
      let sock: WebSocket;
      try {
        sock = new WebSocket(`ws://127.0.0.1:${port}`);
      } catch {
        continue;
      }
      this.sockets.set(port, sock);
      sock.onopen = () => {
        const wasConnected = this.state.status === 'connected';
        this.setState({ status: 'connected', port, error: null, searchingSince: null });
        if (!wasConnected) store.toast(`${this.name} connected to Landscape Logics`, 'success');
        sock.send(
          JSON.stringify({
            type: 'hello',
            app: 'landscapelogics-windows',
            version: 1,
            tools: AGENT_TOOL_NAMES,
            project: store.get().screen === 'editor' ? store.get().project.name : null,
          }),
        );
      };
      sock.onmessage = async (ev) => {
        let msg: any;
        try {
          msg = JSON.parse(String(ev.data));
        } catch {
          return;
        }
        if (msg?.type === 'welcome') {
          this.setState({ connector: { version: typeof msg.version === 'string' ? msg.version : undefined, mcpClient: typeof msg.mcpClient === 'string' ? msg.mcpClient : null } });
          return;
        }
        if (msg?.type !== 'call' || typeof msg.id !== 'string' || typeof msg.tool !== 'string') return;
        const tool: string = msg.tool;
        this.setState({ lastTool: tool, lastAt: Date.now(), calls: this.state.calls + 1, busy: { tool, since: Date.now() } });
        // Answer a little before the connector gives up, so the assistant gets our reason, not a bare timeout.
        const limit = typeof msg.timeoutMs === 'number' && msg.timeoutMs > 5000 ? msg.timeoutMs - 2000 : DEFAULT_TOOL_TIMEOUT_MS;
        let reply: Record<string, unknown>;
        try {
          const blocked = edition.cloud?.assistantBlockedReason();
          if (blocked) throw new Error(blocked);
          const result = await withTimeout(runAgentTool(tool, msg.args), limit, tool);
          reply = { type: 'result', id: msg.id, ok: true, result };
          this.setState({ busy: null, lastAt: Date.now() });
        } catch (e) {
          const message = (e as Error)?.message || String(e) || 'Unknown error';
          reply = { type: 'result', id: msg.id, ok: false, error: message };
          this.setState({ busy: null, lastAt: Date.now(), lastError: { tool, message, at: Date.now() } });
        }
        try {
          sock.send(JSON.stringify(reply));
        } catch {
          // The connector went away mid-call; onclose reports it.
        }
      };
      sock.onclose = (ev) => {
        if (this.sockets.get(port) === sock) this.sockets.delete(port);
        const anyOpen = [...this.sockets.values()].some((s) => s.readyState === WebSocket.OPEN);
        if (!this.state.enabled) {
          this.setState({ status: 'off' });
        } else if (ev.code === 4000 && !anyOpen) {
          // Another window or tab connected to this assistant and the connector let this one go. Reconnecting on our own
          // would take it straight back, and the two windows would keep taking it from each other every few seconds, so
          // wait here until the user presses Retry now or turns the assistant on again in this window.
          if (this.retryTimer) {
            clearTimeout(this.retryTimer);
            this.retryTimer = null;
          }
          const reason = closeReason(4000, this.name)!;
          if (!this.state.takenOver) store.toast(`${this.name} disconnected. ${reason}`, 'info');
          this.setState({ status: 'waiting', busy: null, error: reason, searchingSince: null, connector: null, takenOver: true });
        } else if (!anyOpen) {
          const wasConnected = this.state.status === 'connected' && this.state.port === port;
          if (wasConnected) {
            const reason = closeReason(ev.code, this.name) ?? `${this.name}'s connector stopped (the chat may have ended or ${this.name} quit). Landscape Logics will reconnect when it comes back.`;
            store.toast(`${this.name} disconnected. ${reason}`, 'info');
            this.setState({ status: 'waiting', busy: null, error: reason, searchingSince: Date.now(), connector: null });
          } else if (this.state.status !== 'waiting' || this.state.searchingSince == null) {
            this.setState({ status: 'waiting', searchingSince: this.state.searchingSince ?? Date.now() });
          }
          this.scheduleRetry();
        }
      };
      sock.onerror = () => {
        /* onclose handles cleanup */
      };
    }
    this.scheduleRetry();
  }

  private scheduleRetry() {
    if (!this.state.enabled || this.state.takenOver || this.retryTimer) return;
    this.retryTimer = window.setTimeout(() => {
      this.retryTimer = null;
      this.probe();
    }, 3000);
  }

  private async probeRelay() {
    if (!this.state.enabled || this.state.takenOver) return;
    const relay = await import('./cloudRelay');
    if (!relay.cloudRelayAvailable()) {
      this.setState({
        status: 'waiting',
        error: 'Sign in to Landscape Logics to use AI assistants on this site.',
        searchingSince: this.state.searchingSince ?? Date.now(),
        transport: 'relay',
      });
      this.scheduleRetry();
      return;
    }
    ensureRelayBridge(relay);
    relay.cloudRelayApp.start();
    relay.cloudRelayApp.setChannel(this.id, true);
    this.applyRelayView(relay.cloudRelayApp.view(this.id));
    if (!this.relayWatch) {
      this.relayWatch = window.setInterval(() => {
        if (!this.state.enabled) return;
        this.applyRelayView(relay.cloudRelayApp.view(this.id));
      }, 2000);
    }
    if (isRelayChannel(this.id) && this.state.status !== 'connected') this.scheduleRetry();
  }
}

let relayBridged = false;
function ensureRelayBridge(relay: typeof import('./cloudRelay')) {
  if (relayBridged) return;
  relayBridged = true;
  relay.cloudRelayApp.setHooks({
    onStart: (channel, tool) => channels[channel].markRelayTool(tool, null),
    onDone: (channel, tool, error) => channels[channel].markRelayTool(tool, error),
  });
  relay.cloudRelayApp.subscribe((channel, view) => channels[channel].applyRelayView(view));
}

const listeners = new Set<() => void>();
let snapshot: AssistantsState;

function notify() {
  snapshot = channelStates();
  listeners.forEach((l) => l());
}

const claudeChannel = new AssistantChannel('Claude', CLAUDE_PORTS, KEY, notify);
const chatgptChannel = new AssistantChannel('ChatGPT', CHATGPT_PORTS, null, notify);
const geminiChannel = new AssistantChannel('Gemini', GEMINI_PORTS, GEMINI_KEY, notify);
const grokChannel = new AssistantChannel('Grok', GROK_PORTS, GROK_KEY, notify);
const copilotChannel = new AssistantChannel('GitHub Copilot', COPILOT_PORTS, COPILOT_KEY, notify);
const channels: Record<keyof AssistantsState, AssistantChannel> = {
  claude: claudeChannel,
  chatgpt: chatgptChannel,
  gemini: geminiChannel,
  grok: grokChannel,
  copilot: copilotChannel,
};
function channelStates(): AssistantsState {
  return {
    claude: claudeChannel.state,
    chatgpt: chatgptChannel.state,
    gemini: geminiChannel.state,
    grok: grokChannel.state,
    copilot: copilotChannel.state,
  };
}
snapshot = channelStates();

// A closing window hands its assistants back, so a window that was waiting on them takes over.
if (typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
  window.addEventListener('pagehide', () => {
    for (const c of Object.values(channels)) c.release();
  });
}

export function useAssistants(): AssistantsState {
  return useSyncExternalStore(
    (l) => {
      listeners.add(l);
      return () => listeners.delete(l);
    },
    () => snapshot,
  );
}

export function useBridge(): BridgeState {
  return useAssistants().claude;
}

export function setBridgeEnabled(on: boolean) {
  claudeChannel.setEnabled(on);
}

export function setBridgePort(port: number) {
  claudeChannel.setPort(port);
}

export function shareProjectWithChatGPT() {
  const name = store.get().screen === 'editor' ? store.get().project.name : 'Current Project';
  chatgptChannel.setEnabled(true, name);
}

export function stopSharingWithChatGPT() {
  chatgptChannel.setEnabled(false);
}

export function setGeminiEnabled(on: boolean) {
  geminiChannel.setEnabled(on);
}

/** Turn an assistant on or off. ChatGPT is on only while it shares the open project, so on means "share this project". */
export function setAssistantEnabled(which: keyof AssistantsState, on: boolean) {
  if (which === 'chatgpt') {
    if (on) shareProjectWithChatGPT();
    else stopSharingWithChatGPT();
    return;
  }
  channels[which].setEnabled(on);
}

/** Look for an assistant's connector right away (the "Retry now" button). */
export function retryAssistant(which: keyof AssistantsState) {
  channels[which].retryNow();
  if (hostedHttps() && edition.cloud) {
    void import('./cloudRelay').then((relay) => relay.cloudRelayApp.retry(channels[which].id));
  }
}

export function startBridgeIfEnabled() {
  // ChatGPT isn't remembered: it shares one project at a time, by choice.
  for (const c of [claudeChannel, geminiChannel, grokChannel, copilotChannel]) {
    if (c.state.enabled) c.setEnabled(true);
  }
}
