// Feature groups people can switch on or off in Settings → Features, so Studio only shows what they use.
// Off hides a group's buttons, drawers, tabs and shortcuts. It never changes or removes project data.
// Kept free of the store so it can be tested on its own; the React hook and setter live in featureState.ts.

export type FeatureId =
  | 'propertyCapture'
  | 'presentation'
  | 'estimates'
  | 'construction'
  | 'analysis'
  | 'camera'
  | 'assistants'
  | 'precision'
  | 'fieldVisits';

export interface FeatureDef {
  id: FeatureId;
  label: string;
  description: string;
  /** On for new users. The core selling flow, the AI assistants and the precision drawing aids are on; specialist tools start off to keep the screen calm. */
  default: boolean;
}

export const FEATURES: FeatureDef[] = [
  {
    id: 'propertyCapture',
    label: 'Property capture',
    description: 'Start a design from an address with aerial imagery, the house outline and terrain.',
    default: true,
  },
  {
    id: 'presentation',
    label: 'Presentation',
    description: 'The Present drawer for renders and video, the full-screen client walkthrough and the media viewer.',
    default: true,
  },
  {
    id: 'estimates',
    label: 'Estimates & proposals',
    description: 'The live budget gauge, the Data drawer with quantities and costs, the proposal PDF and the client pipeline.',
    default: true,
  },
  {
    id: 'construction',
    label: 'Construction plans',
    description: 'The Plans drawer: markup layers, sheet layout and PDF or DXF export.',
    default: false,
  },
  {
    id: 'analysis',
    label: 'Site analysis',
    description: 'The Analysis tab and the setbacks, drainage, sun map and slope map overlays.',
    default: false,
  },
  {
    id: 'camera',
    label: 'Advanced camera',
    description: 'Walk and fly modes, eye-level and hero views, quick lighting presets and fast edit mode.',
    default: false,
  },
  {
    id: 'assistants',
    label: 'AI assistants',
    description: 'The Assistants menu: Design with AI (Gemini), AI proposal options and connecting Claude or ChatGPT.',
    default: true,
  },
  {
    id: 'precision',
    label: 'Precision drawing aids',
    description: 'Snap toggles in the status bar, the 2D layers popover and cycling through overlapping objects.',
    default: true,
  },
  {
    id: 'fieldVisits',
    label: 'Field visits',
    description: 'The field visit inbox and links to the Landscape Logics Field app, where this edition has them.',
    default: false,
  },
];

export type FeatureFlags = Partial<Record<FeatureId, boolean>>;

/** Whether a feature is on: the person's own choice, else the edition's default, else the built-in default. */
export function featureOn(flags: FeatureFlags | undefined, id: FeatureId, defaults?: FeatureFlags): boolean {
  const v = flags?.[id];
  if (typeof v === 'boolean') return v;
  const d = defaults?.[id];
  if (typeof d === 'boolean') return d;
  return FEATURES.find((f) => f.id === id)?.default ?? true;
}

/** Every feature switched on, for "Show everything". */
export function allFeaturesOn(): FeatureFlags {
  return Object.fromEntries(FEATURES.map((f) => [f.id, true])) as FeatureFlags;
}

/** What the lean defaults come to (with any edition defaults on top). */
export function defaultFeatures(defaults?: FeatureFlags): FeatureFlags {
  return Object.fromEntries(FEATURES.map((f) => [f.id, featureOn(undefined, f.id, defaults)])) as FeatureFlags;
}

/**
 * The defaults before AI assistants came on (Dec 2026). Field visits is left out: its default depends on the edition.
 * Since that change the Defaults button clears the saved choices instead, so later default changes (precision drawing
 * aids came on, Dec 2026) need no snapshot of their own: an empty or partial saved set already follows them.
 */
const DEFAULTS_BEFORE_ASSISTANTS: FeatureFlags = {
  propertyCapture: true,
  presentation: true,
  estimates: true,
  construction: false,
  analysis: false,
  camera: false,
  assistants: false,
  precision: false,
};

/**
 * Saved choices, upgraded on load. The old Defaults button saved every feature's value, so someone who pressed it
 * would be stuck on the old defaults for good. A full set that matches the old defaults exactly is that button, not
 * a choice, so it is cleared and the current defaults apply. Anything else the person set is kept as it is.
 */
export function upgradeSavedFeatures(flags: FeatureFlags | undefined): FeatureFlags | undefined {
  if (!flags) return flags;
  const pressedOldDefaults = FEATURES.every(
    (f) => typeof flags[f.id] === 'boolean' && (f.id === 'fieldVisits' || flags[f.id] === DEFAULTS_BEFORE_ASSISTANTS[f.id]),
  );
  return pressedOldDefaults ? {} : flags;
}
