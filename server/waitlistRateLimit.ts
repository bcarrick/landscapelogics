import { isIP } from "node:net";
import type { Request } from "express";

// A coarse ceiling: deployed visitors may share a trusted hosting proxy peer.
// Honeypot and unique-email constraints provide additional abuse protection.
export const WAITLIST_RATE_LIMIT = 300;
export const WAITLIST_RATE_WINDOW_MS = 15 * 60 * 1_000;
const MAX_IP_ENTRIES = 10_000;

/**
 * Only the transport peer is trusted. Never use arbitrary X-Forwarded-For,
 * X-Real-IP, or req.ip (which can depend on unsafe Express proxy settings).
 * Behind a proxy this deliberately shares its quota until a verified trusted
 * proxy configuration is implemented; do not fix that by trusting all headers.
 * IPs live in memory only, and are not persisted with launch-access requests.
 */
export function waitlistClientIp(req: Pick<Request, "socket">): string {
  const address = req.socket?.remoteAddress;
  if (!address || !isIP(address)) return "unknown";
  if (address.startsWith("::ffff:") && isIP(address.slice(7)) === 4) {
    return address.slice(7);
  }
  return address.toLowerCase();
}

/** Per-process fixed windows; restart resets limits, replicas do not share them. */
export function createWaitlistRateLimiter({
  maxRequests = WAITLIST_RATE_LIMIT,
  windowMs = WAITLIST_RATE_WINDOW_MS,
  maxEntries = MAX_IP_ENTRIES,
  now = Date.now,
}: {
  maxRequests?: number;
  windowMs?: number;
  maxEntries?: number;
  now?: () => number;
} = {}) {
  const entries = new Map<string, { count: number; expiresAt: number }>();
  let nextSweepAt = 0;

  return function allow(ip: string): boolean {
    const time = now();
    // Bounded work, at most once a minute, with no timer to keep CLI jobs alive.
    if (time >= nextSweepAt) {
      for (const [key, entry] of entries) {
        if (entry.expiresAt <= time) entries.delete(key);
      }
      nextSweepAt = time + Math.min(windowMs, 60_000);
    }

    let entry = entries.get(ip);
    if (entry && entry.expiresAt <= time) {
      entries.delete(ip);
      entry = undefined;
    }
    if (!entry) {
      // Do not evict active windows: rotating IPs must not reset other quotas.
      // At capacity, reject new keys until expired entries are swept.
      if (entries.size >= maxEntries) return false;
      entry = { count: 0, expiresAt: time + windowMs };
      entries.set(ip, entry);
    }
    if (entry.count >= maxRequests) return false;
    entry.count += 1;
    return true;
  };
}
