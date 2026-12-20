// Settings → AI Routing → Local endpoint: the designer's own OpenAI-compatible server (LiteLLM on a Mac Studio, say)
// and its API key. Kept only on the server, like the per-user Google Maps keys (userKeys.ts): one Secret Manager
// secret per person, user-ai-local-<16 hex of the SHA-256 of their lowercase email>, holding JSON
// { v: 1, baseUrl, apiKey }. The apps see the address, whether a key is set and its last four characters, never the
// key. The functions may not create secrets, so each person needs a slot first (scripts/provision-ai-local-slot.sh).
//
// The address must be https on a public host: no IP literals in private, loopback, link-local or metadata ranges, no
// localhost or *.internal names, and (checked at save and before every call) no DNS answer in those ranges. A home
// Mac Studio therefore needs a public HTTPS name, such as a Cloudflare or Tailscale Funnel tunnel.
import { createHash } from 'node:crypto';
import { isIP } from 'node:net';
import { HttpsError } from 'firebase-functions/v2/https';
import type { KeyStore } from './userKeys.js';

/** HttpsError details.code when the person has no Secret Manager slot for a local endpoint yet. */
export const AI_LOCAL_SLOT_MISSING = 'ai-local-slot-missing';
export const AI_LOCAL_SLOT_MISSING_MESSAGE =
  'Your account has no slot for a local AI endpoint yet. Ask the Landscape Logics owner to set one up for you.';

export const MAX_BASE_URL_CHARS = 500;
export const MAX_API_KEY_CHARS = 4_096;

export interface LocalConfig {
  baseUrl: string;
  /** Empty when the endpoint takes no key. */
  apiKey: string;
}

export interface LocalConfigStatus {
  configured: boolean;
  baseUrl: string | null;
  /** Whether an API key is stored with the address. */
  keySet: boolean;
  last4: string | null;
}

export function aiLocalSecretId(email: string): string {
  return 'user-ai-local-' + createHash('sha256').update(email.trim().toLowerCase()).digest('hex').slice(0, 16);
}

const bad = (why: string) => new HttpsError('invalid-argument', why);

/** Host names that only mean something inside a network or a cloud. */
function blockedHostName(host: string): boolean {
  const h = host.toLowerCase().replace(/\.$/, '');
  return (
    h === 'localhost' ||
    h.endsWith('.localhost') ||
    h.endsWith('.local') ||
    h.endsWith('.internal') ||
    h.endsWith('.localdomain') ||
    h.endsWith('.home.arpa') ||
    h === 'metadata' ||
    h === 'metadata.google.internal' ||
    !h.includes('.')
  );
}

function ipv4Parts(ip: string): number[] | null {
  const m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(ip);
  if (!m) return null;
  const parts = m.slice(1).map(Number);
  return parts.every((n) => n <= 255) ? parts : null;
}

function blockedIPv4(ip: string): boolean {
  const p = ipv4Parts(ip);
  if (!p) return true;
  const [a, b] = p;
  return (
    a === 0 || // this network
    a === 10 ||
    a === 127 ||
    (a === 100 && b >= 64 && b <= 127) || // carrier-grade NAT (Tailscale's own addresses)
    (a === 169 && b === 254) || // link-local, cloud metadata (169.254.169.254)
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && b === 168) ||
    (a === 192 && b === 0 && (p[2] === 0 || p[2] === 2)) ||
    (a === 198 && (b === 18 || b === 19)) ||
    (a === 198 && b === 51 && p[2] === 100) ||
    (a === 203 && b === 0 && p[2] === 113) ||
    a >= 224 // multicast, reserved, broadcast
  );
}

/** Expands an IPv6 address to its eight 16-bit groups, or null. */
function ipv6Groups(ip: string): number[] | null {
  let s = ip.toLowerCase().replace(/^\[|\]$/g, '').split('%')[0];
  const v4 = /(\d{1,3}(?:\.\d{1,3}){3})$/.exec(s);
  if (v4) {
    const p = ipv4Parts(v4[1]);
    if (!p) return null;
    s = s.slice(0, -v4[1].length) + ((p[0] << 8) | p[1]).toString(16) + ':' + ((p[2] << 8) | p[3]).toString(16);
  }
  const halves = s.split('::');
  if (halves.length > 2) return null;
  const split = (part: string) => (part ? part.split(':') : []);
  const head = split(halves[0]);
  const rest = halves.length === 2 ? split(halves[1]) : [];
  if ([...head, ...rest].some((g) => !/^[0-9a-f]{1,4}$/.test(g))) return null;
  const nums = (a: string[]) => a.map((g) => parseInt(g, 16));
  if (halves.length === 1) return head.length === 8 ? nums(head) : null;
  const fill = 8 - head.length - rest.length;
  if (fill < 1) return null;
  return [...nums(head), ...new Array<number>(fill).fill(0), ...nums(rest)];
}

function blockedIPv6(ip: string): boolean {
  const g = ipv6Groups(ip);
  if (!g || g.length !== 8) return true;
  if (g.every((n) => n === 0)) return true; // ::
  if (g.slice(0, 7).every((n) => n === 0) && g[7] === 1) return true; // ::1
  // IPv4-mapped (::ffff:a.b.c.d) and IPv4-compatible (::a.b.c.d): judge the IPv4 address.
  if (g.slice(0, 5).every((n) => n === 0) && (g[5] === 0xffff || g[5] === 0)) {
    return blockedIPv4(`${g[6] >> 8}.${g[6] & 255}.${g[7] >> 8}.${g[7] & 255}`);
  }
  if (g[0] === 0x64 && g[1] === 0xff9b) return true; // NAT64
  if ((g[0] & 0xfe00) === 0xfc00) return true; // unique local fc00::/7
  if ((g[0] & 0xffc0) === 0xfe80) return true; // link-local fe80::/10
  if ((g[0] & 0xff00) === 0xff00) return true; // multicast
  if (g[0] === 0x2001 && g[1] === 0x0db8) return true; // documentation
  if (g[0] === 0xfd00 && g[1] === 0x0ec2) return true; // AWS metadata (inside fc00::/7 anyway)
  return false;
}

/** True for an address the functions must never call: private, loopback, link-local, metadata or reserved. */
export function blockedAddress(ip: string): boolean {
  const kind = isIP(ip.replace(/^\[|\]$/g, ''));
  if (kind === 4) return blockedIPv4(ip);
  if (kind === 6) return blockedIPv6(ip);
  return true;
}

/**
 * Checks and tidies a base URL the designer typed: https only, a public host, no user name or password, no query or
 * fragment, and no trailing slash (so `${baseUrl}/chat/completions` is always right). Throws invalid-argument.
 */
export function normalizeBaseUrl(input: unknown): string {
  const raw = typeof input === 'string' ? input.trim() : '';
  if (!raw) throw bad('Enter the address of your AI endpoint, like https://llm.example.com/v1.');
  if (raw.length > MAX_BASE_URL_CHARS) throw bad('That address is too long.');
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    throw bad('That doesn’t look like a web address. Use one like https://llm.example.com/v1.');
  }
  if (url.protocol !== 'https:') throw bad('The address must start with https://. A home server needs a public HTTPS address, such as a tunnel.');
  if (url.username || url.password) throw bad('Put the API key in its own box, not in the address.');
  if (url.search || url.hash) throw bad('Leave out anything after ? or # in the address.');
  const host = url.hostname.replace(/^\[|\]$/g, '');
  if (!host) throw bad('That address has no host name.');
  if (isIP(host)) {
    if (blockedAddress(host)) throw bad('That address is on a private or reserved network, which Landscape Logics can’t reach. Use a public HTTPS address, such as a tunnel.');
  } else if (blockedHostName(host)) {
    throw bad('That host name only works inside your own network. Use a public HTTPS address, such as a tunnel.');
  }
  const path = url.pathname.replace(/\/+$/, '');
  return `https://${url.host}${path}`;
}

/** Looks up a host's addresses (dns.promises.lookup with all: true in production). */
export type Resolver = (host: string) => Promise<string[]>;

/**
 * Throws when the base URL's host resolves to an address the functions must not call, or doesn't resolve at all.
 * Run before every call, so a name that later points at a private address is refused too.
 */
export async function assertPublicHost(baseUrl: string, resolve: Resolver): Promise<void> {
  const host = new URL(baseUrl).hostname.replace(/^\[|\]$/g, '');
  if (isIP(host)) {
    if (blockedAddress(host)) throw bad('That address is on a private or reserved network.');
    return;
  }
  let addresses: string[];
  try {
    addresses = await resolve(host);
  } catch {
    throw new HttpsError('failed-precondition', `Couldn’t find ${host}. Check the address, and that the server or tunnel is running.`);
  }
  if (!addresses.length) throw new HttpsError('failed-precondition', `Couldn’t find ${host}.`);
  if (addresses.some(blockedAddress)) {
    throw bad(`${host} points to a private or reserved network address, which Landscape Logics can’t reach. Use a public HTTPS address, such as a tunnel.`);
  }
}

export function normalizeApiKey(input: unknown): string {
  if (typeof input !== 'string') throw bad('The API key must be text.');
  const key = input.trim().replace(/^Bearer\s+/i, '');
  if (key.length > MAX_API_KEY_CHARS) throw bad('That API key is too long.');
  if (key && !/^[\x21-\x7e]+$/.test(key)) throw bad('The API key can’t contain spaces or unusual characters.');
  return key;
}

function parseStored(raw: string | null): LocalConfig | null {
  if (!raw || !raw.trim()) return null;
  try {
    const d = JSON.parse(raw) as { baseUrl?: unknown; apiKey?: unknown };
    if (typeof d.baseUrl !== 'string' || !d.baseUrl) return null;
    return { baseUrl: d.baseUrl, apiKey: typeof d.apiKey === 'string' ? d.apiKey : '' };
  } catch {
    return null;
  }
}

export function statusOf(config: LocalConfig | null): LocalConfigStatus {
  if (!config) return { configured: false, baseUrl: null, keySet: false, last4: null };
  return { configured: true, baseUrl: config.baseUrl, keySet: !!config.apiKey, last4: config.apiKey ? config.apiKey.slice(-4) : null };
}

interface Cached {
  config: LocalConfig | null;
  at: number;
}

/**
 * Reads, sets and clears each person's local endpoint, with a short per-instance cache (a minute for a found
 * endpoint, 15 seconds for none), so a change made in Settings reaches every function within a minute.
 */
export class AiLocalConfigs {
  private cache = new Map<string, Cached>();
  private ttlMs: number;
  private missingTtlMs: number;
  private now: () => number;

  constructor(
    private store: KeyStore,
    opts: { ttlMs?: number; missingTtlMs?: number; now?: () => number } = {},
  ) {
    this.ttlMs = opts.ttlMs ?? 60_000;
    this.missingTtlMs = opts.missingTtlMs ?? 15_000;
    this.now = opts.now ?? Date.now;
  }

  async get(email: string): Promise<LocalConfig | null> {
    const id = aiLocalSecretId(email);
    const hit = this.cache.get(id);
    const now = this.now();
    if (hit && now - hit.at < (hit.config ? this.ttlMs : this.missingTtlMs)) return hit.config;
    const config = parseStored(await this.store.read(id));
    this.cache.set(id, { config, at: now });
    return config;
  }

  async status(email: string): Promise<LocalConfigStatus> {
    return statusOf(await this.get(email));
  }

  /**
   * Saves the address and, when apiKey is given, the key ('' removes it). With apiKey left out the stored key is
   * kept, so the address can be changed without typing the key again.
   */
  async set(email: string, input: { baseUrl: unknown; apiKey?: unknown }): Promise<LocalConfigStatus> {
    const baseUrl = normalizeBaseUrl(input.baseUrl);
    const apiKey = input.apiKey === undefined ? ((await this.get(email))?.apiKey ?? '') : normalizeApiKey(input.apiKey);
    const config = { baseUrl, apiKey };
    const id = aiLocalSecretId(email);
    await this.store.write(id, JSON.stringify({ v: 1, ...config }));
    this.cache.set(id, { config, at: this.now() });
    return statusOf(config);
  }

  async clear(email: string): Promise<LocalConfigStatus> {
    const id = aiLocalSecretId(email);
    await this.store.clear(id);
    this.cache.set(id, { config: null, at: this.now() });
    return statusOf(null);
  }
}
