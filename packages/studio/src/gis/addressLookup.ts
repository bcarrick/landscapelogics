const geocoder = 'https://nysgeohub.ny.gov/arcgis/rest/services/Geocoder/NYS_Geocoder/GeocodeServer';
const bias = '-77.61,43.15'; // Rochester, NY
const propertyTypes = new Set(['PointAddress', 'Subaddress', 'StreetAddress', 'StreetInt']);

export interface AddressSuggestion { label: string; key: string }
export interface AddressLocation { label: string; point: [number, number] }

const streetSuffixes: Record<string, string> = {
  avenue: 'ave', boulevard: 'blvd', circle: 'cir', court: 'ct', drive: 'dr',
  highway: 'hwy', lane: 'ln', parkway: 'pkwy', place: 'pl', road: 'rd',
  street: 'st', terrace: 'ter', trail: 'trl',
};

export function addressKey(text: string): string {
  return text.normalize('NFKD').replace(/\p{M}/gu, '').toLowerCase()
    .split(/[^\p{L}\p{N}]+/u).filter(Boolean)
    .map((word) => Object.hasOwn(streetSuffixes, word) ? streetSuffixes[word] : word)
    .join(' ');
}

const COUNTRY_TAIL = /\b(?:united states(?: of america)?|usa|u s a|us)\b/g;
const ZIP_TAIL = /\b\d{5}(?: \d{4})?\b/g;

/**
 * Address key used to find a capture from another project at the same property: street suffixes
 * collapsed, ZIP codes and country names dropped, so "12 Main Street, Webster, NY 14580" matches
 * "12 Main St, Webster, NY".
 */
export function canonicalAddressKey(text: string): string {
  return addressKey(text).replace(ZIP_TAIL, ' ').replace(COUNTRY_TAIL, ' ').replace(/\s+/g, ' ').trim();
}

/** Every key a capture or project address may have been stored under. */
export function addressLookupKeys(text: string): string[] {
  const keys = new Set<string>();
  const raw = addressKey(text);
  const canon = canonicalAddressKey(text);
  if (raw) keys.add(raw);
  if (canon) keys.add(canon);
  return [...keys];
}

/** True when two address strings name the same property, ignoring ZIP, country and suffix spelling. */
export function addressesMatch(a: string, b: string): boolean {
  const ka = canonicalAddressKey(a);
  const kb = canonicalAddressKey(b);
  if (!ka || !kb) return false;
  return ka === kb || ka.startsWith(`${kb} `) || kb.startsWith(`${ka} `);
}

export function matchesAddress(text: string, query: string): boolean {
  const wanted = addressKey(query);
  if (wanted.length < 2) return false;
  const words = [...addressKey(text).split(' '), ...text.toLowerCase().split(/[^\p{L}\p{N}]+/u)];
  return wanted.split(' ').every((token, i, tokens) =>
    words.some((word) => i === tokens.length - 1 ? word.startsWith(token) : word === token));
}

export function canSuggestAddresses(text: string): boolean {
  return text.trim().length >= 5 && /\p{L}/u.test(text);
}

export function addressCoordinates(text: string): AddressLocation | undefined {
  const match = text.match(/^([+-]?(?:\d+(?:\.\d*)?|\.\d+))(?:\s*,\s*|\s+)([+-]?(?:\d+(?:\.\d*)?|\.\d+))$/);
  if (!match) return;
  const lat = Number(match[1]);
  const lon = Number(match[2]);
  if (Math.abs(lat) >= 85 || Math.abs(lon) > 180) {
    throw new Error('Enter a latitude between −85 and 85 and a longitude between −180 and 180.');
  }
  return { label: text, point: [lon, lat] };
}

async function lookupNys<T>(operation: string, values: Record<string, string>, signal?: AbortSignal): Promise<T> {
  const query = new URLSearchParams({ location: bias, category: 'Address', f: 'json', ...values });
  const timeout = AbortSignal.timeout(10_000);
  const response = await fetch(geocoder + '/' + operation + '?' + query, {
    signal: signal ? AbortSignal.any([signal, timeout]) : timeout,
  });
  if (!response.ok) throw new Error('The New York address service is unavailable.');
  const body: T & { error?: unknown } = await response.json();
  if (body.error) throw new Error('The New York address service is unavailable.');
  return body;
}

export async function suggestNysAddresses(text: string, signal?: AbortSignal): Promise<AddressSuggestion[]> {
  const body = await lookupNys<{ suggestions: { text: string; magicKey: string; isCollection: boolean }[] }>(
    'suggest', { text, maxSuggestions: '5', returnCollections: 'false' }, signal);
  const seen = new Set<string>();
  return body.suggestions.flatMap((item) => {
    if (item.isCollection || !item.text || !item.magicKey || seen.has(item.text)) return [];
    seen.add(item.text);
    return [{ label: item.text, key: item.magicKey }];
  });
}

export async function findNysAddresses(text: string, key?: string, signal?: AbortSignal): Promise<AddressLocation[]> {
  const values: Record<string, string> = {
    SingleLine: text, outSR: '4326', outFields: 'Addr_type', matchOutOfRange: 'false',
    maxLocations: key ? '1' : '6',
  };
  if (key) values.magicKey = key;
  const body = await lookupNys<{
    candidates: { address: string; score: number; location?: { x: number; y: number }; attributes?: { Addr_type: string } }[];
  }>('findAddressCandidates', values, signal);
  const seen = new Set<string>();
  return body.candidates.flatMap(({ address, score, location, attributes }) => {
    if (!address || !(score >= 80) || !propertyTypes.has(attributes?.Addr_type ?? '') || !location) return [];
    const { x, y } = location;
    if (!Number.isFinite(x) || !Number.isFinite(y) || Math.abs(x) > 180 || Math.abs(y) >= 85) return [];
    const id = address + '|' + x + ',' + y;
    if (seen.has(id)) return [];
    seen.add(id);
    return [{ label: address, point: [x, y] }];
  });
}
