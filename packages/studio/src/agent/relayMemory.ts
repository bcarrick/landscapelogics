// In-memory stand-in for the Firestore relay, used by unit tests of the tool request/response round-trip,
// timeouts and isolation. The live app and connector talk to Firestore; the protocol is the same.
import {
  isFresh,
  packRelayResult,
  unpackRelayResult,
  type AgentLikeResult,
  type RelayCall,
  type RelayChannel,
} from './relayProtocol';

export interface MemoryRelayAccount {
  uid: string;
  pairingHash: string | null;
  revoked: boolean;
}

export class MemoryRelay {
  accounts = new Map<string, MemoryRelayAccount>();
  tokens = new Map<string, string>(); // hash -> uid
  apps = new Map<string, { sessionId: string; heartbeat: number; channels: Record<string, boolean> }>();
  connectors = new Map<string, { heartbeat: number; sessionId: string }>(); // uid:channel
  calls = new Map<string, RelayCall & { uid: string }>();
  storage = new Map<string, Uint8Array>();

  pair(uid: string, hash: string) {
    this.accounts.set(uid, { uid, pairingHash: hash, revoked: false });
    this.tokens.set(hash, uid);
  }

  revoke(uid: string) {
    const a = this.accounts.get(uid);
    if (!a) return;
    if (a.pairingHash) this.tokens.delete(a.pairingHash);
    a.revoked = true;
    a.pairingHash = null;
  }

  signIn(hash: string): { uid: string } {
    const uid = this.tokens.get(hash);
    if (!uid) throw new Error('Pairing token missing or not accepted.');
    const a = this.accounts.get(uid);
    if (!a || a.revoked) throw new Error('Pairing token missing or not accepted.');
    return { uid };
  }

  putApp(uid: string, sessionId: string, channels: Record<string, boolean>, now = Date.now()) {
    this.apps.set(uid, { sessionId, heartbeat: now, channels });
  }

  putConnector(uid: string, channel: RelayChannel, sessionId: string, now = Date.now()) {
    this.connectors.set(`${uid}:${channel}`, { heartbeat: now, sessionId });
  }

  appReady(uid: string, channel: RelayChannel, now = Date.now()): boolean {
    const app = this.apps.get(uid);
    const conn = this.connectors.get(`${uid}:${channel}`);
    return !!app && !!app.channels[channel] && isFresh(app.heartbeat, now) && !!conn && isFresh(conn.heartbeat, now);
  }

  createCall(uid: string, call: RelayCall) {
    this.calls.set(`${uid}:${call.id}`, { ...call, uid });
  }

  readCall(uid: string, id: string) {
    return this.calls.get(`${uid}:${id}`) ?? null;
  }

  /** The owning app runs the tool and writes the result. Another uid cannot see or finish the call. */
  async finishCall(uid: string, id: string, run: (tool: string, args: unknown) => Promise<AgentLikeResult> | AgentLikeResult) {
    const call = this.calls.get(`${uid}:${id}`);
    if (!call) throw new Error('No such call.');
    if (call.uid !== uid) throw new Error('That call belongs to another account.');
    call.status = 'running';
    try {
      const args = JSON.parse(call.argsJson || '{}');
      const result = await run(call.tool, args);
      const packed = packRelayResult(result, uid, id);
      if (packed.imageBytes && packed.imagePath) this.storage.set(packed.imagePath, packed.imageBytes);
      if (packed.resultPath) {
        const body = packed.imageBytes
          ? JSON.stringify({ text: result.text, imageStored: true, mimeType: result.image?.mimeType || 'image/jpeg' })
          : JSON.stringify(result);
        this.storage.set(packed.resultPath, new TextEncoder().encode(body));
      }
      call.status = 'done';
      call.resultJson = packed.resultJson;
      call.resultPath = packed.resultPath;
      call.imagePath = packed.imagePath;
      call.imageMimeType = packed.imageMimeType;
      call.finishedAt = Date.now();
      call.error = null;
    } catch (e) {
      call.status = 'error';
      call.error = (e as Error).message || String(e);
      call.finishedAt = Date.now();
    }
  }

  async waitForResult(uid: string, id: string, timeoutMs: number): Promise<AgentLikeResult> {
    const until = Date.now() + timeoutMs;
    while (Date.now() < until) {
      const call = this.calls.get(`${uid}:${id}`);
      if (call?.status === 'done') {
        let storedJson: string | null = call.resultJson;
        if (call.resultPath) {
          const bytes = this.storage.get(call.resultPath);
          storedJson = bytes ? new TextDecoder().decode(bytes) : null;
        }
        let imageBase64: string | null = null;
        if (call.imagePath) {
          const bytes = this.storage.get(call.imagePath);
          if (bytes) imageBase64 = Buffer.from(bytes).toString('base64');
        }
        return unpackRelayResult(call, { resultJson: storedJson, imageBase64 });
      }
      if (call?.status === 'error') throw new Error(call.error || 'The tool failed.');
      await new Promise((r) => setTimeout(r, 10));
    }
    throw new Error(`timed out after ${timeoutMs} ms`);
  }
}
