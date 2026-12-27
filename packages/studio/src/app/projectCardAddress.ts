/** Address line for a Home project card: shown when the project has an address that is not already the name. */
export function projectCardAddress(name: string | undefined, address: string | undefined): string | null {
  const addr = address?.trim() ?? '';
  if (!addr) return null;
  const title = (name ?? '').trim();
  if (title && title.localeCompare(addr, undefined, { sensitivity: 'accent' }) === 0) return null;
  return addr;
}

/** Default name when New project is submitted with an empty name field. */
export const DEFAULT_NEW_PROJECT_NAME = 'New Backyard';

export function resolvedNewProjectName(name: string, fallback = DEFAULT_NEW_PROJECT_NAME): string {
  return name.trim() || fallback;
}
