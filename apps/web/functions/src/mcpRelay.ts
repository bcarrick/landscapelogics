// Pairing keys for the MCP cloud relay. Same pattern as website-lead intake keys: the token is shown once,
// only its SHA-256 is stored (mcpRelayKeys/{hash}, closed to every client), and the local connector presents
// the token to mcpRelaySignIn to receive a short-lived custom Firebase token scoped to that account's relay.
import { createHash, randomBytes } from 'node:crypto';

export const RELAY_TOKEN_PREFIX = 'llr_';
export const RELAY_TOKEN_PATTERN = /^llr_[A-Za-z0-9_-]{43}$/;

export function generateRelayToken(): string {
  return RELAY_TOKEN_PREFIX + randomBytes(32).toString('base64url');
}

export function hashRelayToken(token: string): string {
  return createHash('sha256').update(token, 'utf8').digest('hex');
}

/** The token from an `Authorization: Bearer llr_…` header, or null. */
export function bearerRelayToken(header: unknown): string | null {
  if (typeof header !== 'string') return null;
  const m = /^Bearer\s+(\S+)$/i.exec(header.trim());
  return m && RELAY_TOKEN_PATTERN.test(m[1]) ? m[1] : null;
}

/** Custom-token uid for a pairing. Distinct from the person's uid so relay credentials cannot read projects. */
export function relayAuthUid(pairingHash: string): string {
  return `relay_${pairingHash.slice(0, 24)}`;
}

export function pairingIdFromHash(pairingHash: string): string {
  return pairingHash.slice(0, 24);
}
