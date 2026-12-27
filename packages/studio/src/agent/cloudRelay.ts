// Browser side of the MCP cloud relay. On https pages the Assistants menu talks to mcp/server.mjs through
// Firestore listeners instead of ws://127.0.0.1, which Safari blocks as mixed content and Chrome gates behind
// Local Network Access. Localhost and the Windows WebView keep using the loopback WebSocket.
import {
  collection,
  deleteDoc,
  doc,
  getDoc,
  onSnapshot,
  setDoc,
  updateDoc,
  type Unsubscribe,
} from 'firebase/firestore';
import { getDownloadURL, ref, uploadBytes, deleteObject } from 'firebase/storage';
import { db, storage } from '../cloud/firebase';
import { currentUser } from '../cloud/auth';
import { edition } from '@landscapelogics/edition';
import { isTauri } from '@landscapelogics/platform';
import { runAgentTool, AGENT_TOOL_NAMES } from './agentTools';
import { store } from '../app/store';
import { toolLabel } from './assistantStatus';
import {
  RELAY_CHANNELS,
  RELAY_HEARTBEAT_MS,
  emptyChannels,
  isFresh,
  isRelayChannel,
  packRelayResult,
  parseArgsJson,
  type RelayCall,
  type RelayChannel,
  type RelayConnectorPresence,
} from './relayProtocol';

export interface RelayChannelView {
  connected: boolean;
  connector: { version?: string; mcpClient?: string | null } | null;
  takenOver: boolean;
  error: string | null;
}

type ChannelListener = (channel: RelayChannel, view: RelayChannelView) => void;
type ToolHooks = {
  onStart: (channel: RelayChannel, tool: string) => void;
  onDone: (channel: RelayChannel, tool: string, error: string | null) => void;
};

const SESSION_KEY = 'landscapelogics.mcpRelay.session.v1';

function newSessionId(): string {
  const id = (typeof crypto !== 'undefined' && crypto.randomUUID ? crypto.randomUUID() : `s${Date.now()}${Math.random()}`).replace(/[^A-Za-z0-9_-]/g, '').slice(0, 80);
  return id.length >= 8 ? id : `sess${Date.now()}`;
}

function sessionId(): string {
  try {
    const saved = sessionStorage.getItem(SESSION_KEY);
    if (saved && /^[A-Za-z0-9_-]{8,80}$/.test(saved)) return saved;
    const id = newSessionId();
    sessionStorage.setItem(SESSION_KEY, id);
    return id;
  } catch {
    return newSessionId();
  }
}

/** https pages (the hosted app) use the cloud relay. Loopback and the Windows WebView keep the local WebSocket. */
export function prefersCloudRelay(): boolean {
  if (typeof location === 'undefined') return false;
  if (isTauri()) return false;
  return location.protocol === 'https:';
}

export function cloudRelayAvailable(): boolean {
  return !!edition.cloud && !!currentUser();
}

class CloudRelayApp {
  private uid: string | null = null;
  private session = sessionId();
  private channels = emptyChannels();
  private unsubs: Unsubscribe[] = [];
  private heartbeatTimer: number | null = null;
  private connectors = new Map<RelayChannel, RelayConnectorPresence>();
  private appSession: string | null = null;
  private handling = new Set<string>();
  private listeners = new Set<ChannelListener>();
  private hooks: ToolHooks | null = null;
  private started = false;

  setHooks(hooks: ToolHooks) {
    this.hooks = hooks;
  }

  subscribe(listener: ChannelListener): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  setChannel(channel: RelayChannel, on: boolean) {
    this.channels[channel] = on;
    if (on) this.start();
    void this.writePresence();
    this.emit(channel);
    if (!RELAY_CHANNELS.some((c) => this.channels[c])) this.stopHeartbeatSoon();
  }

  retry(channel: RelayChannel) {
    this.session = newSessionId();
    try {
      sessionStorage.setItem(SESSION_KEY, this.session);
    } catch {
      /* ignore */
    }
    this.channels[channel] = true;
    this.start();
    void this.writePresence();
    this.emit(channel);
  }

  start() {
    const user = currentUser();
    if (!user || !edition.cloud) return;
    if (this.started && this.uid === user.uid) {
      void this.writePresence();
      return;
    }
    this.stop();
    this.uid = user.uid;
    this.started = true;
    this.session = sessionId();
    const uid = user.uid;
    this.unsubs.push(
      onSnapshot(doc(db, 'users', uid, 'mcpRelay', 'app'), (snap) => {
        const sid = snap.exists() ? String(snap.data().sessionId ?? '') : null;
        this.appSession = sid;
        for (const ch of RELAY_CHANNELS) this.emit(ch);
      }),
    );
    this.unsubs.push(
      onSnapshot(collection(db, 'users', uid, 'mcpRelayConnectors'), (snap) => {
        this.connectors.clear();
        for (const d of snap.docs) {
          if (!isRelayChannel(d.id)) continue;
          this.connectors.set(d.id, d.data() as RelayConnectorPresence);
        }
        for (const ch of RELAY_CHANNELS) this.emit(ch);
      }),
    );
    this.unsubs.push(
      onSnapshot(collection(db, 'users', uid, 'mcpRelayCalls'), (snap) => {
        for (const d of snap.docs) void this.maybeHandle(d.id, d.data() as RelayCall);
      }),
    );
    this.heartbeatTimer = window.setInterval(() => void this.writePresence(), RELAY_HEARTBEAT_MS);
    void this.writePresence();
  }

  stop() {
    for (const u of this.unsubs) u();
    this.unsubs = [];
    if (this.heartbeatTimer) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = null;
    }
    this.started = false;
    const uid = this.uid;
    this.uid = null;
    if (uid) {
      void getDoc(doc(db, 'users', uid, 'mcpRelay', 'app'))
        .then((snap) => {
          if (snap.exists() && snap.data().sessionId === this.session) return deleteDoc(doc(db, 'users', uid, 'mcpRelay', 'app'));
        })
        .catch(() => undefined);
    }
  }

  view(channel: RelayChannel): RelayChannelView {
    const now = Date.now();
    const takenOver = !!(this.appSession && this.appSession !== this.session && this.channels[channel]);
    const conn = this.connectors.get(channel);
    const connected = !takenOver && this.channels[channel] && !!conn && isFresh(conn.heartbeat, now);
    return {
      connected,
      connector: conn ? { version: conn.version ?? undefined, mcpClient: conn.mcpClient } : null,
      takenOver,
      error: takenOver
        ? `Another Landscape Logics window or tab took over this assistant. Press Retry now to use it here instead.`
        : null,
    };
  }

  private emit(channel: RelayChannel) {
    const v = this.view(channel);
    for (const l of this.listeners) l(channel, v);
  }

  private stopHeartbeatSoon() {
    if (this.heartbeatTimer) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = null;
    }
  }

  private async writePresence() {
    const uid = this.uid ?? currentUser()?.uid;
    if (!uid || !edition.cloud) return;
    if (!RELAY_CHANNELS.some((c) => this.channels[c])) return;
    const project = store.get().screen === 'editor' ? store.get().project.name : null;
    try {
      await setDoc(doc(db, 'users', uid, 'mcpRelay', 'app'), {
        schemaVersion: 1,
        sessionId: this.session,
        heartbeat: Date.now(),
        project,
        tools: AGENT_TOOL_NAMES.slice(0, 80),
        channels: { ...this.channels },
      });
    } catch {
      /* rules or network: the menu keeps looking */
    }
  }

  private async maybeHandle(id: string, call: RelayCall) {
    if (!this.uid || this.handling.has(id)) return;
    if (call.status !== 'pending' || !isRelayChannel(call.channel)) return;
    if (!this.channels[call.channel]) return;
    if (this.appSession && this.appSession !== this.session) return;
    this.handling.add(id);
    const channel = call.channel;
    const tool = call.tool;
    this.hooks?.onStart(channel, tool);
    const refDoc = doc(db, 'users', this.uid, 'mcpRelayCalls', id);
    try {
      await updateDoc(refDoc, {
        schemaVersion: 1,
        id,
        channel,
        tool,
        argsJson: call.argsJson,
        status: 'running',
        timeoutMs: call.timeoutMs,
        createdAt: call.createdAt,
        connectorSessionId: call.connectorSessionId,
        appSessionId: this.session,
        resultJson: null,
        resultPath: null,
        imagePath: null,
        imageMimeType: null,
        error: null,
        finishedAt: null,
      });
      const blocked = edition.cloud?.assistantBlockedReason();
      if (blocked) throw new Error(blocked);
      let args: unknown = {};
      try {
        args = parseArgsJson(call.argsJson);
      } catch {
        throw new Error('The connector sent arguments that were not valid JSON.');
      }
      const limit = call.timeoutMs > 5000 ? call.timeoutMs - 2000 : 120000;
      const result = await withTimeout(runAgentTool(tool, args), limit, tool);
      const packed = packRelayResult(result, this.uid, id);
      if (packed.imageBytes && packed.imagePath) {
        await uploadBytes(ref(storage, packed.imagePath), packed.imageBytes, { contentType: packed.imageMimeType || 'image/jpeg' });
      }
      if (packed.resultPath) {
        const body = packed.imageBytes
          ? JSON.stringify({ text: result.text, imageStored: true, mimeType: result.image?.mimeType || 'image/jpeg' })
          : JSON.stringify(result);
        await uploadBytes(ref(storage, packed.resultPath), new TextEncoder().encode(body), { contentType: 'application/json' });
      }
      await updateDoc(refDoc, {
        schemaVersion: 1,
        id,
        channel,
        tool,
        argsJson: call.argsJson,
        status: 'done',
        timeoutMs: call.timeoutMs,
        createdAt: call.createdAt,
        connectorSessionId: call.connectorSessionId,
        appSessionId: this.session,
        resultJson: packed.resultJson,
        resultPath: packed.resultPath,
        imagePath: packed.imagePath,
        imageMimeType: packed.imageMimeType,
        error: null,
        finishedAt: Date.now(),
      });
      this.hooks?.onDone(channel, tool, null);
    } catch (e) {
      const message = ((e as Error)?.message || String(e) || 'Unknown error').slice(0, 4000);
      try {
        await updateDoc(refDoc, {
          schemaVersion: 1,
          id,
          channel,
          tool,
          argsJson: call.argsJson,
          status: 'error',
          timeoutMs: call.timeoutMs,
          createdAt: call.createdAt,
          connectorSessionId: call.connectorSessionId,
          appSessionId: this.session,
          resultJson: null,
          resultPath: null,
          imagePath: null,
          imageMimeType: null,
          error: message,
          finishedAt: Date.now(),
        });
      } catch {
        /* connector will time out */
      }
      this.hooks?.onDone(channel, tool, message);
    } finally {
      this.handling.delete(id);
    }
  }
}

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

export const cloudRelayApp = new CloudRelayApp();

if (typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
  window.addEventListener('pagehide', () => cloudRelayApp.stop());
}

/** Download a stored relay payload (used by tests and by the connector; the browser writes, it does not read results). */
export async function readRelayStorage(path: string): Promise<Uint8Array> {
  const url = await getDownloadURL(ref(storage, path));
  const res = await fetch(url);
  return new Uint8Array(await res.arrayBuffer());
}

export async function deleteRelayStorage(path: string): Promise<void> {
  await deleteObject(ref(storage, path)).catch(() => undefined);
}
