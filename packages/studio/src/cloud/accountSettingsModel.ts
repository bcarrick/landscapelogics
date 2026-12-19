// Pure parts of the account settings sync (accountSettings.ts): which settings follow the account, the stored
// document's shape and checks, and the size limits that keep it inside one Firestore document.
import type { Config } from '../app/store';
import type { Template } from '../app/templates';

/** Settings that follow the account. The theme has its own preference (studioPreferences.ts). */
export const SYNCED_CONFIG_KEYS = [
  'units',
  'gridSize',
  'autosaveMinutes',
  'quality',
  'showTips',
  'invertZoom',
  'walkSpeed',
  'presentationSpeed',
  'company',
  'designer',
  'logo',
  'features',
  'prices',
] as const satisfies readonly (keyof Config)[];

export type SyncedConfigKey = (typeof SYNCED_CONFIG_KEYS)[number];
export type SyncedConfig = Partial<Pick<Config, SyncedConfigKey>>;

export interface AccountSettings {
  schemaVersion: 1;
  /** Milliseconds; the newer copy wins. */
  modified: number;
  config: SyncedConfig;
  /** Saved templates, or null when they were too large to store with the account (each browser keeps its own). */
  templates: Template[] | null;
}

/** A Firestore document is at most 1 MiB; these keep the settings well under it. */
export const LOGO_LIMIT = 300_000;
export const TEMPLATES_LIMIT = 600_000;

export function pickSyncedConfig(config: Config): SyncedConfig {
  const out: SyncedConfig = {};
  for (const k of SYNCED_CONFIG_KEYS) {
    const v = config[k];
    if (v !== undefined) (out as Record<string, unknown>)[k] = v;
  }
  return out;
}

/** The settings as they would be stored, with a logo or template list that is too large left out. */
export function settingsForCloud(config: Config, templates: Template[], modified: number): AccountSettings {
  const synced = pickSyncedConfig(config);
  if ((synced.logo ?? '').length > LOGO_LIMIT) delete synced.logo;
  const fitsTemplates = JSON.stringify(templates).length <= TEMPLATES_LIMIT;
  return { schemaVersion: 1, modified, config: synced, templates: fitsTemplates ? templates : null };
}

/** A stable text for "have these settings changed since they were last saved or applied?". */
export function settingsFingerprint(config: Config, templates: Template[]): string {
  const s = settingsForCloud(config, templates, 0);
  return JSON.stringify([s.config, s.templates]);
}

/** Read a stored document; anything that isn't the expected shape is null. */
export function parseAccountSettings(data: unknown): AccountSettings | null {
  if (!data || typeof data !== 'object') return null;
  const d = data as Record<string, unknown>;
  if (d.schemaVersion !== 1 || typeof d.modified !== 'number' || !Number.isFinite(d.modified)) return null;
  if (!d.config || typeof d.config !== 'object' || Array.isArray(d.config)) return null;
  const config: SyncedConfig = {};
  const raw = d.config as Record<string, unknown>;
  for (const k of SYNCED_CONFIG_KEYS) if (raw[k] !== undefined) (config as Record<string, unknown>)[k] = raw[k];
  const templates = Array.isArray(d.templates) ? (d.templates as Template[]) : null;
  return { schemaVersion: 1, modified: d.modified, config, templates };
}

/** The config after applying the account's settings over this browser's. */
export function applySyncedConfig(config: Config, synced: SyncedConfig): Config {
  return { ...config, ...synced };
}
