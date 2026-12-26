// "Export for Blender": a ZIP with the design as GLB, the aerial photo, a scene.json (cameras, sun, lights,
// aerial placement) and build_blend.py, which turns them into an organized, ready-to-render .blend file.
//
// Coordinates: Blender is Z-up with the same axes as the plan (x east, y north). The GLB is Y-up, and
// Blender's glTF importer converts it back, so plan (x, y, height) lands at Blender (x - cx, y - cy, height)
// where (cx, cy) is the site center (exportRoot centers the design there).
import * as THREE from 'three';
import { GLTFExporter } from 'three/examples/jsm/exporters/GLTFExporter.js';
import { zipSync, strToU8, type Zippable } from 'fflate';
import { viewport } from '../three/Viewport3D';
import { computeSun } from '../three/environment';
import { store } from '../app/store';
import { downloadBlob, safeName } from '../app/persistence';
import { TYPE_LABELS } from '../model/defaults';
import { getPlantDef } from '../plants/catalog';
import { getItemDef } from '../items/catalog';
import type { AnyObject, Project } from '../model/types';
import { exportRoot } from './xr';
import buildBlendPy from './blender/build_blend.py?raw';
import readme from './blender/README.txt?raw';
import macCommand from './blender/Build-Blend-File.command?raw';
import winBat from './blender/Build-Blend-File.bat?raw';

export const BLENDER_COLLECTIONS = ['House', 'Hardscape', 'Structures', 'Plants', 'Furniture', 'Lighting', 'Terrain', 'Other'] as const;
type Collection = (typeof BLENDER_COLLECTIONS)[number];

/** Plan-only object types that have no place in a 3D scene. */
const SKIP_TYPES = new Set(['label', 'markup', 'measure', 'guide', 'section', 'terrainLine', 'terrainPoint']);

function collectionFor(o: AnyObject): Collection | null {
  if (SKIP_TYPES.has(o.type)) return null;
  switch (o.type) {
    case 'house':
      return 'House';
    case 'hardscape':
    case 'wall':
    case 'stairs':
      return 'Hardscape';
    case 'deck':
    case 'pergola':
    case 'kitchen':
    case 'planter':
    case 'custom':
      return 'Structures';
    case 'plant':
      return 'Plants';
    case 'stringLights':
      return 'Lighting';
    case 'item':
      return getItemDef(o.item)?.category === 'lighting' ? 'Lighting' : 'Furniture';
    default:
      return 'Other';
  }
}

function labelFor(o: AnyObject): string {
  if (o.name) return o.name;
  if (o.type === 'plant') return getPlantDef(o.species)?.common ?? 'Plant';
  if (o.type === 'item') return getItemDef(o.item)?.name ?? 'Object';
  return TYPE_LABELS[o.type] ?? o.type;
}

const r4 = (n: number) => Math.round(n * 1e4) / 1e4;

/** The tagged, Blender-ready scene graph plus the site-center offset it was moved by. */
function blenderRoot(project: Project, includeGrass: boolean) {
  const byId = new Map(project.objects.map((o) => [o.id, o]));
  const wrapper = exportRoot(true);
  wrapper.name = 'landscapelogics_root';
  const design = wrapper.children[0];
  design.name = 'landscapelogics_design';
  const used = new Map<string, number>();
  const unique = (n: string) => {
    const k = (used.get(n) ?? 0) + 1;
    used.set(n, k);
    return k === 1 ? n : `${n} ${k}`;
  };
  const counts: Record<string, number> = {};
  for (const node of [...design.children]) {
    // drop editor-only bookkeeping so it doesn't become custom properties in Blender
    node.traverse((c) => {
      const keep = c.userData.objId;
      c.userData = {};
      if (c === node && keep) c.userData.objId = keep;
    });
    const objId = node.userData.objId as string | undefined;
    let col: Collection | null = null;
    let label = node.name;
    const extras: Record<string, unknown> = {};
    if (objId) {
      const o = byId.get(objId);
      if (!o) col = null;
      else {
        col = collectionFor(o);
        label = labelFor(o);
        extras.gw_type = o.type;
        extras.gw_id = o.id;
        if (o.type === 'plant') {
          const d = getPlantDef(o.species);
          extras.gw_species = o.species;
          if (d?.botanical) extras.gw_botanical = d.botanical;
        }
        if (o.type === 'item') extras.gw_item = o.item;
      }
    } else if (node.name === 'terrain') {
      col = 'Terrain';
      label = 'Terrain';
    } else if (node.name === 'grass-field' && includeGrass) {
      col = 'Terrain';
      label = 'Grass';
    }
    if (!col || !node.visible) {
      design.remove(node);
      continue;
    }
    node.name = unique(label);
    node.userData = { ...extras, gw_category: col };
    // readable part and material names in Blender's outliner instead of Mesh_146 / Material_0
    node.traverse((c) => {
      if (c === node) return;
      c.name = `${node.name} · ${c.name || ((c as THREE.Mesh).isMesh ? 'part' : 'group')}`;
      const m = c as THREE.Mesh;
      if (!m.isMesh) return;
      for (const mat of Array.isArray(m.material) ? m.material : [m.material]) {
        if (!mat.name) mat.name = (mat.userData?.matId as string | undefined) ?? `${label} material`;
      }
    });
    counts[col] = (counts[col] ?? 0) + 1;
  }
  const s = project.site;
  return { wrapper, counts, cx: s.x + s.width / 2, cy: s.y + s.depth / 2 };
}

async function imageBytes(src: string): Promise<{ bytes: Uint8Array; ext: string; w: number; h: number } | null> {
  const img = new Image();
  img.crossOrigin = 'anonymous';
  img.src = src;
  try {
    await img.decode();
  } catch {
    return null;
  }
  let blob: Blob | null = null;
  try {
    const r = await fetch(src);
    if (r.ok) blob = await r.blob();
  } catch {
    blob = null;
  }
  let ext = blob?.type === 'image/png' ? 'png' : blob?.type === 'image/jpeg' ? 'jpg' : '';
  if (!blob || !ext) {
    // unknown or unfetchable format: re-encode through a canvas
    const c = document.createElement('canvas');
    c.width = img.naturalWidth;
    c.height = img.naturalHeight;
    c.getContext('2d')!.drawImage(img, 0, 0);
    blob = await new Promise<Blob | null>((res) => c.toBlob(res, 'image/jpeg', 0.92));
    ext = 'jpg';
    if (!blob) return null;
  }
  return { bytes: new Uint8Array(await blob.arrayBuffer()), ext, w: img.naturalWidth, h: img.naturalHeight };
}

export interface BlenderExportOptions {
  /** include the instanced lawn grass blades (large; Blender users usually add their own) */
  includeGrass?: boolean;
}

/** Build the "Export for Blender" ZIP. Returns the bytes and a summary (used by the MCP tool). */
export async function buildBlenderPackage(opts: BlenderExportOptions = {}) {
  if (!viewport) throw new Error('Open the 3D view first.');
  const project = store.get().project;
  const name = safeName(project.name);
  const { wrapper, counts, cx, cy } = blenderRoot(project, !!opts.includeGrass);
  const glb = (await new GLTFExporter().parseAsync(wrapper, { binary: true, onlyVisible: true })) as ArrayBuffer;

  // three world (x, up, -north) -> Blender (east, north, up), centered like the GLB
  const toBlender = (v: [number, number, number] | THREE.Vector3) => {
    const [x, y, z] = Array.isArray(v) ? v : [v.x, v.y, v.z];
    return [r4(x - cx), r4(-z - cy), r4(y)];
  };

  const env = project.env;
  const sunState = computeSun(env, project.site);
  const a = sunState.azimuth + ((project.site.north ?? 0) * Math.PI) / 180;
  const sunDir = [Math.sin(a) * Math.cos(sunState.elevation), Math.cos(a) * Math.cos(sunState.elevation), Math.sin(sunState.elevation)].map(r4);

  // `auto` marks the street-side "Property Approach" view Property Capture adds on its own, so the .blend can
  // open on a view the designer saved (or on an overview of the design) instead.
  const cameras = project.cameras.map((c) => ({ name: c.name, position: toBlender(c.position), target: toBlender(c.target), fov: c.fov, time: c.time ?? null, date: c.sunDate ?? null, auto: c.id === 'property-approach' }));
  if (!cameras.length) {
    const c = viewport.getCamera();
    cameras.push({ name: 'Current view', position: toBlender(c.position), target: toBlender(c.target), fov: c.fov, time: null, date: null, auto: true });
  }

  const lights = viewport.sync.lights.map((L) => {
    const o = project.objects.find((x) => x.id === L.id);
    return {
      name: o ? labelFor(o) : 'Light',
      kind: L.kind,
      position: toBlender(L.pos),
      target: L.target ? toBlender(L.target) : null,
      color: [r4(L.color.r), r4(L.color.g), r4(L.color.b)],
      intensity: r4(L.intensity),
      distance: r4(L.distance),
      angle: r4(L.angle),
      penumbra: r4(L.penumbra),
    };
  });

  const files: Zippable = {};
  let aerial: Record<string, unknown> | null = null;
  const bg = project.background;
  if (bg?.image) {
    const img = await imageBytes(bg.image);
    if (img) {
      const file = `aerial.${img.ext}`;
      files[file] = [img.bytes, { level: 0 }];
      // plan placement: top-left corner at (bg.x, bg.y), rotated clockwise by bg.rotation, rows going south
      aerial = {
        file,
        top_left: [r4(bg.x - cx), r4(bg.y - cy)],
        width_m: r4(img.w * bg.scale),
        height_m: r4(img.h * bg.scale),
        rotation_deg: bg.rotation,
        opacity: Math.max(0.2, bg.opacity),
        drape: bg.show3d && bg.visible,
        source: bg.source ?? null,
      };
    }
  }

  const scene = {
    format: 'landscapelogics-blender',
    version: 1,
    project: project.name,
    blend_name: name,
    exported: new Date().toISOString(),
    units: project.units,
    origin_note: 'Blender origin = site center. Blender x = plan x - site_center[0] (east), y = plan y - site_center[1] (north), z = height (m).',
    site_center: [r4(cx), r4(cy)],
    site: { width: project.site.width, depth: project.site.depth, north_deg: project.site.north, lat: project.site.lat, lon: project.site.lon, address: project.site.address || project.info.address || '' },
    sun: { direction: sunDir, elevation_deg: r4((sunState.elevation * 180) / Math.PI), azimuth_deg: r4((sunState.azimuth * 180) / Math.PI), time: env.time, date: env.date, real_sun: env.realSun, sky: env.sky, night: r4(sunState.night) },
    cameras,
    lights,
    lights_on: sunState.night > 0.3 || env.lightsOn,
    aerial,
    collections: counts,
  };

  const exec = { os: 3, attrs: (0o100755 << 16) >>> 0 } as const;
  files['design.glb'] = new Uint8Array(glb);
  files['scene.json'] = strToU8(JSON.stringify(scene, null, 2));
  files['build_blend.py'] = strToU8(buildBlendPy);
  files['README.txt'] = strToU8(readme.replaceAll('{{NAME}}', name));
  files['Build-Blend-File.command'] = [strToU8(macCommand), exec];
  files['Build-Blend-File.bat'] = strToU8(winBat.replace(/\r?\n/g, '\r\n'));
  const zip = zipSync({ [`${name}-blender`]: files }, { level: 6 });
  return { zip, filename: `${name}-blender.zip`, summary: { glb_bytes: glb.byteLength, collections: counts, cameras: cameras.length, lights: lights.length, aerial: !!aerial } };
}

export async function exportForBlender(opts: BlenderExportOptions = {}) {
  const { zip, filename, summary } = await buildBlenderPackage(opts);
  downloadBlob(new Blob([zip as BlobPart], { type: 'application/zip' }), filename);
  return { filename, ...summary };
}
