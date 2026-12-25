// The server-owned homeowner decision saved on a shared proposal. The public client submits this shape to the
// submitShareDecision callable; feedback history stays separate.

export interface ShareDecisionRequest {
  shareId: string;
  requestId: string;
  kind: 'favorite' | 'approve';
  optionId: string;
  name: string;
  text: string;
}

export interface ShareDecision {
  kind: 'favorite' | 'approve';
  optionId: string;
  updatedAt: number;
}

const ID = /^[A-Za-z0-9]{20,64}$/;
const allowed = new Set(['shareId', 'requestId', 'kind', 'optionId', 'name', 'text']);

export function parseShareDecision(data: unknown): ShareDecisionRequest | null {
  if (!data || typeof data !== 'object' || Array.isArray(data)) return null;
  const record = data as Record<string, unknown>;
  if (Object.keys(record).some((key) => !allowed.has(key))) return null;
  const strings = (key: string) => typeof record[key] === 'string' ? (record[key] as string) : '';
  const shareId = strings('shareId');
  const requestId = strings('requestId');
  const kind = strings('kind');
  const optionId = strings('optionId');
  const rawName = strings('name');
  const rawText = strings('text');
  const name = rawName.trim();
  const text = rawText.trim();
  if (!ID.test(shareId) || !ID.test(requestId) || (kind !== 'favorite' && kind !== 'approve')) return null;
  if (!/^[A-Za-z0-9._-]{1,200}$/.test(optionId) || rawName.length > 80 || rawText.length > 2000) return null;
  if (kind === 'approve' && !name) return null;
  return { shareId, requestId, kind, optionId, name, text };
}

/** Approval is terminal. Favorites can be changed until an approval exists. */
export function canApplyDecision(current: ShareDecision | null | undefined, next: ShareDecision['kind']): boolean {
  return current?.kind !== 'approve' && (next === 'favorite' || next === 'approve');
}
