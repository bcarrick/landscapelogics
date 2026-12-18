// The shared test property for the AI features (and any other test that needs a realistic yard).
//
// Two states of the app's own Sample Backyard (demo.ts):
//   - buildSampleBackyard(): the finished sample as Home → Sample Backyard opens it.
//   - buildSampleBackyardBefore(): the same lot and house before the new landscaping, the "before" a designer
//     would have after Property Capture: house, driveway, front walk, a small plain patio, the existing deck,
//     the back fence, the mature trees (marked estimatedExisting) and the foundation boxwoods. Everything the AI
//     proposal options would add (pergola, kitchen, fire pit, beds, lighting, furniture) is taken out.
// SAMPLE_REQUESTS holds customer inputs of different kinds to run the AI dialog with.
//
// Import from '@landscapelogics/studio/demo/sampleProperty' (or the relative path in packages/studio tests).
import type { AnyObject, HardscapeObj, Project } from '../model/types';
import { defaultProjectCrm } from '../crm/types';
import { m } from '../model/defaults';
import { rectPath } from '../geom/path';
import { buildDemoProject } from './demo';

export { SAMPLE_CLIENT } from './demo';

/** The app's Sample Backyard, fully landscaped. */
export function buildSampleBackyard(): Project {
  return buildDemoProject();
}

/** Trees that stand before any new work; kept and marked as existing conditions. */
const EXISTING_TREES = ['red-maple', 'river-birch', 'japanese-maple', 'colorado-blue-spruce', 'eastern-redbud'];
/** Existing shrubs kept in the before (the foundation hedge along the front of the house). */
const EXISTING_SHRUBS = ['boxwood-green-velvet'];

/** The default customer input and budget the before carries, so the AI dialog opens prefilled. */
export const SAMPLE_REQUIREMENTS =
  'Young family with two kids (7 and 9) and a dog. They want somewhere to eat outside with friends, a place for the kids to play on grass, and privacy from the neighbors on the east side. Low maintenance planting, nothing thorny near the lawn. They like a warm, natural look (flagstone, cedar) more than modern. Evening use matters: some lighting. Keep the big maple and the birch.';
export const SAMPLE_BUDGET_RANGE = '$25,000 - $40,000';
export const SAMPLE_BUDGET_TARGET = 35_000;

/** The sample's lot and house before the new landscaping, with the client's requirements and budget filled in. */
export function buildSampleBackyardBefore(): Project {
  const p = buildDemoProject();
  p.name = 'Sample Backyard (before)';
  p.info = { ...p.info, notes: 'Sample property before the new landscaping: the shared test design for the AI proposal options.' };
  const kept: AnyObject[] = [];
  for (const o of p.objects) {
    if (o.type === 'propertyLine' || o.type === 'house' || o.type === 'deck') kept.push(o);
    else if (o.type === 'hardscape') {
      const h = o as HardscapeObj;
      if (h.kind === 'driveway') kept.push(h);
      // The front walk (its first point is at the front door); the stepping path to the fire pit goes.
      else if (h.kind === 'walkway' && h.points[0]?.y === 13) kept.push(h);
      else if (h.kind === 'patio' && h.coping.enabled) {
        // The back patio, as a smaller plain concrete pad with no coping.
        h.points = rectPath(-6, 1, -0.4, 5);
        h.surface = m('concrete-broom');
        h.coping.enabled = false;
        kept.push(h);
      }
    } else if (o.type === 'wall' && o.kind === 'fence') kept.push(o);
    else if (o.type === 'plant') {
      if (EXISTING_TREES.includes(o.species)) {
        o.estimatedExisting = true;
        kept.push(o);
      } else if (EXISTING_SHRUBS.includes(o.species)) kept.push(o);
    }
  }
  p.objects = kept;
  p.crm = { ...defaultProjectCrm(p.id), requirements: SAMPLE_REQUIREMENTS, budgetRange: SAMPLE_BUDGET_RANGE, budgetTarget: SAMPLE_BUDGET_TARGET };
  return p;
}

/** Customer inputs of different kinds, to run the AI proposal options and edit tools with. */
export const SAMPLE_REQUESTS = {
  /** The before's own requirements: a family yard with a clear budget. */
  family: SAMPLE_REQUIREMENTS,
  /** Short and vague, as a quick call note often is. */
  vague: 'Wants the backyard to look nicer. Not sure what. Reasonable budget.',
  /** Specific must-haves that every option should keep. */
  mustHaves: 'Must have: a gas fire pit with seating for 6, and a vegetable garden (raised beds) in full sun. Hates ornamental grasses. Two large dogs, so no fragile plants along the fence.',
  /** Low budget, low maintenance. */
  lowBudget: 'Retired couple, about $8,000 total. Want less lawn to mow, a small sitting area by the back door, and native plants for pollinators.',
  /** A request the property can't fully hold, to see that the options say so instead of building it off the lot. */
  tooBig: 'Wants an in-ground pool, a pool house, an outdoor kitchen, a sport court and a putting green.',
  /** An edit request for the Edit this design mode. */
  edit: 'Make the back patio 4 ft deeper toward the yard, switch it to flagstone, and add a round fire pit with four chairs south of it.',
} as const;
