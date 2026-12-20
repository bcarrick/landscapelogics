// Project document model. Everything the app shows (2D plan, 3D scene, quantities, construction
// pages) is derived from this plain-JSON structure.
//
// Coordinate conventions
//   Plan space: x = east (right on screen), y = north (up on screen), meters.
//   3D space:   X = plan x, Y = elevation (up), Z = -plan y.
//   Rotation:   radians, counter-clockwise in plan view == rotation.y in three.js.
//   Shapes:     arrays of PathPoint. `b` is the DXF-style bulge of the segment that starts at that
//               point (tan(sweep/4); 0 = straight line, positive = arc bulging to the right of travel
//               for CCW… see geom/path.ts for the exact math).

import type { ProjectCrm } from '../crm/types';

export interface Vec2 {
  x: number;
  y: number;
}
export interface Vec3 {
  x: number;
  y: number;
  z: number;
}
export interface PathPoint {
  x: number;
  y: number;
  /** bulge of the segment from this point to the next one */
  b?: number;
}

export type Units = 'imperial' | 'metric';

/** Reference to a library or custom material with per-use adjustments. */
export interface MatRef {
  id: string;
  /** multiply color, hex */
  tint?: string;
  /** texture rotation in degrees */
  rot?: number;
  /** texture scale multiplier (1 = real-world size) */
  scale?: number;
}

export type StageId =
  | 'project'
  | 'house'
  | 'walls'
  | 'terrain'
  | 'hardscape'
  | 'planters'
  | 'custom'
  | 'plants'
  | 'items'
  | 'materials'
  | 'lighting'
  | 'presentation'
  | 'data'
  | 'construction';

export type ObjectType =
  | 'house'
  | 'wall'
  | 'hardscape'
  | 'deck'
  | 'planter'
  | 'custom'
  | 'pergola'
  | 'stairs'
  | 'kitchen'
  | 'plant'
  | 'item'
  | 'terrainLine'
  | 'terrainPoint'
  | 'propertyLine'
  | 'label'
  | 'markup'
  | 'measure'
  | 'image3d'
  | 'stringLights'
  | 'guide'
  | 'section';

export interface BaseObject {
  id: string;
  type: ObjectType;
  name?: string;
  hidden?: boolean;
  locked?: boolean;
  groupId?: string;
}

export type ElevationMode = 'relative' | 'absolute';

// ---------------------------------------------------------------- House
export type RoofStyle = 'hip' | 'gable' | 'flat' | 'shed' | 'none';
export type OpeningKind = 'window' | 'picture' | 'door' | 'french' | 'slider' | 'garage' | 'opening';

export interface Opening {
  id: string;
  /** index of the wall edge (segment from points[edge] to points[edge+1]) */
  edge: number;
  /** distance from the edge start to the opening center, meters */
  offset: number;
  width: number;
  height: number;
  /** bottom of the opening above the floor */
  sill: number;
  kind: OpeningKind;
  /** frame / door color */
  color?: string;
  /** number of horizontal x vertical grid divisions in the glass */
  grid?: [number, number];
  shutters?: boolean;
  /** recess depth from outer wall face into wall, meters */
  recess?: number;
}

export interface HouseObj extends BaseObject {
  type: 'house';
  /** closed footprint at the outer face of the walls */
  points: PathPoint[];
  wallHeight: number;
  /** floor level above grade */
  floorHeight: number;
  wallThickness: number;
  roofOnly: boolean;
  /** post size when roofOnly */
  postSize: number;
  roof: {
    style: RoofStyle;
    /** rise / run, e.g. 6/12 = 0.5 */
    pitch: number;
    overhang: number;
    /** edges forced to gable ends (hip/gable styles) */
    gableEdges: number[];
    /** edges forced to hips when style = gable */
    hipEdges: number[];
    /** edge that is the low side of a shed roof */
    shedEdge: number;
    fascia: number;
    parapet: number;
  };
  wall: MatRef;
  roofMat: MatRef;
  trim: MatRef;
  foundation: MatRef;
  openings: Opening[];
  /** windows glow at night */
  interiorLights: boolean;
  /** architectural trim (casings, sills, door surrounds) as Property Capture and Landscape Logics for Mac set it */
  facadeDetail?: boolean;
}

// ---------------------------------------------------------------- Walls / fences / railings
export type WallKind = 'wall' | 'fence' | 'railing' | 'retaining' | 'hedge';
export type FenceStyle =
  | 'privacy'
  | 'board-on-board'
  | 'picket'
  | 'horizontal'
  | 'split-rail'
  | 'wrought-iron'
  | 'chain-link'
  | 'vinyl'
  | 'lattice-top'
  | 'glass'
  | 'cable'
  | 'baluster'
  | 'ranch';

export interface Gate {
  id: string;
  /** distance along the path to the gate center */
  position: number;
  width: number;
  style: 'single' | 'double' | 'opening' | 'arched';
}

export interface WallObj extends BaseObject {
  type: 'wall';
  kind: WallKind;
  points: PathPoint[];
  closed: boolean;
  height: number;
  thickness: number;
  /** which side of the drawn line the wall body sits on */
  align: 'center' | 'left' | 'right';
  /** how the wall top follows the terrain */
  follow: 'step' | 'slope' | 'level';
  stepLength: number;
  elevationMode: ElevationMode;
  /** extra elevation offset (level/absolute) */
  baseElevation: number;
  material: MatRef;
  cap: { enabled: boolean; overhang: number; height: number; material: MatRef; profile: 'flat' | 'bullnose' | 'bevel' };
  pillars: {
    enabled: boolean;
    width: number;
    /** extra height above the wall top */
    extra: number;
    spacing: number;
    round: boolean;
    cap: 'flat' | 'pyramid' | 'ball' | 'light' | 'none';
    material: MatRef;
  };
  fence: { style: FenceStyle; postSpacing: number; postSize: number; color: string; material: MatRef };
  gates: Gate[];
  /** retaining walls: raise the terrain on one side to the wall top */
  retain: { side: 'left' | 'right'; backfill: boolean; distance: number };
}

// ---------------------------------------------------------------- Hardscapes & Water Features
export type HardscapeKind =
  | 'patio'
  | 'walkway'
  | 'driveway'
  | 'step'
  | 'lawn'
  | 'bed'
  | 'gravel'
  | 'kitchen'
  | 'pool'
  | 'spa'
  | 'pond'
  | 'stream'
  | 'other';

export type WaterFeatureKind = 'pool' | 'spa' | 'pond' | 'stream';

export interface WaterFeature {
  kind: WaterFeatureKind;
  /** basin depth below rim, meters */
  depth: number;
  /** optional deep-end depth for pools, meters */
  deepDepth?: number;
  /** distance from rim down to water surface, meters */
  waterLevel?: number;
  /** hex tint color of water */
  waterColor?: string;
  /** optional liner material id */
  liner?: MatRef;
  /** built-in entry steps */
  stairs?: boolean;
  /** stair edge index */
  stairsEdge?: number;
  /** raised spillover weir / waterfall lip */
  spillover?: boolean;
  /** spillover edge index */
  spilloverEdge?: number;
  /** spa jets / aerators */
  jets?: boolean;
  /** underwater lights */
  lighting?: boolean;
  lightColor?: string;
}

export interface ScoreLine {
  a: Vec2;
  b: Vec2;
}

/** A road's settings (Landscape Logics for Mac's RoadSpec): the hardscape's points are its paved area. */
export interface RoadSpec {
  centerline: PathPoint[];
  laneCount: number;
  laneWidth: number;
  shoulder: number;
  sidewalk: number;
  curb: boolean;
  marking: 'none' | 'dashed' | 'solid' | 'double';
  crosswalk: boolean;
}

export interface HardscapeObj extends BaseObject {
  type: 'hardscape';
  /** Set for roads (drawn with the Road Centerline tool here or in Landscape Logics for Mac). */
  road?: RoadSpec;
  kind: HardscapeKind;
  points: PathPoint[];
  holes: PathPoint[][];
  /** top surface height above the reference (terrain at centroid, terrain under each point, or datum) */
  height: number;
  /** slab thickness used for volume calculations */
  thickness: number;
  elevationMode: ElevationMode;
  followTerrain: boolean;
  surface: MatRef;
  sides?: MatRef;
  coping: {
    enabled: boolean;
    width: number;
    /** overhang beyond the shape edge */
    lip: number;
    /** raise above the surface */
    raise: number;
    material: MatRef;
    profile: 'square' | 'bullnose' | 'bevel' | 'rock';
  };
  scoring: { lines: ScoreLine[]; grid: number; gridAngle: number };
  /** distance over which surrounding terrain is graded to meet a level slab */
  grade: number;
  railing: { enabled: boolean; style: FenceStyle; height: number; color: string };
  /** optional water feature configuration (pools, spas, ponds, streams) */
  water?: WaterFeature;
}

// ---------------------------------------------------------------- Decks
export interface DeckStair {
  id: string;
  edge: number;
  /** distance from the edge start to the stair center */
  offset: number;
  width: number;
  railing: boolean;
}

export interface DeckObj extends BaseObject {
  type: 'deck';
  points: PathPoint[];
  holes: PathPoint[][];
  height: number;
  elevationMode: ElevationMode;
  boards: { material: MatRef; width: number; gap: number; angle: number; thickness: number; pictureFrame: boolean };
  framing: { joistSpacing: number; joistDepth: number; beamDepth: number; postSpacing: number; postSize: number; material: MatRef };
  skirt: { enabled: boolean; style: 'boards' | 'lattice' | 'solid'; material: MatRef };
  fascia: { enabled: boolean; material: MatRef };
  railing: { enabled: boolean; style: FenceStyle; height: number; color: string; material: MatRef; skipEdges: number[] };
  stairs: DeckStair[];
}

// ---------------------------------------------------------------- Planters
export interface PlanterObj extends BaseObject {
  type: 'planter';
  points: PathPoint[];
  holes: PathPoint[][];
  /** positive = raised, negative = sunken */
  height: number;
  wallThickness: number;
  followTerrain: boolean;
  elevationMode: ElevationMode;
  wall: MatRef;
  fill: MatRef;
  /** how far below the top the soil/mulch sits */
  fillDepth: number;
  cap: { enabled: boolean; overhang: number; material: MatRef };
  curb: {
    enabled: boolean;
    width: number;
    height: number;
    sunken: number;
    inside: boolean;
    profile: 'flat' | 'round' | 'bevel';
    material: MatRef;
  };
}

// ---------------------------------------------------------------- Custom shapes
export interface CustomObj extends BaseObject {
  type: 'custom';
  points: PathPoint[];
  holes: PathPoint[][];
  /** extrusion thickness */
  height: number;
  /** base elevation */
  elevation: number;
  elevationMode: ElevationMode;
  /** per-vertex extra top height (sloped tops, ramps); same length as points or empty */
  pointHeights: number[];
  /** tilt the shape upright: rotation about plan X then Y axes, degrees */
  tilt: { x: number; y: number };
  edge: { profile: 'square' | 'bullnose' | 'bevel'; size: number };
  material: MatRef;
  sideMaterial?: MatRef;
  fire?: boolean;
}

// ---------------------------------------------------------------- Pergolas / patio covers
export interface PergolaObj extends BaseObject {
  type: 'pergola';
  points: PathPoint[];
  /** top of the posts / underside of beams */
  height: number;
  elevationMode: ElevationMode;
  baseElevation: number;
  /** rafter direction in degrees (plan) */
  angle: number;
  posts: { size: number; spacing: number; round: boolean; attachedEdge: number };
  beams: { width: number; depth: number; overhang: number; double: boolean };
  rafters: { width: number; depth: number; spacing: number; overhang: number; tail: 'square' | 'angled' | 'curved' };
  slats: { enabled: boolean; width: number; depth: number; spacing: number };
  cover: { kind: 'none' | 'solid' | 'louvers' | 'shade-cloth' | 'polycarbonate'; tilt: number; material: MatRef; louverAngle: number };
  material: MatRef;
}

// ---------------------------------------------------------------- Free-standing stairs / steps
export interface StairsObj extends BaseObject {
  type: 'stairs';
  /** center of the top edge of the stair run */
  x: number;
  y: number;
  /** direction the stairs descend (radians) */
  rotation: number;
  width: number;
  steps: number;
  riser: number;
  tread: number;
  elevationMode: ElevationMode;
  /** elevation of the top step relative to the terrain at (x,y) or datum */
  topElevation: number;
  /** curved steps: sweep in degrees (0 = straight) */
  sweep: number;
  radius: number;
  material: MatRef;
  sides: { kind: 'none' | 'wall' | 'stringer'; thickness: number; material: MatRef };
  railing: { enabled: boolean; style: FenceStyle; color: string; sides: 'both' | 'left' | 'right' };
}

// ---------------------------------------------------------------- Outdoor kitchen islands
export interface KitchenObj extends BaseObject {
  type: 'kitchen';
  /** back line of the counter (open polyline) */
  points: PathPoint[];
  depth: number;
  height: number;
  counterThickness: number;
  overhang: number;
  /** which side the counter extends to from the drawn line */
  side: 'left' | 'right';
  bar: { enabled: boolean; height: number; depth: number };
  elevationMode: ElevationMode;
  baseElevation: number;
  base: MatRef;
  counter: MatRef;
}

// ---------------------------------------------------------------- Plants & items
export interface PlantObj extends BaseObject {
  type: 'plant';
  species: string;
  x: number;
  y: number;
  rotation: number;
  /** size relative to mature size */
  scale: number;
  container: string;
  seed: number;
  /** offset above the surface below */
  elevation: number;
  symbol?: string;
  tint?: string;
  /** independent horizontal crown spread multiplier (e.g. from LiDAR capture) */
  crownScale?: number;
  /** marks existing site trees estimated from Property Capture */
  estimatedExisting?: boolean;
}

export interface ItemObj extends BaseObject {
  type: 'item';
  item: string;
  x: number;
  y: number;
  rotation: number;
  /** offset above the surface below (autoElevate) or above the datum */
  elevation: number;
  autoElevate: boolean;
  scale: number;
  colors: Record<string, string>;
  light?: { on: boolean; color?: string; intensity?: number; tilt?: number };
  /** optional embedded imported 3D model asset id */
  modelAsset?: string;
  /** optional bounding size [w, d, h] in meters for imported models */
  modelSize?: [number, number, number];
}

// ---------------------------------------------------------------- Terrain shaping
export interface TerrainLineObj extends BaseObject {
  type: 'terrainLine';
  points: PathPoint[];
  closed: boolean;
  /** absolute elevation of the line */
  elevation: number;
  /** influence radius */
  radius: number;
}

export interface TerrainPointObj extends BaseObject {
  type: 'terrainPoint';
  x: number;
  y: number;
  elevation: number;
  radius: number;
}

// ---------------------------------------------------------------- Property / annotation
export interface PropertyLineObj extends BaseObject {
  type: 'propertyLine';
  points: PathPoint[];
  closed: boolean;
  setback: number;
  showBearings: boolean;
}

export interface LabelObj extends BaseObject {
  type: 'label';
  x: number;
  y: number;
  text: string;
  /** text height in meters */
  size: number;
  color: string;
  rotation: number;
  show3d: boolean;
}

export type MarkupKind =
  | 'text'
  | 'dimension'
  | 'callout'
  | 'line'
  | 'symbol'
  | 'rect'
  | 'circle'
  | 'cloud'
  | 'arrow'
  | 'irrigationPipe'
  | 'sprinkler'
  | 'irrigationValve';

export interface MarkupObj extends BaseObject {
  type: 'markup';
  kind: MarkupKind;
  layer: string;
  points: PathPoint[];
  text?: string;
  symbol?: string;
  /** A design library symbol (built in or from a pack), drawn from its paths. */
  symbolID?: string;
  /** Library symbol width in plan units (default 0.9). */
  size?: number;
  color?: string;
  width?: number;
  dash?: 'solid' | 'dash' | 'dot' | 'dashdot';
  /** text height in meters (plan) */
  fontSize?: number;
  fill?: string;
  /** label repeated along lines, e.g. 'G' for gas */
  lineLabel?: string;
  image?: string;
  /** irrigation sprinkler throw radius, meters */
  radius?: number;
  /** irrigation sprinkler start bearing, degrees (0 = east, CCW or plan angle) */
  bearing?: number;
  /** irrigation sprinkler sweep angle, degrees (e.g. 90, 180, 360) */
  sweep?: number;
  /** irrigation flow rate (GPM) */
  flowGpm?: number;
  /** irrigation pipe nominal diameter (e.g. '1"', '3/4"') */
  pipeSize?: string;
  /** irrigation zone name/number */
  zone?: string;
}

export interface MeasureObj extends BaseObject {
  type: 'measure';
  a: Vec3;
  b: Vec3;
  show3d: boolean;
}

export interface Image3DObj extends BaseObject {
  type: 'image3d';
  x: number;
  y: number;
  rotation: number;
  elevation: number;
  width: number;
  height: number;
  /** data URL */
  image: string;
  billboard: boolean;
}

export interface StringLightsObj extends BaseObject {
  type: 'stringLights';
  points: PathPoint[];
  /** attachment height above the ground at each point */
  heights: number[];
  sag: number;
  spacing: number;
  color: string;
  bulb: 'globe' | 'edison' | 'fairy';
}

export interface GuideObj extends BaseObject {
  type: 'guide';
  a: Vec2;
  b: Vec2;
}

export interface SectionObj extends BaseObject {
  type: 'section';
  a: Vec2;
  b: Vec2;
  label: string;
  /** how far beyond the cut line objects are shown */
  depth: number;
}

export type AnyObject =
  | HouseObj
  | WallObj
  | HardscapeObj
  | DeckObj
  | PlanterObj
  | CustomObj
  | PergolaObj
  | StairsObj
  | KitchenObj
  | PlantObj
  | ItemObj
  | TerrainLineObj
  | TerrainPointObj
  | PropertyLineObj
  | LabelObj
  | MarkupObj
  | MeasureObj
  | Image3DObj
  | StringLightsObj
  | GuideObj
  | SectionObj;

export type ObjOf<T extends ObjectType> = Extract<AnyObject, { type: T }>;

/** Objects defined by a path of points */
export type PathObject = Extract<AnyObject, { points: PathPoint[] }>;

// ---------------------------------------------------------------- Terrain
export interface PaintStroke {
  material: string;
  radius: number;
  points: [number, number][];
  /** 0..1 */
  strength: number;
}

export interface TerrainData {
  /** datum elevation offset applied to everything (m) */
  base: number;
  /** single-slope profile along a direction */
  slope: { enabled: boolean; angle: number; points: { d: number; h: number }[] };
  /** grid spacing used for meshing (m) */
  resolution: number;
  /** 3D sculpt deltas stored on a grid covering the site rectangle */
  sculpt: { nx: number; ny: number; data: string } | null;
  paint: PaintStroke[];
  material: MatRef;
  /** smoothing applied to interpolated constraints, 0..1 */
  detail: number;
  /** GIS elevation grid (absolute meters minus datum), same layout as sculpt */
  gis: { nx: number; ny: number; data: string } | null;
}

// ---------------------------------------------------------------- Site
export interface Site {
  /** site rectangle in plan coordinates */
  x: number;
  y: number;
  width: number;
  depth: number;
  /** angle of true north measured clockwise from plan +y, degrees */
  north: number;
  lat: number | null;
  lon: number | null;
  address: string;
  zone: number | null;
}

export interface BackgroundImage {
  image: string;
  /** plan position of the image's top-left corner */
  x: number;
  y: number;
  /** meters per image pixel */
  scale: number;
  rotation: number;
  opacity: number;
  visible: boolean;
  /** also drape the image on the 3D terrain */
  show3d: boolean;
  locked: boolean;
  source?: string;
}

// ---------------------------------------------------------------- Environment / presentation
export type Surroundings = 'none' | 'meadow' | 'suburban' | 'forest' | 'desert' | 'ocean' | 'mountains';

export interface Environment {
  /** hour of day 0..24 */
  time: number;
  /** ISO date used for sun position when realSun is on */
  date: string;
  realSun: boolean;
  sky: 'clear' | 'partly-cloudy' | 'overcast';
  surroundings: Surroundings;
  season: 'spring' | 'summer' | 'fall' | 'winter';
  /** lights follow time of day */
  lightsAuto: boolean;
  lightsOn: boolean;
  fireOn: boolean;
  /** 0..1 */
  fog: number;
  exposure: number;
  /** years of plant growth preview (0 = as planted / mature, or 0..20 growth preview) */
  plantGrowthYears?: number;
  /** 0..1 ground texture anti-repetition variation */
  groundVariation?: number;
  /** 0..1 snow accumulation cover */
  snowCover?: number;
  /** optional imported equirectangular panoramic sky (data URL or asset id) */
  importedSky?: string;
}

export interface SavedCamera {
  id: string;
  name: string;
  position: [number, number, number];
  target: [number, number, number];
  fov: number;
  time?: number;
  sunDate?: string;
  realSun?: boolean;
  thumb?: string;
}

export interface VideoKey {
  id: string;
  position: [number, number, number];
  target: [number, number, number];
  fov: number;
  /** seconds spent moving from this key to the next */
  duration: number;
  /** seconds to hold at this key before moving */
  hold: number;
  transition: 'smooth' | 'linear' | 'cut' | 'fade';
  time?: number;
  text?: string;
  thumb?: string;
}

export interface Storyboard {
  keys: VideoKey[];
  resolution: '720p' | '1080p' | '1440p';
  fps: 24 | 30 | 60;
  /** data URL of an audio track */
  music?: string;
  musicName?: string;
  titleText?: string;
}

// ---------------------------------------------------------------- Construction
export interface MarkupLayer {
  id: string;
  name: string;
  color: string;
  visible: boolean;
  locked: boolean;
  dash: 'solid' | 'dash' | 'dot' | 'dashdot';
  lineLabel?: string;
}

export type PaperSize = 'letter' | 'legal' | 'tabloid' | 'arch-c' | 'arch-d' | 'arch-e' | 'a4' | 'a3' | 'a2' | 'a1';

export type PageBlockKind =
  | 'plan'
  | 'title'
  | 'north'
  | 'scale'
  | 'plant-legend'
  | 'object-legend'
  | 'data'
  | 'text'
  | 'image'
  | 'section'
  | 'render';

export interface PageBlock {
  id: string;
  kind: PageBlockKind;
  /** position/size in inches on the page */
  x: number;
  y: number;
  w: number;
  h: number;
  props: Record<string, unknown>;
}

export interface Page {
  id: string;
  name: string;
  size: PaperSize;
  orientation: 'landscape' | 'portrait';
  blocks: PageBlock[];
}

export interface CustomMaterial {
  id: string;
  name: string;
  image: string;
  /** real-world width of the image in meters */
  size: number;
  roughness: number;
  color: string;
}

export interface PlanAppearance {
  style: 'standard' | 'cad' | 'color-wash';
  [key: string]: unknown;
}

export interface PhotoDesignLayer {
  id: string;
  kind: 'plant' | 'item' | 'image';
  refId?: string;
  label: string;
  image?: string;
  /** normalized position 0..1 on the base photo */
  x: number;
  y: number;
  /** normalized width 0..1 relative to base photo width */
  scale: number;
  opacity?: number;
  flipX?: boolean;
}

export interface PhotoDesign {
  background?: string;
  backgroundName?: string;
  layers: PhotoDesignLayer[];
}

export interface EmbeddedAsset {
  id: string;
  name: string;
  format?: string;
  mimeType?: string;
  /** base64-encoded binary data */
  data: string;
  [key: string]: unknown;
}

export interface CustomEstimateItem {
  id: string;
  label: string;
  category?: string;
  qty: number;
  unit: string;
  unitPrice: number;
}

export interface Project {
  format: 'groundwork';
  version: 1;
  id: string;
  name: string;
  created: number;
  modified: number;
  units: Units;
  info: {
    client: string;
    clientPhone: string;
    clientEmail: string;
    address: string;
    designer: string;
    company: string;
    notes: string;
  };
  site: Site;
  terrain: TerrainData;
  background: BackgroundImage | null;
  objects: AnyObject[];
  layers: MarkupLayer[];
  cameras: SavedCamera[];
  storyboard: Storyboard;
  pages: Page[];
  env: Environment;
  customMaterials: CustomMaterial[];
  /** unit prices for the estimate, keyed by price item id */
  prices: Record<string, number>;
  /** USDA zone filter for the plant library */
  plantZoneFilter: boolean;
  /** plan rendering style (standard, CAD, color-wash) */
  planAppearance?: PlanAppearance;
  /** layered photo-based design workspace */
  photoDesign?: PhotoDesign;
  /** embedded imported 3D models (base64 USDZ/GLB) */
  importedModels?: EmbeddedAsset[];
  /** Design library packs added to this project, by title (Landscape Logics for Mac stores the same). */
  designLibraries?: Record<string, import('./library').DesignLibraryRecord>;
  /** embedded imported PBR material textures (base64) */
  importedMaterials?: EmbeddedAsset[];
  /** optional default camera to open on load (e.g. Property Approach) */
  initialCameraID?: string;
  /** user-added estimate line items (labor, delivery, permits, etc.) */
  customEstimateItems?: CustomEstimateItem[];
  /** Design-to-Close CRM metadata (pipeline stage, client link, proposal settings, activity log, revisions) */
  crm?: ProjectCrm;
  /** Set when this design was imported from a Landscape Logics Field visit (src/app/fieldVisitImport.ts). */
  fieldVisit?: FieldVisitOrigin;
}

/** Where an imported Field visit design came from. One project per visit; later revisions update it (app/fieldVisitImport.ts). */
export interface FieldVisitOrigin {
  visitId: string;
  /** The newest revision that has reached this project. */
  revision: number;
  packageId: string;
  /** Stable photo ids retained by the deterministic Field package import. */
  photoIds?: string[];
  /** Lightweight manifest reference for every photo, memo, 3D view and job-pack map asset. */
  assetIds?: string[];
  /** The CRM project the visit was linked to on the phone ('' if none). */
  linkedProjectId: string;
  importedAt: number;
  /** The project's `modified` when the phone's design was last put in it. Later than this means the designer changed
   *  the project, so a newer revision only adds its photos and media and keeps the design. Missing on older imports. */
  appliedModified?: number;
}
