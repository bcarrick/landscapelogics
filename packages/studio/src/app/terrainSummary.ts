// Terrain panel summary: GIS/3DEP elevation is real relief even when the manual slope toggle is off.
import type { TerrainData, Units } from '../model/types';
import { decodeF32 } from '../terrain/terrain';
import { fmtLen } from '../lib/units';

/** Height span of a GIS elevation grid, in meters, or null when there is no usable grid. */
export function gisReliefMeters(gis: TerrainData['gis']): number | null {
  if (!gis?.data || gis.nx < 2 || gis.ny < 2) return null;
  let data: Float32Array;
  try {
    data = decodeF32(gis.data);
  } catch {
    return null;
  }
  if (data.length < gis.nx * gis.ny) return null;
  let lo = Infinity;
  let hi = -Infinity;
  for (let i = 0; i < gis.nx * gis.ny; i++) {
    const v = data[i];
    if (!Number.isFinite(v)) continue;
    if (v < lo) lo = v;
    if (v > hi) hi = v;
  }
  if (!Number.isFinite(lo) || !Number.isFinite(hi)) return null;
  return hi - lo;
}

/** Collapsed Terrain section label: manual slope, else GIS/3DEP relief, else Flat. */
export function terrainPanelSummary(terrain: TerrainData, units?: Units): string {
  if (terrain.slope.enabled) return 'Sloped';
  const relief = gisReliefMeters(terrain.gis);
  if (relief != null && relief >= 0.1) return `${fmtLen(relief, { units, short: true })} relief`;
  if (terrain.gis && relief != null) return 'Flat';
  return 'Flat';
}
