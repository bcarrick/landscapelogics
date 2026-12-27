// Shared protocol for the Firebase cloud relay that lets mcp/server.mjs reach Landscape Logics on
// https://app.landscapelogics.com (and any other https page) without a loopback WebSocket.
// Pure: the browser, the connector, the Cloud Functions and the tests all use the same shapes and limits.

export const RELAY_CHANNELS = ['claude', 'chatgpt', 'gemini', 'grok', 'copilot'] as const;
export type RelayChannel = (typeof RELAY_CHANNELS)[number];

export const RELAY_TOKEN_PREFIX = 'llr_';
/** llr_ followed by 43 base64url characters (32 random bytes). */
export const RELAY_TOKEN_PATTERN = /^llr_[A-Za-z0-9_-]{43}$/;

export const RELAY_SCHEMA = 1;
/** Stay well under Firestore's 1 MiB document cap (result JSON, args JSON, field names). */
export const RELAY_INLINE_LIMIT = 700_000;
export const RELAY_ARGS_LIMIT = 100_000;
export const RELAY_HEARTBEAT_MS = 8_000;
export const RELAY_STALE_MS = 25_000;
export const RELAY_SIGNIN_URL = 'https://us-central1-landscape-logics.cloudfunctions.net/mcpRelaySignIn';

export const RELAY_TOOL_NAMES_MAX = 80;
export const RELAY_ERROR_MAX = 4_000;
export const RELAY_TEXT_MAX = 200_000;

export interface RelayAppPresence {
  schemaVersion: 1;
  sessionId: string;
  heartbeat: number;
  project: string | null;
  tools: string[];
  channels: Record<RelayChannel, boolean>;
}

export interface RelayConnectorPresence {
  schemaVersion: 1;
  channel: RelayChannel;
  sessionId: string;
  heartbeat: number;
  version: string | null;
  mcpClient: string | null;
}

export type RelayCallStatus = 'pending' | 'running' | 'done' | 'error';

export interface RelayCall {
  schemaVersion: 1;
  id: string;
  channel: RelayChannel;
  tool: string;
  argsJson: string;
  status: RelayCallStatus;
  timeoutMs: number;
  createdAt: number;
  connectorSessionId: string;
  appSessionId: string | null;
  resultJson: string | null;
  resultPath: string | null;
  imagePath: string | null;
  imageMimeType: string | null;
  error: string | null;
  finishedAt: number | null;
}

export interface AgentLikeResult {
  text: string;
  image?: { data: string; mimeType: string };
}

export interface PackedRelayResult {
  /** Inline JSON of the tool result, or of `{ text, imageStored: true }` when the image went to Storage. */
  resultJson: string | null;
  /** When the whole result is too large even without the image, it is stored as JSON in Storage. */
  resultPath: string | null;
  imageBytes: Uint8Array | null;
  imageMimeType: string | null;
  imagePath: string | null;
}

export function isRelayChannel(v: unknown): v is RelayChannel {
  return typeof v === 'string' && (RELAY_CHANNELS as readonly string[]).includes(v);
}

export function isFresh(heartbeat: number | null | undefined, now: number, staleMs = RELAY_STALE_MS): boolean {
  return typeof heartbeat === 'number' && heartbeat > 0 && now - heartbeat <= staleMs && heartbeat - now <= staleMs;
}

export function utf8Size(s: string): number {
  return new TextEncoder().encode(s).length;
}

export function emptyChannels(): Record<RelayChannel, boolean> {
  return { claude: false, chatgpt: false, gemini: false, grok: false, copilot: false };
}

export function relayImagePath(uid: string, callId: string): string {
  return `users/${uid}/mcpRelay/${callId}.jpg`;
}

export function relayResultPath(uid: string, callId: string): string {
  return `users/${uid}/mcpRelay/${callId}.json`;
}

export function pairingFileHint(): string {
  return '~/.landscapelogics/relay.json';
}

export function pairCommand(serverPath: string, token: string, channel: RelayChannel): string {
  const client = channel === 'claude' ? '' : ` --client ${channel}`;
  const quoted = /[\s"']/.test(serverPath) ? `"${serverPath.replace(/"/g, '\\"')}"` : serverPath;
  return `node ${quoted}${client} --pair ${token}`;
}

export function decodeBase64(data: string): Uint8Array {
  if (typeof Buffer !== 'undefined') return Uint8Array.from(Buffer.from(data, 'base64'));
  const bin = atob(data);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

export function encodeBase64(bytes: Uint8Array): string {
  if (typeof Buffer !== 'undefined') return Buffer.from(bytes).toString('base64');
  let bin = '';
  for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]!);
  return btoa(bin);
}

/**
 * Keep a tool result inside Firestore's document limit. Small results stay inline. A JPEG that would push the
 * document over RELAY_INLINE_LIMIT is uploaded separately; a huge text result is stored as JSON in Storage.
 */
export function packRelayResult(result: AgentLikeResult, uid: string, callId: string): PackedRelayResult {
  const image = result.image?.data
    ? { data: result.image.data, mimeType: result.image.mimeType || 'image/jpeg' }
    : null;
  const full = JSON.stringify(image ? { text: result.text, image } : { text: result.text });
  if (utf8Size(full) <= RELAY_INLINE_LIMIT) {
    return { resultJson: full, resultPath: null, imageBytes: null, imageMimeType: null, imagePath: null };
  }
  if (image) {
    const stub = JSON.stringify({ text: result.text.slice(0, RELAY_TEXT_MAX), imageStored: true, mimeType: image.mimeType });
    if (utf8Size(stub) <= RELAY_INLINE_LIMIT) {
      return {
        resultJson: stub,
        resultPath: null,
        imageBytes: decodeBase64(image.data),
        imageMimeType: image.mimeType,
        imagePath: relayImagePath(uid, callId),
      };
    }
  }
  return {
    resultJson: null,
    resultPath: relayResultPath(uid, callId),
    imageBytes: image ? decodeBase64(image.data) : null,
    imageMimeType: image?.mimeType ?? null,
    imagePath: image ? relayImagePath(uid, callId) : null,
  };
}

export function unpackRelayResult(
  call: Pick<RelayCall, 'resultJson' | 'resultPath' | 'imagePath' | 'imageMimeType'>,
  stored?: { resultJson?: string | null; imageBase64?: string | null },
): AgentLikeResult {
  const raw = stored?.resultJson ?? call.resultJson;
  if (!raw) throw new Error('The relay result was empty.');
  const parsed = JSON.parse(raw) as { text?: unknown; image?: { data?: unknown; mimeType?: unknown }; imageStored?: unknown; mimeType?: unknown };
  const text = typeof parsed.text === 'string' ? parsed.text : raw;
  const inline = parsed.image && typeof parsed.image.data === 'string' ? { data: parsed.image.data, mimeType: typeof parsed.image.mimeType === 'string' ? parsed.image.mimeType : 'image/jpeg' } : undefined;
  if (inline) return { text, image: inline };
  if (parsed.imageStored && stored?.imageBase64) {
    return { text, image: { data: stored.imageBase64, mimeType: call.imageMimeType || (typeof parsed.mimeType === 'string' ? parsed.mimeType : 'image/jpeg') } };
  }
  return { text };
}

export function parseArgsJson(argsJson: string): unknown {
  if (!argsJson) return {};
  return JSON.parse(argsJson);
}

export function stringifyArgs(args: unknown): string {
  const s = JSON.stringify(args ?? {});
  if (utf8Size(s) > RELAY_ARGS_LIMIT) throw new Error('Those tool arguments are too large for the cloud relay.');
  return s;
}

export function timeoutMessage(tool: string, timeoutMs: number): string {
  return `Landscape Logics did not finish ${tool} within ${Math.round(timeoutMs / 1000)} s. The app may still be busy (large renders and address lookups are slow) or its tab may be in the background. Call get_design to see what was applied before retrying, and ask the user to keep the Landscape Logics tab visible.`;
}

export function notConnectedRelayMessage(channelLabel: string): string {
  return `The Landscape Logics app is not connected to this ${channelLabel} connector through the cloud relay. Ask the user to: 1) Open https://app.landscapelogics.com and sign in. 2) In Assistants → Set Up AI Assistants…, pair this computer if asked, then turn ${channelLabel} on. The dot turns green when it is connected. Then try again.`;
}
