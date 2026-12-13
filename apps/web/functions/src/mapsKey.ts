export type MapsKeyPurpose = 'capture' | 'browser';

/** Parse the callable payload while preserving the original capture-only behavior for older clients. */
export function parseMapsKeyPurpose(data: unknown): MapsKeyPurpose | null {
  if (data === null || typeof data !== 'object' || Array.isArray(data)) return null;
  const record = data as Record<string, unknown>;
  if (Object.keys(record).some((key) => key !== 'purpose')) return null;
  if (record.purpose === undefined || record.purpose === 'capture') return 'capture';
  if (record.purpose === 'browser') return 'browser';
  return null;
}
