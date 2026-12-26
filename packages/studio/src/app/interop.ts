// File interchange with Landscape Logics for Mac. Both apps save the same JSON document
// (.landscapelogics / .landscapelogics.json), but a few fields are stored differently. Landscape Logics for Mac decodes with
// Swift's strict Codable, so one mismatched field makes it refuse the whole file. Windows therefore
// converts at the file boundary only:
//   toSharedFile    on every save / export / capture design: writes the Mac shape for each differing field
//                   and keeps the Windows-only detail next to it in keys the Mac ignores
//   fromSharedFile  on every open: accepts the Mac shape (and older Windows files) and rebuilds the
//                   Windows shape, preferring the kept Windows detail when it is there
// Everything else, including fields and object types only one app knows, passes through untouched,
// so a design can go Windows -> Mac -> Windows (or the reverse) without losing what either side made.
//
// Differences handled (Windows <-> Mac):
//   env.groundVariation        0..1 number          <-> Bool? (nil = off)           + groundVariationAmount
//   env.importedSky            data: URL string     <-> {id, name, image: base64}    + sky "custom"
//   env.sky                    "partly-cloudy"      <-> "scattered"
//   planAppearance             {style: standard|cad|color-wash} <-> "color"|"drafting"|"colorWash"
//   photoDesign                {background, layers} <-> {name, image, overlays}     + windowsPhotoDesign
//   importedModels/Materials   [EmbeddedAsset]      <-> {id: {...}} dictionaries
//   customEstimateItems        qty / unitPrice      <-> quantity / price (both written)
//   hardscape pool/spa/pond/stream: kind = water kind <-> kind "other" + water {kind, depth, color, light, fountain}
//   crm                        pipeline status, follow-ups, activities and revisions
//   house.facadeDetail         boolean (old Windows files had an object)

import type { Project } from '../model/types';

type Json = Record<string, any>;

const clone = <T>(v: T): T => JSON.parse(JSON.stringify(v)) as T;
const WATER_KINDS = new Set(['pool', 'spa', 'pond', 'stream']);
const WATER_COLORS: Record<string, string> = { pool: '#2a9fd6', spa: '#2a9fd6', pond: '#2c6b68', stream: '#2c6b68' };
const CRM_STAGE_TO_MAC: Record<string, string> = {
  lead: 'lead', 'site-visit': 'siteVisit', designing: 'designing', 'proposal-sent': 'proposalSent',
  approved: 'approved', 'in-construction': 'inConstruction', completed: 'completed', archived: 'completed',
};
const CRM_STAGE_FROM_MAC = Object.fromEntries(Object.entries(CRM_STAGE_TO_MAC)
  .filter(([stage]) => stage !== 'archived').map(([stage, mac]) => [mac, stage]));


/** "data:image/png;base64,AAA" -> "AAA" (Swift Data fields are plain base64). */
export function stripDataUrl(s: unknown): string {
  if (typeof s !== 'string') return '';
  const i = s.indexOf('base64,');
  return s.startsWith('data:') && i >= 0 ? s.slice(i + 7) : s;
}

/** Plain base64 -> data URL, sniffing the image type from its first bytes. */
export function toDataUrl(b64: unknown, fallbackMime = 'image/jpeg'): string {
  if (typeof b64 !== 'string' || !b64) return '';
  if (b64.startsWith('data:')) return b64;
  const head = b64.slice(0, 16);
  const mime = head.startsWith('iVBOR')
    ? 'image/png'
    : head.startsWith('/9j/')
      ? 'image/jpeg'
      : head.startsWith('R0lGOD')
        ? 'image/gif'
        : head.startsWith('UklGR')
          ? 'image/webp'
          : head.startsWith('AAAA') && b64.slice(4, 12).includes('ZnR5c')
            ? 'image/heic'
            : fallbackMime;
  return `data:${mime};base64,${b64}`;
}

const SKY_TO_MAC: Record<string, string> = { 'partly-cloudy': 'scattered' };
const SKY_FROM_MAC: Record<string, string> = { scattered: 'partly-cloudy' };
const PLAN_TO_MAC: Record<string, string> = { standard: 'color', cad: 'drafting', 'color-wash': 'colorWash' };
const PLAN_FROM_MAC: Record<string, string> = { color: 'standard', drafting: 'cad', colorWash: 'color-wash' };

// ---------------------------------------------------------------------------------------------- save

/** The project as written to a .landscapelogics / .landscapelogics.json file (readable by both apps). */
export function toSharedFile(project: Project): Json {
  const p = clone(project) as Json;

  // environment
  const env: Json = (p.env = { ...(p.env ?? {}) });
  if (typeof env.groundVariation === 'number') {
    env.groundVariationAmount = env.groundVariation;
    if (env.groundVariation > 0.001) env.groundVariation = true;
    else delete env.groundVariation;
  }
  if (typeof env.sky === 'string' && SKY_TO_MAC[env.sky]) env.sky = SKY_TO_MAC[env.sky];
  if (typeof env.importedSky === 'string') {
    if (env.importedSky) {
      env.windowsSky = env.sky;
      env.importedSky = { id: `sky-${hash(env.importedSky)}`, name: env.importedSkyName ?? 'Imported sky', image: stripDataUrl(env.importedSky) };
      env.sky = 'custom';
    } else delete env.importedSky;
  }

  // plan style
  if (p.planAppearance && typeof p.planAppearance === 'object') {
    p.windowsPlanAppearance = p.planAppearance;
    const mac = PLAN_TO_MAC[p.planAppearance.style];
    if (mac) p.planAppearance = mac;
    else delete p.planAppearance;
  }

  // photo design: the Mac needs a background photo; Windows keeps its own copy alongside
  if (p.photoDesign && typeof p.photoDesign === 'object' && !('overlays' in p.photoDesign)) {
    const pd = p.photoDesign as Json;
    p.windowsPhotoDesign = pd;
    if (pd.background) {
      p.photoDesign = {
        name: pd.backgroundName ?? 'Photo',
        image: stripDataUrl(pd.background),
        overlays: (pd.layers ?? [])
          .filter((l: Json) => typeof l.image === 'string' && l.image)
          .map((l: Json) => ({ id: l.id, name: l.label ?? 'Overlay', image: stripDataUrl(l.image), x: l.x ?? 0.5, y: l.y ?? 0.65, width: l.scale ?? 0.24, opacity: l.opacity ?? 1, angle: l.angle ?? 0 })),
      };
    } else delete p.photoDesign;
  }

  // embedded assets: Windows lists, Mac dictionaries keyed by id
  if (Array.isArray(p.importedModels)) {
    const sizeOf = (id: string) => (p.objects ?? []).find((o: Json) => o.type === 'item' && o.modelAsset === id)?.modelSize;
    p.importedModels = Object.fromEntries(
      p.importedModels.map((a: Json) => {
        const { data, ...rest } = a;
        return [a.id, { ...rest, id: a.id, name: a.name ?? 'Model', usdz: stripDataUrl(data ?? a.usdz), size: a.size ?? sizeOf(a.id) ?? [1, 1, 1] }];
      }),
    );
  }
  if (Array.isArray(p.importedMaterials)) {
    p.importedMaterials = Object.fromEntries(
      p.importedMaterials.map((a: Json) => {
        const { data, ...rest } = a;
        return [a.id, { ...rest, id: a.id, name: a.name ?? 'Material', albedo: stripDataUrl(data ?? a.albedo), tileSize: a.tileSize ?? a.size ?? 1, swatch: a.swatch ?? '#888888' }];
      }),
    );
  }

  // estimate line items: write the Mac names and keep the Windows ones
  if (Array.isArray(p.customEstimateItems)) {
    p.customEstimateItems = p.customEstimateItems.map((it: Json) => ({ ...it, quantity: it.quantity ?? it.qty ?? 1, price: it.price ?? it.unitPrice ?? 0 }));
  }

  if (p.crm && typeof p.crm === 'object') {
    const crm: Json = p.crm;
    crm.stage = CRM_STAGE_TO_MAC[crm.status] ?? crm.stage ?? 'designing';
    crm.clientID = crm.clientId ?? crm.clientID;
    crm.nextFollowUpDate = crm.followUpDate ?? crm.nextFollowUpDate;
    crm.nextFollowUpNote = crm.followUpNote ?? crm.nextFollowUpNote;
    crm.activities = (crm.activities ?? []).map((entry: Json) => ({
      ...entry, timestamp: entry.date ?? entry.timestamp,
      kind: entry.kind === 'status' ? 'stage' : entry.kind === 'revision' ? 'note' : entry.kind,
      windowsKind: entry.kind,
    }));
    crm.revisions = (crm.revisions ?? []).map((item: Json) => ({
      ...item, title: item.text ?? item.title, created: item.createdAt ?? item.created,
    }));
    for (const item of crm.fieldChecklist ?? []) {
      const id = `field-proposal-${item.visitId}-${item.id}`;
      if (!crm.revisions.some((revision: Json) => revision.id === id)) {
        crm.revisions.push({ id, title: `${item.zone} · ${item.text}`, done: item.done, created: p.created });
      }
    }
  }

  // objects
  p.objects = (p.objects ?? []).map((o: Json) => {
    if (o.type === 'house' && o.facadeDetail !== undefined && typeof o.facadeDetail !== 'boolean') {
      return { ...o, facadeDetail: true };
    }
    if (o.type === 'hardscape' && WATER_KINDS.has(o.kind)) {
      const w: Json = { ...(o.water ?? {}) };
      const kind = WATER_KINDS.has(w.kind) ? w.kind : o.kind;
      const water: Json = {
        ...w,
        kind,
        depth: w.depth ?? (kind === 'pool' ? 1.5 : kind === 'spa' ? 0.85 : kind === 'pond' ? 0.65 : 0.25),
        color: w.color ?? w.waterColor ?? WATER_COLORS[kind],
        light: w.light ?? w.lighting ?? (kind === 'pool' || kind === 'spa'),
        fountain: w.fountain ?? false,
      };
      if (w.spillover && Number.isInteger(w.spilloverEdge)) water.spilloverEdge = w.spilloverEdge;
      else if (w.spillover === false) delete water.spilloverEdge;
      if (w.stairs && Number.isInteger(w.stairsEdge) && water.entryEdge === undefined) water.entryEdge = w.stairsEdge;
      return { ...o, kind: 'other', water };
    }
    return o;
  });
  return p;
}

/** File text for a project (what Save / Export write). */
export function projectFileText(project: Project): string {
  return JSON.stringify(toSharedFile(project));
}

// ---------------------------------------------------------------------------------------------- open

/** A parsed .landscapelogics / .landscapelogics.json (from either app) in Windows' in-memory shape. */
export function fromSharedFile(raw: Json): Project {
  const p = raw as Json;

  const env: Json = (p.env = { ...(p.env ?? {}) });
  if (typeof env.groundVariation === 'boolean') {
    env.groundVariation = typeof env.groundVariationAmount === 'number' ? env.groundVariationAmount : env.groundVariation ? 0.35 : 0;
  } else if (env.groundVariation === undefined && typeof env.groundVariationAmount === 'number') {
    env.groundVariation = env.groundVariationAmount;
  }
  delete env.groundVariationAmount;
  if (env.importedSky && typeof env.importedSky === 'object') {
    env.importedSkyName = env.importedSky.name;
    env.importedSky = toDataUrl(env.importedSky.image) || undefined;
  }
  if (env.sky === 'custom') env.sky = env.windowsSky ?? 'clear';
  delete env.windowsSky;
  if (typeof env.sky === 'string' && SKY_FROM_MAC[env.sky]) env.sky = SKY_FROM_MAC[env.sky];

  if (p.windowsPlanAppearance && typeof p.windowsPlanAppearance === 'object') {
    // keep the Windows options unless the Mac changed the style since
    const fromMac = typeof p.planAppearance === 'string' ? PLAN_FROM_MAC[p.planAppearance] : undefined;
    p.planAppearance = { ...p.windowsPlanAppearance, ...(fromMac ? { style: fromMac } : {}) };
  } else if (typeof p.planAppearance === 'string') {
    p.planAppearance = { style: PLAN_FROM_MAC[p.planAppearance] ?? 'standard' };
  }
  delete p.windowsPlanAppearance;

  if (p.windowsPhotoDesign && typeof p.windowsPhotoDesign === 'object') {
    p.photoDesign = p.windowsPhotoDesign;
  } else if (p.photoDesign && typeof p.photoDesign === 'object' && 'overlays' in p.photoDesign) {
    const pd = p.photoDesign as Json;
    p.photoDesign = {
      background: toDataUrl(pd.image),
      backgroundName: pd.name,
      layers: (pd.overlays ?? []).map((o: Json) => ({ id: o.id, kind: 'image', label: o.name, image: toDataUrl(o.image, 'image/png'), x: o.x, y: o.y, scale: o.width, opacity: o.opacity, angle: o.angle })),
    };
  }
  delete p.windowsPhotoDesign;

  if (p.importedModels && !Array.isArray(p.importedModels) && typeof p.importedModels === 'object') {
    p.importedModels = Object.values(p.importedModels as Json).map((a: Json) => {
      const { usdz, ...rest } = a;
      return { format: 'usdz', mimeType: 'model/vnd.usdz+zip', ...rest, data: usdz ?? a.data };
    });
  }
  if (p.importedMaterials && !Array.isArray(p.importedMaterials) && typeof p.importedMaterials === 'object') {
    p.importedMaterials = Object.values(p.importedMaterials as Json).map((a: Json) => {
      const { albedo, ...rest } = a;
      return { format: 'png', mimeType: 'image/png', size: a.tileSize, ...rest, data: albedo ?? a.data };
    });
  }

  if (Array.isArray(p.customEstimateItems)) {
    p.customEstimateItems = p.customEstimateItems.map((it: Json) => ({ category: 'custom', ...it, qty: it.qty ?? it.quantity ?? 1, unitPrice: it.unitPrice ?? it.price ?? 0 }));
  }

  if (p.crm && typeof p.crm === 'object') {
    const crm: Json = p.crm;
    crm.status = crm.status ?? CRM_STAGE_FROM_MAC[crm.stage] ?? 'designing';
    crm.clientId = crm.clientId ?? crm.clientID;
    crm.followUpDate = crm.followUpDate ?? crm.nextFollowUpDate;
    crm.followUpNote = crm.followUpNote ?? crm.nextFollowUpNote;
    crm.activities = (crm.activities ?? []).map((entry: Json) => ({
      ...entry, date: entry.date ?? entry.timestamp,
      kind: entry.windowsKind ?? (entry.kind === 'stage' ? 'status' : entry.kind),
    }));
    crm.revisions = (crm.revisions ?? []).filter((item: Json) => {
      return !crm.fieldChecklist?.length || typeof item.id !== 'string' || !item.id.startsWith('field-proposal-');
    }).map((item: Json) => ({ ...item, text: item.text ?? item.title, createdAt: item.createdAt ?? item.created }));
  }

  if (Array.isArray(p.objects)) {
    p.objects = p.objects.map((o: Json) => {
      if (!o || typeof o !== 'object') return o;
      if (o.type === 'house' && o.facadeDetail !== undefined && typeof o.facadeDetail !== 'boolean') return { ...o, facadeDetail: true };
      if (o.type === 'hardscape' && o.kind === 'other' && o.water && WATER_KINDS.has(o.water.kind)) {
        const w: Json = o.water;
        const kind = w.kind;
        const entryStairs = Array.isArray(w.entries) && w.entries.some((e: Json) => e.kind === 'stairs');
        return {
          ...o,
          kind,
          water: {
            ...w,
            waterColor: w.waterColor ?? w.color,
            lighting: w.lighting ?? w.light,
            spillover: w.spillover ?? Number.isInteger(w.spilloverEdge),
            spilloverEdge: w.spilloverEdge ?? 0,
            stairs: w.stairs ?? (Number.isInteger(w.entryEdge) || entryStairs),
            stairsEdge: w.stairsEdge ?? w.entryEdge ?? 0,
            jets: w.jets ?? kind === 'spa',
            waterLevel: w.waterLevel ?? (kind === 'pond' || kind === 'stream' ? 0.08 : 0.14),
          },
        };
      }
      return o;
    });
  }
  return p as Project;
}

function hash(s: string): string {
  let h = 2166136261;
  for (let i = 0; i < s.length; i += Math.max(1, Math.floor(s.length / 4096))) h = Math.imul(h ^ s.charCodeAt(i), 16777619);
  return (h >>> 0).toString(36);
}
