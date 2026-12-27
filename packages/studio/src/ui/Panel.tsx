// Right Mac-style Inspector: Project Settings (Site | Scene | Analysis | Details), Selection Properties, or Present/Construction/Data panels.
// Only the most-used section of each tab starts open; the rest collapse to a one-line summary and remember
// whether you opened them, so the panel stays short.
import { useFeature } from '../app/featureState';
import React, { useEffect, useMemo, useState } from 'react';
import {
  SlidersHorizontal,
  MapPin,
  Camera,
  Image as ImageIcon,
  FileCode,
  Upload,
  Compass,
  Eye,
  EyeOff,
  Lock,
  Unlock,
  X,
  ArrowLeft,
  Calculator,
  FileText,
  Sparkles,
  Ruler,
  ShieldAlert,
  Sun,
  Droplets,
  AlertTriangle,
  CheckCircle2,
  BookOpen,
} from 'lucide-react';
import { store, useStore, addObjects, select, setStage } from '../app/store';
import { startDrawing } from '../app/tools';
import { Section, More, Row, Button, Toggle, Select, Slider, LengthInput, NumberInput, TextInput, Segmented, MaterialField, Empty, ViewTransition, cx } from './kit';
import { Properties } from './Properties';
import { TYPE_LABELS } from '../model/defaults';
import { fmtLen, fmtArea, fmtVolume } from '../lib/units';
import { terrainPanelSummary } from '../app/terrainSummary';
import { computeSiteCompliance } from '../analysis/siteMetrics';
import { computeSunMap, computeDrainage } from '../analysis/siteAnalysis';
import { DEFAULT_SETBACKS } from '../crm/types';
import { DataPanel } from '../data/DataPanel';
import { ConstructionPanel } from '../construction/ConstructionPanel';
import { PresentationPanel } from '../presentation/PresentationPanel';
import { ProjectCrmSection } from '../crm/ProjectCrmSection';
import { edition } from '@landscapelogics/edition';
import { pickFile, readFileAsDataURL } from '../app/persistence';
import { parseSurveyPoints } from '../gis/survey';
import { xlsxSurveyText } from '../gis/xlsx';
import { fmtTime } from './Editor';
import type { Surroundings } from '../model/types';
import { projectPropertyOutline } from '../gis/propertyMap';
import { PropertyMap } from './PropertyMap';
import { CaptureDataSection } from './CaptureDataPanel';
import { SiteFilesSection, importPlotPlanFile, keepSiteFile } from './SiteFilesPanel';

type InspectorTab = 'site' | 'env' | 'analysis' | 'details';
const TAB_KEY = 'groundwork.inspectorTab.v1';

export function Panel() {
  const stage = useStore((s) => s.stage);
  const selection = useStore((s) => s.selection);
  const selCount = selection.length;
  const tool = useStore((s) => s.tool);
  const [savedTab, setTabState] = useState<InspectorTab>(() => (localStorage.getItem(TAB_KEY) as InspectorTab) || 'site');
  const [viewMode, setViewMode] = useState<'selected' | 'project'>('selected');
  const analysis = useFeature('analysis');
  const tab: InspectorTab = savedTab === 'analysis' && !analysis ? 'site' : savedTab;
  const selKey = selection.join(',');
  useEffect(() => {
    if (selCount > 0) setViewMode('selected');
  }, [selKey, selCount]);
  const setTab = (t: InspectorTab) => {
    setTabState(t);
    try {
      localStorage.setItem(TAB_KEY, t);
    } catch {
      /* ignore */
    }
  };

  // Specialized right-drawer modes toggled from the top-right toolbar
  if (stage === 'presentation') {
    return (
      <>
        <div className="panel-title">
          <Sparkles size={15} />
          <span className="grow">Present &amp; Render</span>
          <button className="icon-btn" aria-label="Back to Inspector" title="Back to Inspector" onClick={() => setStage('project')}>
            <X size={15} />
          </button>
        </div>
        <div className="panel-scroll">
          <PresentationPanel />
        </div>
      </>
    );
  }

  if (stage === 'construction') {
    return (
      <>
        <div className="panel-title">
          <FileText size={15} />
          <span className="grow">Construction &amp; Sheets</span>
          <button className="icon-btn" aria-label="Back to Inspector" title="Back to Inspector" onClick={() => setStage('project')}>
            <X size={15} />
          </button>
        </div>
        <div className="panel-scroll">
          <ConstructionPanel />
          {selCount > 0 && <Properties />}
        </div>
      </>
    );
  }

  if (stage === 'data') {
    return (
      <>
        <div className="panel-title">
          <Calculator size={15} />
          <span className="grow">Smart Data &amp; Estimates</span>
          <button className="icon-btn" aria-label="Back to Inspector" title="Back to Inspector" onClick={() => setStage('project')}>
            <X size={15} />
          </button>
        </div>
        <div className="panel-scroll">
          <DataPanel />
        </div>
      </>
    );
  }

  const isTerrainTool =
    tool === 'terrain-raise' ||
    tool === 'terrain-lower' ||
    tool === 'terrain-smooth' ||
    tool === 'terrain-flatten' ||
    tool === 'terrain-paint' ||
    tool === 'terrain-point';

  const showingSelected = selCount > 0 && viewMode === 'selected';

  return (
    <>
      {selCount > 0 && (
        <div className="inspector-mode-bar">
          <button
            className="icon-btn"
            aria-label="Clear selection"
            title="Clear selection"
            onClick={() => store.set({ selection: [], sub: null })}
          >
            <ArrowLeft size={14} />
          </button>
          <div className="grow">
            <Segmented
              layoutId="inspector-mode-pill"
              value={viewMode}
              onChange={setViewMode}
              options={[
                { value: 'selected', label: `Selected (${selCount})` },
                { value: 'project', label: 'Project' },
              ]}
            />
          </div>
        </div>
      )}
      {showingSelected ? (
        <>
          <div className="panel-title">
            <SlidersHorizontal size={15} />
            <span className="grow">Inspector ({selCount} selected)</span>
          </div>
          <div className="panel-scroll">
            {isTerrainTool && <ActiveToolOptions tool={tool} />}
            {tool === 'opening' && <OpeningToolOptions />}
            <Properties />
          </div>
        </>
      ) : (
        <>
          <div className="panel-title">
            <SlidersHorizontal size={15} />
            <span className="grow">Project Settings</span>
          </div>
          <div className="inspector-tabs">
            <Segmented
              layoutId="inspector-tabs-pill"
              value={tab}
              onChange={setTab}
              options={[
                { value: 'site', label: 'Site', title: 'Lot size, imports and terrain' },
                { value: 'env', label: 'Scene', title: 'Time of day, lighting, sky and season' },
                ...(analysis ? [{ value: 'analysis' as const, label: 'Analysis', title: 'Setbacks, sun hours and drainage' }] : []),
                { value: 'details', label: 'Details', title: 'Client, pipeline and the list of objects' },
              ]}
            />
          </div>
          <div className="panel-scroll">
            {isTerrainTool && <ActiveToolOptions tool={tool} />}
            {tool === 'opening' && <OpeningToolOptions />}
            <ViewTransition viewKey={tab}>
              {tab === 'site' && <SiteTab />}
              {tab === 'env' && <EnvironmentTab />}
              {tab === 'analysis' && (
                <>
                  <SiteComplianceSection />
                  <SunDrainageSection />
                </>
              )}
              {tab === 'details' && <DetailsTab />}
            </ViewTransition>
          </div>
        </>
      )}
    </>
  );
}

// ------------------------------------------------------------------ Contextual active-tool options
function ActiveToolOptions({ tool }: { tool: string }) {
  const radius = useStore((s) => s.toolOpts.brushRadius ?? 2);
  const strength = useStore((s) => s.toolOpts.brushStrength ?? 0.5);
  const paintMat = useStore((s) => s.toolOpts.paintMaterial ?? 'mulch-brown');
  const paintErase = useStore((s) => !!s.toolOpts.paintErase);
  const elev = useStore((s) => s.toolOpts.elevation ?? 1);
  const setOpt = (patch: Record<string, any>) => store.set((s) => ({ toolOpts: { ...s.toolOpts, ...patch } }));

  if (tool === 'terrain-point') {
    return (
      <Section title="Elevation point">
        <Row label="New elevation">
          <LengthInput value={elev} onChange={(v) => setOpt({ elevation: v })} />
        </Row>
      </Section>
    );
  }
  return (
    <Section title="Terrain brush">
      <Row label="Brush size">
        <Slider value={radius} min={0.3} max={10} step={0.1} onChange={(v) => setOpt({ brushRadius: v })} format={(x) => fmtLen(x, { short: true })} />
      </Row>
      <Row label="Strength">
        <Slider value={strength} min={0.05} max={1} onChange={(v) => setOpt({ brushStrength: v })} />
      </Row>
      {tool === 'terrain-paint' && (
        <>
          <Row label="Mode">
            <Segmented
              value={paintErase ? 'erase' : 'paint'}
              onChange={(v) => setOpt({ paintErase: v === 'erase' })}
              options={[
                { value: 'paint', label: 'Paint' },
                { value: 'erase', label: 'Erase' },
              ]}
            />
          </Row>
          {!paintErase && (
            <Row label="Cover">
              <MaterialField value={{ id: paintMat }} showAdjust={false} categories={['grass', 'mulch', 'gravel', 'soil', 'sand', 'natural-stone']} onChange={(m) => setOpt({ paintMaterial: m.id })} />
            </Row>
          )}
        </>
      )}
    </Section>
  );
}

function OpeningToolOptions() {
  const kind = useStore((s) => s.toolOpts.openingKind ?? 'window');
  return (
    <Section title="Door / window placement">
      <Row label="Type">
        <Select
          value={kind}
          onChange={(v) => store.set((s) => ({ toolOpts: { ...s.toolOpts, openingKind: v } }))}
          options={[
            { value: 'window', label: 'Window' },
            { value: 'picture', label: 'Picture window' },
            { value: 'door', label: 'Entry door' },
            { value: 'french', label: 'French doors' },
            { value: 'slider', label: 'Sliding glass door' },
            { value: 'garage', label: 'Garage door' },
            { value: 'opening', label: 'Open archway' },
          ]}
        />
      </Row>
      <div className="tip">Click any exterior house wall in 2D or 3D to place this opening.</div>
    </Section>
  );
}

// ------------------------------------------------------------------ Site Tab (Matches Mac Screenshot)
function SiteTab() {
  const p = useStore((s) => s.project);
  const capture = useFeature('propertyCapture');
  const bg = p.background;
  const t = p.terrain;
  const outline = useMemo(() => projectPropertyOutline(p), [p]);
  const up = (fn: (d: typeof p) => void) => store.update(fn as any);

  return (
    <>
      <Section id="site-lot" title="Lot" summary={`${fmtLen(p.site.width)} × ${fmtLen(p.site.depth)}`}>
        <Row label="Width">
          <LengthInput value={p.site.width} min={3} max={777} onChange={(v) => up((d) => void ((d.site.x = -v / 2), (d.site.width = v)))} />
        </Row>
        <Row label="Depth">
          <LengthInput value={p.site.depth} min={3} max={777} onChange={(v) => up((d) => void ((d.site.y = -v / 2), (d.site.depth = v)))} />
        </Row>
        <Row label="North" hint="Which way is north on the plan. Drives sun position and shadows.">
          <NumberInput value={p.site.north} step={5} suffix="°" onChange={(v) => up((d) => void (d.site.north = v))} />
        </Row>
        <Row label="USDA Zone" hint="Filters the plant library to plants that survive here.">
          <Select
            value={String(p.site.zone ?? '')}
            onChange={(v) => up((d) => void (d.site.zone = v ? Number(v) : null))}
            options={[{ value: '', label: 'Not set' }, ...Array.from({ length: 13 }, (_, i) => ({ value: String(i + 1), label: `Zone ${i + 1}` }))]}
          />
        </Row>
        <div className="property-map-block">
          <div className="property-map-heading">Property satellite</div>
          <PropertyMap lat={p.site.lat} lon={p.site.lon} outline={outline} />
        </div>
        <More id="site-lot" label="Units & plan style">
        <Row label="Units">
          <Select
            value={p.units}
            onChange={(v) => {
              const u = v as 'imperial' | 'metric';
              up((d) => void (d.units = u));
              store.set((s) => ({ config: { ...s.config, units: u } }));
            }}
            options={[
              { value: 'imperial', label: 'Feet & inches' },
              { value: 'metric', label: 'Meters' },
            ]}
          />
        </Row>
        <Row label="Plan Style">
          <Segmented
            value={p.planAppearance?.style ?? 'standard'}
            onChange={(v) => up((d) => void (d.planAppearance = { ...(d.planAppearance ?? { style: 'standard' }), style: v as 'standard' | 'cad' | 'color-wash' }))}
            options={[
              { value: 'standard', label: 'Standard' },
              { value: 'cad', label: 'CAD' },
              { value: 'color-wash', label: 'Wash' },
            ]}
          />
        </Row>
        </More>
      </Section>

      <CaptureDataSection />

      <SiteFilesSection />

      <Section id="site-import" title="Bring in site data" summary={bg ? 'Overlay loaded' : undefined}>
        <div className="tile-grid">
        <button className="tile" title="Aerial photo, terrain and building outlines for an address" onClick={() => store.set({ dialog: { kind: 'gis' } })}>
          <MapPin size={16} />
          <span>Load lot</span>
        </button>
        {capture && (
          <button className="tile" title="Full Property Capture: aerials, Street View, house outline and terrain, as a new design" onClick={() => store.set({ dialog: { kind: 'property-capture' } })}>
            <Camera size={16} />
            <span>Capture</span>
          </button>
        )}
        <button
          className="tile"
          title="Trace over a scanned plot plan or survey image"
          onClick={async () => {
            const f = await pickFile('image/*');
            if (f) await importPlotPlanFile(f);
          }}
        >
          <ImageIcon size={16} />
          <span>Plot plan</span>
        </button>
        <button className="tile" title="Design Library: presets, CAD symbols and library packs" onClick={() => store.set({ dialog: { kind: 'design-library' } })}>
          <BookOpen size={16} />
          <span>Library</span>
        </button>
        <button className="tile" title="Import a CAD drawing (.dxf)" onClick={() => store.set({ dialog: { kind: 'dxf-import' } })}>
          <FileCode size={16} />
          <span>DXF</span>
        </button>
        <button
          className="tile"
          title="Survey elevations from a CSV, TSV or Excel file (x, y, elevation)"
          onClick={async () => {
            const f = await pickFile('.csv,.tsv,.txt,.xlsx,text/csv,text/tab-separated-values,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
            if (!f) return;
            let text: string;
            try {
              text = /\.xlsx$/i.test(f.name) ? xlsxSurveyText(new Uint8Array(await f.arrayBuffer())) : await f.text();
            } catch (err) {
              store.toast(err instanceof Error ? err.message : String(err), 'error');
              return;
            }
            const res = parseSurveyPoints(text, store.get().project.units);
            if (!res.points.length) {
              store.toast('No valid (x, y, elevation) rows found in survey file.', 'error');
              return;
            }
            addObjects(res.points);
            store.toast(`Imported ${res.points.length} survey elevation points${res.skipped ? ` (${res.skipped} skipped)` : ''}`, 'success');
            keepSiteFile('survey', f, f.name, `${res.points.length} survey points${res.skipped ? `, ${res.skipped} rows skipped` : ''}`);
          }}
        >
          <Upload size={16} />
          <span>Survey CSV</span>
        </button>
        <button className="tile" title="Draw the property line from bearings and distances" onClick={() => store.set({ dialog: { kind: 'bearings' } })}>
          <Compass size={16} />
          <span>Bearings</span>
        </button>
        </div>

        {bg && (
          <div style={{ marginTop: 6, paddingTop: 8, borderTop: '1px solid var(--border)', display: 'flex', flexDirection: 'column', gap: 6 }}>
            <div style={{ fontSize: 11, fontWeight: 700, color: 'var(--text-2)' }}>Overlay: {bg.source ?? 'Plot plan'}</div>
            <Row label="Visible">
              <Toggle value={bg.visible} onChange={(v) => up((d) => void (d.background!.visible = v))} />
            </Row>
            <Row label="Show in 3D">
              <Toggle value={bg.show3d} onChange={(v) => up((d) => void (d.background!.show3d = v))} />
            </Row>
            <Row label="Opacity">
              <Slider value={bg.opacity} min={0.1} max={1} onChange={(v) => up((d) => void (d.background!.opacity = v))} />
            </Row>
            <Row label="Rotation">
              <NumberInput value={bg.rotation} step={1} suffix="°" onChange={(v) => up((d) => void (d.background!.rotation = v))} />
            </Row>
            <div className="btn-row">
              <Button small icon={<Ruler size={13} />} onClick={() => startDrawing('background-scale', null)}>
                Scale 2 pts
              </Button>
              <Button small variant="danger" onClick={() => up((d) => void (d.background = null))}>
                Remove
              </Button>
            </div>
          </div>
        )}
      </Section>

      <Section id="site-terrain" title="Terrain" defaultOpen={false} summary={terrainPanelSummary(t, p.units)}>
        <Row label="Ground">
          <MaterialField value={t.material} categories={['grass', 'soil', 'sand', 'gravel', 'mulch']} onChange={(m) => up((d) => void (d.terrain.material = m))} showAdjust={false} />
        </Row>
        <Row label="Overall slope">
          <Toggle value={t.slope.enabled} onChange={(v) => up((d) => void (d.terrain.slope.enabled = v))} />
        </Row>
        {t.slope.enabled && (
          <>
            <Row label="Downhill">
              <Select
                value={String(t.slope.angle)}
                onChange={(v) => up((d) => void (d.terrain.slope.angle = Number(v)))}
                options={[
                  { value: '90', label: 'Front (south) low' },
                  { value: '270', label: 'Back (north) low' },
                  { value: '0', label: 'Left (west) low' },
                  { value: '180', label: 'Right (east) low' },
                  { value: '45', label: 'Front-left low' },
                  { value: '135', label: 'Front-right low' },
                ]}
              />
            </Row>
            {t.slope.points.map((pt, i) => (
              <Row key={i} label={i === 0 ? 'Low side' : i === t.slope.points.length - 1 ? 'High side' : `Point ${i + 1}`}>
                <LengthInput value={pt.h} onChange={(v) => up((d) => void (d.terrain.slope.points[i].h = v))} />
              </Row>
            ))}
            <Row label="Transition">
              <Slider value={t.detail} min={0} max={1} onChange={(v) => up((d) => void (d.terrain.detail = v))} format={(v) => (v < 0.3 ? 'linear' : v > 0.7 ? 'smooth' : 'mixed')} />
            </Row>
          </>
        )}
        <CutFill />
        <More id="site-terrain">
        <Row label="Mesh detail">
          <Select
            value={String(t.resolution)}
            onChange={(v) => up((d) => void (d.terrain.resolution = Number(v)))}
            options={[
              { value: '0.25', label: 'Fine (10")' },
              { value: '0.4', label: 'Normal (16")' },
              { value: '0.8', label: 'Coarse (32")' },
            ]}
          />
        </Row>
        <div className="btn-row">
          <Button small className="grow" onClick={() => up((d) => void (d.terrain.sculpt = null))}>
            Clear Sculpting
          </Button>
          <Button small className="grow" onClick={() => up((d) => void (d.terrain.paint = []))}>
            Clear Paint
          </Button>
        </div>
        </More>
      </Section>
    </>
  );
}

function CutFill() {
  useStore((s) => s.project);
  const cf = store.site().terrain.cutFill();
  return (
    <div className="info-grid">
      <span className="info-k">Cut</span>
      <span className="info-v">{fmtVolume(cf.cut)}</span>
      <span className="info-k">Fill</span>
      <span className="info-v">{fmtVolume(cf.fill)}</span>
    </div>
  );
}

// ------------------------------------------------------------------ Environment Tab
function EnvironmentTab() {
  const env = useStore((s) => s.project.env);
  const site = useStore((s) => s.project.site);
  const up = (fn: (d: any) => void, history = true) => store.update(fn, { history });

  return (
    <>
      <Section id="env-sun" title="Sun & Time" summary={fmtTime(env.time)}>
        <div className="btn-row">
          <Button small className="grow" onClick={() => up((d) => void (d.env.time = 13))}>
            Day
          </Button>
          <Button small className="grow" onClick={() => up((d) => void (d.env.time = 19.6))}>
            Dusk
          </Button>
          <Button small className="grow" onClick={() => up((d) => void (d.env.time = 22))}>
            Night
          </Button>
        </div>
        <Row label="Time">
          <Slider value={env.time} min={0} max={24} step={0.1} format={fmtTime} onChange={(v) => up((d) => void (d.env.time = v), false)} />
        </Row>
        <Row label="True sun">
          <Toggle value={env.realSun} onChange={(v) => up((d) => void (d.env.realSun = v))} label={site.lat === null ? 'needs location' : ''} />
        </Row>
        {env.realSun && (
          <Row label="Date">
            <input className="input" type="date" value={env.date} onChange={(e) => up((d) => void (d.env.date = e.target.value))} />
          </Row>
        )}
        {env.realSun && site.lat === null && (
          <Row label="Latitude">
            <NumberInput value={35} onChange={(v) => up((d) => void ((d.site.lat = v), (d.site.lon = d.site.lon ?? -100)))} />
          </Row>
        )}
      </Section>

      <Section id="env-lights" title="Lighting" defaultOpen={false} summary={env.lightsAuto ? 'Auto after sunset' : env.lightsOn ? 'On' : 'Off'}>
        <Row label="Auto lights">
          <Toggle value={env.lightsAuto} onChange={(v) => up((d) => void (d.env.lightsAuto = v))} label="on after sunset" />
        </Row>
        {!env.lightsAuto && (
          <Row label="Lights on">
            <Toggle value={env.lightsOn} onChange={(v) => up((d) => void (d.env.lightsOn = v))} />
          </Row>
        )}
        <Row label="Fire features">
          <Toggle value={env.fireOn} onChange={(v) => up((d) => void (d.env.fireOn = v))} />
        </Row>
      </Section>

      <Section id="env-sky" title="Sky & Season" defaultOpen={false} summary={`${env.sky === 'partly-cloudy' ? 'Partly cloudy' : env.sky === 'overcast' ? 'Overcast' : 'Clear'} · ${env.season[0].toUpperCase()}${env.season.slice(1)}`}>
        <Row label="Sky">
          <Select
            value={env.sky}
            onChange={(v) => up((d) => void (d.env.sky = v))}
            options={[
              { value: 'clear', label: 'Clear' },
              { value: 'partly-cloudy', label: 'Partly cloudy' },
              { value: 'overcast', label: 'Overcast' },
            ]}
          />
        </Row>
        <Row label="Surroundings">
          <Select<Surroundings>
            value={env.surroundings}
            onChange={(v) => up((d) => void (d.env.surroundings = v))}
            options={[
              { value: 'suburban', label: 'Suburban neighborhood' },
              { value: 'forest', label: 'Wooded' },
              { value: 'meadow', label: 'Open meadow' },
              { value: 'mountains', label: 'Mountains' },
              { value: 'desert', label: 'Desert' },
              { value: 'ocean', label: 'Ocean' },
              { value: 'none', label: 'None' },
            ]}
          />
        </Row>
        <Row label="Season">
          <Segmented
            value={env.season}
            onChange={(v) => up((d) => void (d.env.season = v))}
            options={[
              { value: 'spring', label: 'Spring' },
              { value: 'summer', label: 'Summer' },
              { value: 'fall', label: 'Fall' },
              { value: 'winter', label: 'Winter' },
            ]}
          />
        </Row>
        <Row label="Plant growth">
          <Slider
            value={env.plantGrowthYears ?? 0}
            min={0}
            max={20}
            step={1}
            format={(v) => (v === 0 ? 'Mature' : `${v} yr`)}
            onChange={(v) => up((d) => void (d.env.plantGrowthYears = v), false)}
          />
        </Row>
        <More id="env-sky" label="Atmosphere & effects">
        <Row label="Haze">
          <Slider value={env.fog} min={0} max={1} onChange={(v) => up((d) => void (d.env.fog = v), false)} />
        </Row>
        <Row label="Exposure">
          <Slider value={env.exposure} min={0.4} max={2} onChange={(v) => up((d) => void (d.env.exposure = v), false)} />
        </Row>
        <Row label="Snow cover">
          <Slider value={env.snowCover ?? 0} min={0} max={1} step={0.05} format={(v) => `${Math.round(v * 100)}%`} onChange={(v) => up((d) => void (d.env.snowCover = v), false)} />
        </Row>
        <Row label="Ground detail">
          <Slider value={env.groundVariation ?? 0.35} min={0} max={1} step={0.05} format={(v) => `${Math.round(v * 100)}%`} onChange={(v) => up((d) => void (d.env.groundVariation = v), false)} />
        </Row>
        <Row label="360° sky">
          <div style={{ display: 'flex', gap: 6 }}>
            <Button
              small
              onClick={async () => {
                const f = await pickFile('image/*');
                if (!f) return;
                const url = await readFileAsDataURL(f);
                up((d) => void (d.env.importedSky = url));
              }}
            >
              {env.importedSky ? 'Replace…' : 'Import 360°…'}
            </Button>
            {env.importedSky && (
              <Button small onClick={() => up((d) => void (d.env.importedSky = undefined))}>
                Clear
              </Button>
            )}
          </div>
        </Row>
        </More>
      </Section>
    </>
  );
}

// ------------------------------------------------------------------ Details Tab (Client Info + Design Objects List)
function DetailsTab() {
  const p = useStore((s) => s.project);
  const estimates = useFeature('estimates');
  const fieldVisits = useFeature('fieldVisits');
  const objects = p.objects;
  const selection = useStore((s) => s.selection);
  const [query, setQuery] = React.useState('');
  const up = (fn: (d: typeof p) => void) => store.update(fn as any);

  const q = query.trim().toLowerCase();
  const filtered = objects.filter((o) => {
    if (!q) return true;
    const label = (o.name || TYPE_LABELS[o.type] || o.type).toLowerCase();
    return label.includes(q) || o.type.toLowerCase().includes(q) || ('kind' in o && String((o as any).kind).toLowerCase().includes(q));
  });

  return (
    <>
      <Section id="details-client" title="Client & Project" summary={p.info.client || undefined}>
        <Row label="Client">
          <TextInput value={p.info.client} onChange={(v) => up((d) => void (d.info.client = v))} />
        </Row>
        <Row label="Phone">
          <TextInput value={p.info.clientPhone} onChange={(v) => up((d) => void (d.info.clientPhone = v))} />
        </Row>
        <Row label="Email">
          <TextInput value={p.info.clientEmail} onChange={(v) => up((d) => void (d.info.clientEmail = v))} />
        </Row>
        <Row label="Address">
          <TextInput value={p.info.address} onChange={(v) => up((d) => void (d.info.address = v))} />
        </Row>
        <Row label="Designer">
          <TextInput value={p.info.designer} onChange={(v) => up((d) => void (d.info.designer = v))} />
        </Row>
        <Row label="Notes">
          <TextInput multiline value={p.info.notes} onChange={(v) => up((d) => void (d.info.notes = v))} />
        </Row>
      </Section>
      {estimates && <ProjectCrmSection />}
      {fieldVisits && edition.FieldSummariesList && (
        <Section id="details-field-summaries" title="Reviewed field summaries">
          <edition.FieldSummariesList />
        </Section>
      )}


      <Section id="details-objects" title={`Design Objects (${objects.length})`} defaultOpen={false}>
        <TextInput value={query} onChange={setQuery} placeholder="Search objects…" />
        <div style={{ maxHeight: 280, overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: 2, marginTop: 4 }}>
          {filtered.slice(0, 150).map((o) => {
            const active = selection.includes(o.id);
            const label = o.name || `${TYPE_LABELS[o.type] || o.type}${'kind' in o && (o as any).kind ? ` (${(o as any).kind})` : ''}`;
            return (
              <div
                key={o.id}
                role="button"
                tabIndex={0}
                className={cx('list-item', active && 'active')}
                style={{ opacity: o.hidden ? 0.45 : 1 }}
                onClick={() => select([o.id])}
                onKeyDown={(e) => (e.key === 'Enter' || e.key === ' ') && (e.preventDefault(), select([o.id]))}
              >
                <span style={{ flex: 1, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{label}</span>
                <button
                  className="icon-btn"
                  aria-label={o.hidden ? `Show ${label}` : `Hide ${label}`}
                  title={o.hidden ? 'Show object' : 'Hide object'}
                  onClick={(e) => {
                    e.stopPropagation();
                    store.update((d) => {
                      const target = d.objects.find((x) => x.id === o.id);
                      if (target) target.hidden = !target.hidden;
                    });
                  }}
                >
                  {o.hidden ? <EyeOff size={13} /> : <Eye size={13} />}
                </button>
                <button
                  className="icon-btn"
                  aria-label={o.locked ? `Unlock ${label}` : `Lock ${label}`}
                  title={o.locked ? 'Unlock object' : 'Lock object'}
                  onClick={(e) => {
                    e.stopPropagation();
                    store.update((d) => {
                      const target = d.objects.find((x) => x.id === o.id);
                      if (target) target.locked = !target.locked;
                    });
                  }}
                >
                  {o.locked ? <Lock size={13} /> : <Unlock size={13} />}
                </button>
              </div>
            );
          })}
          {filtered.length === 0 && (
            <Empty>
              {objects.length === 0
                ? 'No objects yet. Draw a shape or place a plant from the left sidebar.'
                : `No objects match “${query.trim()}”.`}
            </Empty>
          )}
        </div>
      </Section>
    </>
  );
}

function SiteComplianceSection() {
  const p = useStore((s) => s.project);
  const showSetbacks = useStore((s) => s.showSetbacks);
  const sb = { ...DEFAULT_SETBACKS, ...(p.crm?.setbacks ?? {}) };
  const report = useMemo(() => computeSiteCompliance(p), [p]);

  const setSb = (patch: Partial<typeof sb>) => {
    store.update((d) => {
      if (!d.crm) d.crm = { status: 'designing', revisions: [], activities: [] };
      d.crm.setbacks = { ...DEFAULT_SETBACKS, ...(d.crm.setbacks ?? {}), ...patch };
    });
  };

  const pctBar = Math.min(100, (report.imperviousPct / Math.max(1, report.maxImperviousPct)) * 100);
  const covStatus = report.overImpervious ? 'over' : pctBar >= 85 ? 'warn' : 'ok';

  return (
    <Section id="analysis-compliance" title="Site Compliance & Setbacks">
      <div className="compliance-card">
        <div className="cc-head">
          <span style={{ display: 'flex', alignItems: 'center', gap: 5 }}>
            <ShieldAlert size={13} color={report.overImpervious ? '#ff6b6b' : '#58b368'} />
            Impervious Coverage
          </span>
          <strong className={cx('cc-pct', covStatus)}>
            {report.imperviousPct.toFixed(1)}% / {report.maxImperviousPct}%
          </strong>
        </div>
        <div className="cc-track">
          <div className={cx('cc-fill', covStatus)} style={{ width: `${pctBar}%` }} />
        </div>
        <div className="cc-meta">
          <span>Lot: {fmtArea(report.lotArea)}</span>
          <span className={report.remainingImperviousArea < 0 ? 'cc-over' : ''}>
            {report.remainingImperviousArea >= 0
              ? `${fmtArea(report.remainingImperviousArea)} left`
              : `${fmtArea(-report.remainingImperviousArea)} OVER`}
          </span>
        </div>
        {report.breakdown.length > 0 && (
          <div className="cc-list">
            {report.breakdown.map((b) => (
              <div key={b.label} className="cc-row">
                <span>{b.label}</span>
                <span>{fmtArea(b.area)}</span>
              </div>
            ))}
          </div>
        )}
      </div>

      <Row label="Show 2D Setbacks">
        <Toggle value={showSetbacks} onChange={(v) => store.set({ showSetbacks: v })} />
      </Row>
      <Row label="Max Impervious">
        <NumberInput value={sb.maxImperviousPct} min={10} max={100} step={5} suffix="%" onChange={(v) => setSb({ maxImperviousPct: v })} />
      </Row>
      <Row label="Front Setback">
        <LengthInput value={sb.front} min={0} max={30} onChange={(v) => setSb({ front: v })} />
      </Row>
      <Row label="Rear Setback">
        <LengthInput value={sb.rear} min={0} max={30} onChange={(v) => setSb({ rear: v })} />
      </Row>
      <Row label="Side Setbacks">
        <LengthInput value={sb.side} min={0} max={30} onChange={(v) => setSb({ side: v })} />
      </Row>

      {report.violations.length > 0 ? (
        <div className="issue-list">
          <div className="issue-head warn">
            <AlertTriangle size={12} /> {report.violations.length} Setback Violation{report.violations.length > 1 ? 's' : ''}
          </div>
          {report.violations.map((v) => (
            <button key={v.id} className="issue-item" onClick={() => { select([v.id]); store.set({ showSetbacks: true }); }}>
              <span>{v.label}</span>
              <span className="issue-tag">Select</span>
            </button>
          ))}
        </div>
      ) : (
        <div className="issue-ok">
          <CheckCircle2 size={12} /> All structures inside setback envelope
        </div>
      )}
    </Section>
  );
}

function SunDrainageSection() {
  const p = useStore((s) => s.project);
  const showSun = useStore((s) => s.showSunMap);
  const season = useStore((s) => s.sunMapSeason);
  const showDrain = useStore((s) => s.showDrainage);

  const sunRes = useMemo(() => (showSun ? computeSunMap(p, store.site(), season) : null), [p, showSun, season]);
  const drainRes = useMemo(() => (showDrain ? computeDrainage(p, store.site()) : null), [p, showDrain]);

  return (
    <Section id="analysis-sun" title="Sun-Hours & Drainage">
      <Row label="Sun-Hours Map">
        <Toggle value={showSun} onChange={(v) => store.set({ showSunMap: v })} />
      </Row>
      {showSun && (
        <Row label="Season">
          <Segmented
            value={season}
            onChange={(v) => store.set({ sunMapSeason: v as 'summer' | 'equinox' | 'winter' })}
            options={[
              { value: 'summer', label: 'Summer' },
              { value: 'equinox', label: 'Spring/Fall' },
              { value: 'winter', label: 'Winter' },
            ]}
          />
        </Row>
      )}
      {sunRes && (
        sunRes.conflicts.length > 0 ? (
          <div className="issue-list">
            <div className="issue-head warn">
              <Sun size={12} /> {sunRes.conflicts.length} Plant Sun Conflict{sunRes.conflicts.length > 1 ? 's' : ''}
            </div>
            {sunRes.conflicts.slice(0, 8).map((c) => (
              <button key={c.id} className="issue-item" onClick={() => select([c.id])}>
                <span>{c.label}</span>
                <span className="issue-tag">{c.actualHours.toFixed(1)}h · {c.reason === 'too-shady' ? 'Shady' : 'Sunny'}</span>
              </button>
            ))}
          </div>
        ) : (
          <div className="issue-ok">
            <CheckCircle2 size={12} /> All plants match local sun hours
          </div>
        )
      )}

      <div style={{ height: 4 }} />
      <Row label="Drainage Arrows">
        <Toggle value={showDrain} onChange={(v) => store.set({ showDrainage: v })} />
      </Row>
      {drainRes && (
        <div className="drain-summary">
          <div className="cc-row">
            <span style={{ display: 'flex', alignItems: 'center', gap: 5 }}>
              <Droplets size={12} color="#339af0" /> Max Site Slope
            </span>
            <strong>{drainRes.maxSlopePct.toFixed(1)}%</strong>
          </div>
          {drainRes.foundationWarnings.length > 0 && (
            <div className="issue-head warn" style={{ marginTop: 4 }}>
              <AlertTriangle size={12} /> {drainRes.foundationWarnings.length} edge{drainRes.foundationWarnings.length > 1 ? 's' : ''} sloping toward house
            </div>
          )}
          {drainRes.lowSpots.length > 0 && (
            <div className="issue-head info" style={{ marginTop: 3 }}>
              <Droplets size={12} /> {drainRes.lowSpots.length} potential ponding low spot{drainRes.lowSpots.length > 1 ? 's' : ''}
            </div>
          )}
          {drainRes.foundationWarnings.length === 0 && drainRes.lowSpots.length === 0 && (
            <div className="issue-ok" style={{ marginTop: 4 }}>
              <CheckCircle2 size={12} /> Positive drainage away from house
            </div>
          )}
        </div>
      )}
    </Section>
  );
}
