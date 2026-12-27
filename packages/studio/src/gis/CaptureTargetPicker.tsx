// Aerial map for Property Capture, matching Landscape Logics for Mac's picker: the recorded building outlines
// (USA Structures) with their house numbers over the Esri aerial, the likely house highlighted, and its
// tax-parcel lot lines. Clicking a building picks it; the pick goes to the engine as
// CaptureOptions.targetLat/targetLon, where chooseCaptureTarget snaps it to that outline.

import { useEffect, useMemo, useState } from 'react';
import { RotateCcw } from 'lucide-react';
import { fetchParcelAt, fetchUSAStructuresNear, ParsedAddress, type BuildingRecord } from './publicRecords';

const TILE_URL = 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
const ZOOM = 19;
const VIEW_W = 600;
const VIEW_H = 300;

function project(lat: number, lon: number, z: number): { x: number; y: number } {
  const n = 256 * Math.pow(2, z);
  const s = Math.sin((lat * Math.PI) / 180);
  return {
    x: ((lon + 180) / 360) * n,
    y: (0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI)) * n,
  };
}

function unproject(x: number, y: number, z: number): { lat: number; lon: number } {
  const n = 256 * Math.pow(2, z);
  return {
    lon: (x / n) * 360 - 180,
    lat: (Math.atan(Math.sinh(Math.PI * (1 - (2 * y) / n))) * 180) / Math.PI,
  };
}

/** Whether a [lat, lon] outline contains a point (planar test; fine at house scale). */
export function outlineContains(outline: [number, number][], lat: number, lon: number): boolean {
  let inside = false;
  for (let i = 0, j = outline.length - 1; i < outline.length; j = i++) {
    const [ya, xa] = outline[i];
    const [yb, xb] = outline[j];
    if (ya > lat !== yb > lat && lon < ((xb - xa) * (lat - ya)) / (yb - ya) + xa) inside = !inside;
  }
  return inside;
}

/** The likely house, as Landscape Logics for Mac picks it: the recorded address, else the outline under the
 *  address point, else the nearest outline. */
export function likelyBuilding(buildings: BuildingRecord[], address: string, lat: number, lon: number): BuildingRecord | undefined {
  const want = new ParsedAddress(address);
  const dist = (b: BuildingRecord) => Math.hypot(b.lat - lat, (b.lon - lon) * Math.cos((lat * Math.PI) / 180));
  return (
    (want.number ? buildings.find((b) => b.address && new ParsedAddress(b.address).same(want)) : undefined) ??
    buildings.find((b) => outlineContains(b.outline, lat, lon)) ??
    [...buildings].sort((a, b) => dist(a) - dist(b))[0]
  );
}

export function CaptureTargetPicker(props: {
  lat: number;
  lon: number;
  /** The typed address, to find the house by its recorded number. */
  address: string;
  pick?: { lat: number; lon: number };
  onPick: (pick: { lat: number; lon: number } | undefined) => void;
}) {
  const { lat, lon, address, pick, onPick } = props;
  const [buildings, setBuildings] = useState<BuildingRecord[] | null>(null);
  const [lot, setLot] = useState<[number, number][] | null>(null);

  useEffect(() => {
    let live = true;
    setBuildings(null);
    fetchUSAStructuresNear(lat, lon, 110)
      .then((b) => live && setBuildings(b))
      .catch(() => live && setBuildings([]));
    return () => {
      live = false;
    };
  }, [lat, lon]);

  // The highlighted building: the one under the pick, or the likely house.
  const chosen = useMemo(() => {
    if (!buildings) return undefined;
    if (pick) return buildings.find((b) => outlineContains(b.outline, pick.lat, pick.lon));
    return likelyBuilding(buildings, address, lat, lon);
  }, [buildings, pick, address, lat, lon]);

  useEffect(() => {
    let live = true;
    setLot(null);
    const at = chosen ? { lat: chosen.lat, lon: chosen.lon, county: chosen.county, state: chosen.state } : pick ?? (buildings ? { lat, lon } : null);
    if (!at) return;
    fetchParcelAt(at.lat, at.lon, 'county' in at ? at.county : undefined, 'state' in at ? at.state : undefined)
      .then((p) => live && setLot(p && p.outline.length > 2 ? p.outline : null))
      .catch(() => undefined);
    return () => {
      live = false;
    };
  }, [chosen, pick, buildings, lat, lon]);

  const c = project(lat, lon, ZOOM);
  const x0 = c.x - VIEW_W / 2;
  const y0 = c.y - VIEW_H / 2;
  const px = (la: number, lo: number) => {
    const p = project(la, lo, ZOOM);
    return { x: p.x - x0, y: p.y - y0 };
  };
  const pts = (outline: [number, number][]) =>
    outline
      .map(([la, lo]) => px(la, lo))
      .map((p) => `${p.x.toFixed(1)},${p.y.toFixed(1)}`)
      .join(' ');

  const tiles: Array<{ key: string; src: string; left: number; top: number }> = [];
  const maxTile = Math.pow(2, ZOOM);
  for (let ty = Math.floor(y0 / 256); ty <= Math.floor((y0 + VIEW_H) / 256); ty++) {
    for (let tx = Math.floor(x0 / 256); tx <= Math.floor((x0 + VIEW_W) / 256); tx++) {
      if (ty < 0 || ty >= maxTile) continue;
      const wx = ((tx % maxTile) + maxTile) % maxTile;
      tiles.push({
        key: `${tx}/${ty}`,
        src: TILE_URL.replace('{z}', String(ZOOM)).replace('{y}', String(ty)).replace('{x}', String(wx)),
        left: tx * 256 - x0,
        top: ty * 256 - y0,
      });
    }
  }
  const pickPx = pick ? px(pick.lat, pick.lon) : undefined;
  const addressPx = px(lat, lon);

  const typedNumber = new ParsedAddress(address).number;
  const name = chosen?.address ?? 'the highlighted building';
  const note = !buildings
    ? 'Loading building outlines…'
    : !buildings.length
      ? pick
        ? 'Capturing the building at the red pin.'
        : 'No recorded building outlines here (outside the US?). The capture aims at the address point (red) or the nearest OpenStreetMap building; click the house to aim elsewhere.'
      : pick
        ? chosen
          ? `Capturing ${name}, picked on the map. Click another building to change it.`
          : 'Capturing the building at the red pin.'
        : chosen?.address && typedNumber && new ParsedAddress(chosen.address).same(new ParsedAddress(address))
          ? `${name} matches the address. Click another building if this isn't the house.`
          : `No building here is recorded as ${address.split(',')[0] || 'this address'}. Highlighted: ${name}, nearest to the address point. Click the right house.`;

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 6, flexShrink: 0 }}>
      <div style={{ position: 'relative', width: '100%', height: VIEW_H, overflow: 'hidden', borderRadius: 8, border: '1px solid var(--border)', background: '#7a8a6a' }}>
        <div
          role="button"
          tabIndex={0}
          aria-label="Aerial map: click the house to capture"
          onKeyDown={(e) => {
            if (e.key === 'Enter' || e.key === ' ') {
              e.preventDefault();
              onPick(chosen ? { lat: chosen.lat, lon: chosen.lon } : { lat, lon });
            }
          }}
          onClick={(e) => {
            const r = e.currentTarget.getBoundingClientRect();
            const ll = unproject(x0 + (e.clientX - r.left), y0 + (e.clientY - r.top), ZOOM);
            // A click on a building picks its center, as Landscape Logics for Mac does; elsewhere, the point.
            const b = buildings?.find((bb) => outlineContains(bb.outline, ll.lat, ll.lon));
            onPick(b ? { lat: b.lat, lon: b.lon } : ll);
          }}
          style={{ position: 'absolute', left: '50%', top: 0, width: VIEW_W, height: VIEW_H, marginLeft: -VIEW_W / 2, cursor: 'crosshair' }}
        >
          {tiles.map((t) => (
            <img
              key={t.key}
              src={t.src}
              alt=""
              draggable={false}
              style={{ position: 'absolute', left: t.left, top: t.top, width: 256, height: 256, pointerEvents: 'none', userSelect: 'none' }}
            />
          ))}
          <svg width={VIEW_W} height={VIEW_H} style={{ position: 'absolute', left: 0, top: 0, pointerEvents: 'none' }}>
            {lot && <polygon points={pts(lot)} fill="none" stroke="#ffd43b" strokeWidth={2} strokeDasharray="7 5" opacity={0.95} />}
            {buildings?.map((b, i) => {
              const on = b === chosen;
              return (
                <polygon
                  key={i}
                  points={pts(b.outline)}
                  fill={on ? 'rgba(253,126,20,0.45)' : 'rgba(255,255,255,0.12)'}
                  stroke={on ? '#fd7e14' : 'rgba(255,255,255,0.85)'}
                  strokeWidth={on ? 2.5 : 1}
                />
              );
            })}
            {buildings?.map((b, i) => {
              const n = b.address ? new ParsedAddress(b.address).number : undefined;
              if (!n) return null;
              const p = px(b.lat, b.lon);
              const w = 7 * n.length + 8;
              return (
                <g key={`n${i}`} transform={`translate(${p.x.toFixed(1)},${p.y.toFixed(1)})`}>
                  <rect x={-w / 2} y={-8} width={w} height={16} rx={8} fill="rgba(0,0,0,0.6)" />
                  <text textAnchor="middle" dominantBaseline="central" fontSize={11} fontWeight={700} fill="#fff" fontFamily="system-ui, sans-serif">
                    {n}
                  </text>
                </g>
              );
            })}
            <circle cx={addressPx.x} cy={addressPx.y} r={4.5} fill={pick ? 'rgba(255,255,255,0.4)' : '#e03131'} stroke="#fff" strokeWidth={1.5}>
              <title>Address point</title>
            </circle>
            {pickPx && !chosen && <circle cx={pickPx.x} cy={pickPx.y} r={6} fill="rgba(224,49,49,0.5)" stroke="#e03131" strokeWidth={2} />}
          </svg>
        </div>
        <div style={{ position: 'absolute', right: 6, bottom: 3, fontSize: 9, color: '#fff', textShadow: '0 0 2px #000', pointerEvents: 'none' }}>
          Esri World Imagery · USA Structures{lot ? ' · county parcel' : ''}
        </div>
      </div>
      <div style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: 12 }}>
        <span style={{ opacity: 0.8, flex: 1 }}>{note}</span>
        {pick && (
          <button
            type="button"
            className="icon-btn"
            onClick={() => onPick(undefined)}
            style={{ display: 'inline-flex', alignItems: 'center', gap: 4, width: 'auto', padding: '2px 6px', fontSize: 12, flexShrink: 0 }}
          >
            <RotateCcw size={12} /> Use the address
          </button>
        )}
      </div>
    </div>
  );
}
