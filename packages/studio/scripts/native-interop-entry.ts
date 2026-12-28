// What Landscape Logics for Mac runs of this app's code, through JavaScriptCore: converting projects between the
// app's own shape (as stored in the cloud) and the shared .landscapelogics file shape, and summarizing a project for its
// cloud record. Bundled by scripts/export-native-interop.mjs.
import { fromSharedFile as fromSharedShape } from '../src/app/interop';
import { migrate } from '../src/app/projectFile';
export { toSharedFile } from '../src/app/interop';

/** A shared file in this app's shape, as this app opens one: converted, then migrated (missing fields get their
 * defaults, as for Landscape Logics Field's slimmer designs). Unlike opening a file here, the project keeps its id. */
export function fromSharedFile(raw: Parameters<typeof fromSharedShape>[0]) {
  return migrate(fromSharedShape(raw));
}
export { metaFromProject } from '../src/app/projectMeta';

import type { Project } from '../src/model/types';
import { SiteModel } from '../src/model/site';
import { computeEstimate } from '../src/data/smartData';

/** This app's estimate lines for a project, so the Mac's tests can check its own estimate gives the same prices. */
export function estimateLines(project: Project) {
  return computeEstimate(project, new SiteModel(project));
}

// The in-app AI designer's rules, schemas and prompts (src/ai/designPrompts.ts), so the Mac sends Gemini exactly
// what this app sends. The catalog digest gets this app's catalogs here, the same ones the Mac bundles.
import { PLANTS } from '../src/plants/catalog';
import { MATERIALS } from '../src/materials/catalog';
import { ITEMS } from '../src/items/catalog';
import { catalogDigest as catalogDigestFor } from '../src/ai/designPrompts';
export {
  DEFAULT_MODEL,
  FALLBACK_MODELS,
  BUILD_MODEL,
  DESIGN_RULES,
  PLAN_SCHEMA,
  BATCH_SCHEMA,
  EDIT_TOOLS,
  REVIEW_PASSES,
  isRateLimit,
  isBillingError,
  isTimeout,
  isUnavailable,
  isDailyQuota,
  retrySeconds,
  explainAiError,
  priceList,
  planPromptText,
  budgetNote,
  buildPromptText,
  budgetCheck,
  isOverBudget,
  reviewPromptText,
  editInstructions,
  optionInstructions,
  planRetryText,
} from '../src/ai/designPrompts';
import { normalizePlan, parseModelJson, type PlanStyle, type Tier } from '../src/ai/designPrompts';

/** normalizePlan on a model reply, as JSON text ({ plan, missing }), or '' when the reply isn't JSON. */
export function normalizePlanJson(text: string, tiers: Tier[], style: PlanStyle, perTier?: number): string {
  try {
    return JSON.stringify(normalizePlan(parseModelJson(text), tiers, style, perTier ?? 1));
  } catch {
    return '';
  }
}

// Idea cards for AI proposal options (src/ai/ideas.ts): the instant starters, the fresh-ideas request and the
// one-option redraft, so the Mac's options form offers the same ideas the web app does.
export { IDEAS_SCHEMA, VIBES, hasVibe, toggleVibe, ideasPromptText, remixPromptText } from '../src/ai/ideas';
export { siteLayoutText } from '../src/ai/designPrompts';
import { normalizeIdeas, starterIdeas } from '../src/ai/ideas';

/** starterIdeas as JSON text (an array of ideas). */
export function starterIdeasJson(designText: string, customerInput: string, max?: number): string {
  return JSON.stringify(starterIdeas(designText, customerInput, max));
}

/** normalizeIdeas on a model reply, as JSON text (an array of ideas), or '' when the reply isn't JSON. */
export function normalizeIdeasJson(text: string, avoid: string[]): string {
  try {
    return JSON.stringify(normalizeIdeas(parseModelJson(text), avoid ?? []));
  } catch {
    return '';
  }
}

export function catalogDigest(zone?: number | null) {
  return catalogDigestFor({ plants: PLANTS, materials: MATERIALS, items: ITEMS }, zone);
}

// Property Capture's text (src/gis/captureReport.ts): context.md, the companion AI prompt and the images to
// attach, made from a capture's PropertyReport (its metadata.json), so a Mac capture reads exactly like Studio's.
export {
  renderContextMarkdown as captureContextMarkdown,
  capturePrompt as capturePrompt,
  startImages as captureStartImages,
} from '../src/gis/captureReport';

// Homeowner proposal links (src/share/shareModel.ts), so a link published from the Mac carries exactly what the web
// app's would: the same trimmed design, the same side-by-side highlights and the same activity-log wording.
import { compareHighlights as compareShareHighlights, feedbackActivityText, trimProjectForShare, type FeedbackEntry } from '../src/share/shareModel';
import type { EstimateLine } from '../src/data/types';
export { trimProjectForShare };
export function shareHighlights(perOption: EstimateLine[][], max?: number) {
  return compareShareHighlights(perOption, max);
}
/** The activity-log line for a homeowner's feedback; `labels` maps option ids to the names the link shows. */
export function shareFeedbackText(f: FeedbackEntry, labels: Record<string, string>) {
  return feedbackActivityText(f, (id) => labels[id] ?? 'an option');
}
