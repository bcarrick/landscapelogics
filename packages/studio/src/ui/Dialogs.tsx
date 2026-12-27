// Modal dialogs.
import React, { Fragment, useEffect, useState } from 'react';
import { Check, Palette, SlidersHorizontal, Building2, Layers, Plug, ShieldCheck, Trash2 } from 'lucide-react';
import { DesignLibraryDialog } from './DesignLibraryDialog';
import { studioThemes } from '../app/themes';
import { useSelectedStudioTheme } from './useStudioTheme';
import { store, useStore, addObjects } from '../app/store';
import { startNewProject, saveNow, type UnsavedActionKind } from '../app/commands';
import { DEFAULT_NEW_PROJECT_NAME, resolvedNewProjectName } from '../app/projectCardAddress';
import { Dialog, Disclosure, EmptyState, Row, Button, LengthInput, SearchInput, Segmented, SpringPill, TextInput, Select, Toggle, ViewTransition, Kbd, cx } from './kit';
import { FT, fmtLen, parseLength, getUnits } from '../lib/units';
import { geocode, loadGis, IMAGERY_SOURCES, type GeoResult } from '../gis/gis';
import { MediaViewer } from '../presentation/MediaViewer';
import { ChatGPTDialog } from '../agent/AssistantsMenu';
import { ProposalDialog } from '../crm/ProposalDialog';
import { edition } from '@landscapelogics/edition';
import { AutoPopulateDialog } from '../plants/AutoPopulateDialog';
import { SpaceAlongPathDialog } from '../plants/SpaceAlongPathDialog';
import { listClients } from '../crm/clients';
import { defaultProjectCrm, type ClientRecord } from '../crm/types';
import { newPropertyLine } from '../model/defaults';
import { importDXF } from '../construction/dxf';
import { keepSiteFile } from './SiteFilesPanel';
import { VersionHistoryDialog } from './VersionHistory';
import { SyncClashDialog } from './SyncClashDialog';
import { PriceListSettings } from './PriceListSettings';
import { bearingsFileName } from '../cloud/siteFilesModel';
import { pickFile, readFileAsDataURL, startAutosave } from '../app/persistence';
import { tipsEnabled, setTipsEnabled, resetTips, platformKeys, isMacKeys } from './tips';
import { invalidateSnapCache } from '../app/hittest';
import { FEATURES, allFeaturesOn } from '../app/features';
import { featureOn, resetFeatures, setFeature, setFeatures, useFeature } from '../app/featureState';

export function Modal(p: {
  title: string;
  children: React.ReactNode;
  foot?: React.ReactNode;
  wide?: boolean;
  canClose?: boolean;
  onClose: () => void;
}) {
  return (
    <Dialog title={p.title} wide={p.wide} canClose={p.canClose} onClose={p.onClose} foot={p.foot}>
      {p.children}
    </Dialog>
  );
}

export function Dialogs() {
  const d = useStore((s) => s.dialog);
  if (!d) return null;
  const close = () => store.set({ dialog: null });
  switch (d.kind) {
    case 'new-project':
      return <NewProject onClose={close} />;
    case 'config':
      return <Config onClose={close} />;
    case 'help':
      return <Help onClose={close} />;
    case 'media':
      return <MediaViewer onClose={close} />;
    case 'gis':
      return <Gis onClose={close} />;
    case 'bearings':
      return <Bearings onClose={close} />;
    case 'background-scale':
      return <BackgroundScale onClose={close} data={d.data} />;
    case 'dxf-import':
      return <DxfImport onClose={close} />;
    case 'design-library':
      return <DesignLibraryDialog onClose={close} />;
    case 'property-capture':
      return null; // opened by PropertyCaptureHost (src/gis/PropertyCaptureDialog.tsx)
    case 'chatgpt':
      return <ChatGPTDialog onClose={close} />;
    case 'proposal':
      return <ProposalDialog onClose={close} />;
    case 'ai-design':
      return edition.AiDesignDialog ? <edition.AiDesignDialog onClose={close} initialMode={d.data?.mode} /> : null;
    case 'auto-populate':
      return <AutoPopulateDialog objectId={d.data?.objectId} onClose={close} />;
    case 'space-along-path':
      return <SpaceAlongPathDialog objectId={d.data?.objectId} onClose={close} />;
    case 'access':
      return edition.AccessDialog ? <edition.AccessDialog onClose={close} /> : null;
    case 'versions':
      return <VersionHistoryDialog onClose={close} />;
    case 'sync-clash':
      return <SyncClashDialog clash={d.data} onClose={close} />;
    case 'unsaved-changes':
      return <UnsavedChangesDialog onClose={close} data={d.data} />;
  }
  return null;
}

function NewProject({ onClose }: { onClose: () => void }) {
  const [name, setName] = useState('');
  const [units, setUnits] = useState<'imperial' | 'metric'>(store.get().config.units);
  const [w, setW] = useState(80 * FT);
  const [dpt, setD] = useState(120 * FT);
  const [address, setAddress] = useState('');
  const [clients, setClients] = useState<ClientRecord[]>([]);
  const [clientId, setClientId] = useState('');

  useEffect(() => {
    void listClients().then(setClients);
  }, []);

  const pickClient = (id: string) => {
    setClientId(id);
    const cli = clients.find((c) => c.id === id);
    if (cli) {
      if (!name.trim()) setName(`${cli.name} Backyard`);
      if (cli.address && !address) setAddress(cli.address);
    }
  };

  const create = () => {
    const cli = clients.find((c) => c.id === clientId);
    startNewProject(resolvedNewProjectName(name), w / FT, dpt / FT, units);
    store.update(
      (p) => {
        p.info.address = address || cli?.address || '';
        if (cli) {
          p.info.client = cli.name;
          p.info.clientPhone = cli.phone;
          p.info.clientEmail = cli.email;
          p.crm = {
            ...defaultProjectCrm(p.id),
            ...(p.crm ?? {}),
            clientId: cli.id,
            leadSource: cli.leadSource,
            budgetRange: cli.budgetRange,
          };
        }
      },
      { history: false },
    );
    const finalAddr = address || cli?.address || '';
    store.set({ dialog: finalAddr ? { kind: 'gis', data: { address: finalAddr } } : null });
  };

  return (
    <Modal
      title="New project"
      onClose={onClose}
      foot={
        <>
          <Button onClick={onClose}>Cancel</Button>
          <Button variant="primary" onClick={create}>
            Create project
          </Button>
        </>
      }
    >
      {clients.length > 0 && (
        <Row label="Client (optional)">
          <Select
            value={clientId}
            onChange={pickClient}
            options={[{ value: '', label: 'None / enter later' }, ...clients.map((c) => ({ value: c.id, label: c.name }))]}
          />
        </Row>
      )}
      <Row label="Project name">
        <TextInput value={name} onChange={setName} placeholder={DEFAULT_NEW_PROJECT_NAME} autoFocus onEnter={create} />
      </Row>
      <Row label="Units">
        <Segmented
          value={units}
          onChange={(v) => {
            setUnits(v);
            store.set((s) => ({ config: { ...s.config, units: v } }));
          }}
          options={[
            { value: 'imperial', label: 'Feet & inches' },
            { value: 'metric', label: 'Meters' },
          ]}
        />
      </Row>
      <Row label="Lot width">
        <LengthInput value={w} min={3} max={777} onChange={setW} />
      </Row>
      <Row label="Lot depth">
        <LengthInput value={dpt} min={3} max={777} onChange={setD} />
      </Row>
      <Row label="Client address (optional)">
        <TextInput value={address} onChange={setAddress} placeholder="Loads aerial imagery and terrain" onEnter={create} />
      </Row>
    </Modal>
  );
}

type SettingsTabId = 'appearance' | 'general' | 'company' | 'features' | 'integrations';

function LocalAppearanceSettings() {
  const selected = useSelectedStudioTheme();
  return (
    <fieldset className="appearance-settings" aria-describedby="appearance-save-hint">
      <legend>Appearance</legend>
      <p id="appearance-save-hint">Choose a color scheme for this device.</p>
      <div className="theme-grid">
        {studioThemes.map(({ id, name, description }) => (
          <label key={id} className="theme-choice">
            <input
              type="radio"
              name="studio-theme"
              value={id}
              checked={selected === id}
              onChange={() =>
                store.set((state) => ({
                  config: {
                    ...state.config,
                    webTheme: id,
                    webThemeModified: Math.max(Date.now(), state.config.webThemeModified + 1),
                  },
                }))
              }
            />
            <span className="theme-card">
              <span className="theme-preview" data-studio-theme={id} aria-hidden="true">
                <span className="theme-preview-rail"><i /><i /><i /></span>
                <span className="theme-preview-page"><b>Aa</b><i /></span>
              </span>
              <span className="theme-caption">
                <span><strong>{name}</strong><small>{description}</small></span>
                <span className="theme-mark" aria-hidden="true">{selected === id && <Check size={10} strokeWidth={3} />}</span>
              </span>
            </span>
          </label>
        ))}
      </div>
    </fieldset>
  );
}

function Config({ onClose }: { onClose: () => void }) {
  const c = useStore((s) => s.config);
  const estimatesOn = useFeature('estimates');
  const set = (patch: Partial<typeof c>) => store.set((s) => ({ config: { ...s.config, ...patch } }));
  const hasIntegrations = Boolean(edition.MapsKeySettings || (edition.LeadIntakeSettings && estimatesOn) || edition.AIRoutingSettings);

  const tabs: { id: SettingsTabId; label: string; icon: React.ReactNode }[] = [
    { id: 'appearance', label: 'Appearance', icon: <Palette size={15} /> },
    { id: 'general', label: 'Workspace', icon: <SlidersHorizontal size={15} /> },
    { id: 'company', label: 'Company & Pricing', icon: <Building2 size={15} /> },
    { id: 'features', label: 'Features', icon: <Layers size={15} /> },
    ...(hasIntegrations ? [{ id: 'integrations' as const, label: 'Integrations & AI', icon: <Plug size={15} /> }] : []),
  ];
  const [chosenTab, setTab] = useState<SettingsTabId>(tabs[0]?.id ?? 'general');
  const tab = tabs.some((t) => t.id === chosenTab) ? chosenTab : tabs[0].id;

  return (
    <Dialog
      title="Settings"
      icon={<SlidersHorizontal size={15} color="var(--accent-bright)" />}
      size="lg"
      className="settings-modal"
      bodyClassName="settings-modal-body"
      onClose={onClose}
      foot={<Button variant="primary" onClick={onClose}>Done</Button>}
    >
      <div className="settings-shell">
        <nav className="settings-nav" role="tablist" aria-label="Settings categories" aria-orientation="vertical">
          {tabs.map((t) => {
            const active = tab === t.id;
            return (
              <button
                key={t.id}
                type="button"
                role="tab"
                aria-selected={active}
                className={cx('settings-nav-item', active && 'active')}
                onClick={() => setTab(t.id)}
              >
                {active && <SpringPill layoutId="settings-nav-pill" variant="soft" />}
                {t.icon}
                <span>{t.label}</span>
              </button>
            );
          })}
          {edition.AccessDialog && (
            <>
              <div className="settings-nav-sep" />
              <button
                type="button"
                className="settings-nav-item"
                onClick={() => store.set({ dialog: { kind: 'access' } })}
              >
                <ShieldCheck size={15} />
                <span>Team access…</span>
              </button>
            </>
          )}
        </nav>

        <div className="settings-pane" role="tabpanel">
          <ViewTransition viewKey={tab} className="settings-pane-inner">
          {tab === 'appearance' && (edition.AppearanceSettings ? <edition.AppearanceSettings /> : <LocalAppearanceSettings />)}

          {tab === 'general' && (
            <>
              <div className="ll-form-group">
                <div className="ll-form-group-head">Drawing &amp; Units</div>
                <Row label="Units">
                  <Segmented
                    layoutId="settings-units-pill"
                    value={c.units}
                    onChange={(v) => {
                      set({ units: v });
                      store.update((p) => void (p.units = v), { history: false });
                    }}
                    options={[
                      { value: 'imperial', label: 'Feet & inches' },
                      { value: 'metric', label: 'Meters' },
                    ]}
                  />
                </Row>
                <Row label="Grid snap">
                  <Select
                    value={String(c.gridSize)}
                    onChange={(v) => set({ gridSize: Number(v) })}
                    options={[
                      { value: String(FT / 2), label: '6 in / 0.15 m' },
                      { value: String(FT), label: '1 ft / 0.3 m' },
                      { value: String(FT * 2), label: '2 ft / 0.6 m' },
                    ]}
                  />
                </Row>
                <Row label="Graphics quality">
                  <Segmented
                    layoutId="settings-quality-pill"
                    value={c.quality}
                    onChange={(v) => set({ quality: v })}
                    options={[
                      { value: 'low', label: 'Low' },
                      { value: 'medium', label: 'Medium' },
                      { value: 'high', label: 'High' },
                      { value: 'ultra', label: 'Ultra' },
                    ]}
                  />
                </Row>
              </div>

              <div className="ll-form-group">
                <div className="ll-form-group-head">Navigation &amp; Guidance</div>
                <Row label="Walk speed">
                  <Segmented
                    layoutId="settings-walk-pill"
                    value={String(c.walkSpeed)}
                    onChange={(v) => set({ walkSpeed: Number(v) })}
                    options={[
                      { value: '0.8', label: 'Slow' },
                      { value: '1.4', label: 'Normal' },
                      { value: '2.4', label: 'Fast' },
                    ]}
                  />
                </Row>
                <Row label="Invert zoom">
                  <Toggle value={c.invertZoom} onChange={(v) => set({ invertZoom: v })} />
                </Row>
                <Row label="Drag to pan the plan">
                  <Toggle value={c.dragPans !== false} onChange={(v) => set({ dragPans: v })} />
                </Row>
                <TipSettings />
                <Row label="Backup snapshot every">
                  <Select
                    value={String(c.autosaveMinutes)}
                    onChange={(v) => {
                      set({ autosaveMinutes: Number(v) });
                      setTimeout(startAutosave, 0);
                    }}
                    options={[1, 5, 10, 15, 30, 60].map((n) => ({ value: String(n), label: `${n} min` }))}
                  />
                </Row>
              </div>
            </>
          )}

          {tab === 'company' && (
            <>
              <div className="ll-form-group">
                <div className="ll-form-group-head">Company &amp; Proposals</div>
                <div className="settings-hint">Shown on branded client proposal PDFs, construction title blocks, and homeowner share links.</div>
                <Row label="Company">
                  <TextInput value={c.company} onChange={(v) => set({ company: v })} placeholder="Your landscaping company" />
                </Row>
                <Row label="Designer">
                  <TextInput value={c.designer} onChange={(v) => set({ designer: v })} placeholder="Your name" />
                </Row>
                <Row label="Company logo">
                  <span className="btn-row" style={{ alignItems: 'center' }}>
                    {c.logo && <img src={c.logo} alt="Company logo preview" height={28} style={{ borderRadius: 4, maxWidth: 110, objectFit: 'contain' }} />}
                    <Button
                      small
                      onClick={async () => {
                        const f = await pickFile('image/*');
                        if (f) set({ logo: await readFileAsDataURL(f) });
                      }}
                    >
                      {c.logo ? 'Replace logo' : 'Choose image'}
                    </Button>
                    {c.logo && (
                      <Button small variant="ghost" icon={<Trash2 size={12} />} onClick={() => set({ logo: undefined })}>
                        Remove
                      </Button>
                    )}
                  </span>
                </Row>
              </div>
              {estimatesOn && <PriceListSettings />}
            </>
          )}

          {tab === 'features' && <FeatureSettings />}

          {tab === 'integrations' && (
            <>
              {edition.MapsKeySettings && <div className="ll-form-group"><edition.MapsKeySettings /></div>}
              {edition.LeadIntakeSettings && estimatesOn && <div className="ll-form-group"><edition.LeadIntakeSettings /></div>}
              {edition.AIRoutingSettings && <edition.AIRoutingSettings />}
            </>
          )}
          </ViewTransition>
        </div>
      </div>
    </Dialog>
  );
}

function Help({ onClose }: { onClose: () => void }) {
  const [q, setQ] = useState('');
  const rows: [string, string][] = [
    ['Tab', 'Cycle Plan / Split / 3D views'],
    ['V', 'Select and move'],
    ['C / Shift+C', 'Cycle overlapping layers in 2D'],
    ['Alt + Click', 'Cycle layer under cursor immediately'],
    [`${platformKeys('Mod+Z')} / ${platformKeys(isMacKeys ? 'Mod+Shift+Z' : 'Mod+Y')}`, 'Undo / redo'],
    [platformKeys('Mod+S'), 'Save now'],
    [platformKeys('Mod+N'), 'New project'],
    [platformKeys('Mod+O'), 'All projects (Home)'],
    [`${platformKeys('Mod+C')} / ${platformKeys('Mod+V')} / ${platformKeys('Mod+D')}`, 'Copy / paste / duplicate'],
    ['Delete', 'Delete selection or selected point'],
    ['R / Shift+R', 'Rotate 15°'],
    ['[ / ]', 'Rotate while placing plants or objects'],
    ['Arrows', 'Nudge (Shift = 10×, Alt = 1")'],
    [platformKeys('Mod+G'), 'Group (Shift = ungroup)'],
    ['H', 'Hide selection'],
    ['F', 'Fit plan to site'],
    ['M', 'Measure distance & elevation'],
    ['G', 'Toggle grid snap'],
    [`${platformKeys('Mod+W')} / ${platformKeys('Mod+F')}`, 'Walk / fly in 3D'],
    ['Drag', 'Pan the plan (on empty space or an unselected object)'],
    ['Drag a selected object', 'Move it'],
    ['Shift + drag', 'Box select in 2D'],
    ['Space / middle / right drag', 'Pan, even over a selected object'],
    ['Two-finger scroll', 'Pan (trackpad); mouse wheel zooms'],
    ['Enter / Esc', 'Finish drawing / cancel active tool or dialog'],
    ['Shift while drawing', 'Lock to 15° angles'],
    ['Alt while drawing', 'Turn snapping off'],
    ['F7', 'Settings'],
  ];
  const ql = q.trim().toLowerCase();
  const filtered = ql ? rows.filter(([k, v]) => k.toLowerCase().includes(ql) || v.toLowerCase().includes(ql)) : rows;
  return (
    <Modal title="Keyboard shortcuts" onClose={onClose}>
      <SearchInput value={q} onChange={setQ} placeholder="Filter shortcuts…" autoFocus />
      {filtered.length === 0 ? (
        <EmptyState title="No matching shortcuts" text={`Nothing matched “${q}”.`} />
      ) : (
        filtered.map(([k, v]) => (
          <Row key={k} label={v}>
            <Kbd>{k}</Kbd>
          </Row>
        ))
      )}
      <div className="tip">While drawing, type a length such as 12&apos;6&quot; or 3.5m and press Enter to place the next point exactly. Add an angle with &lt;, for example 10&apos;&lt;45.</div>
    </Modal>
  );
}

function Gis({ onClose }: { onClose: () => void }) {
  const init = (store.get().dialog?.data as any)?.address ?? store.get().project.info.address ?? '';
  const [q, setQ] = useState<string>(init);
  const [results, setResults] = useState<GeoResult[]>([]);
  const [pick, setPick] = useState<GeoResult | null>(null);
  const [busy, setBusy] = useState('');
  const [opts, setOpts] = useState({ imagery: true, source: 'esri', terrain: true, buildings: true });
  const search = async () => {
    setBusy('Searching…');
    try {
      const r = await geocode(q);
      setResults(r);
      setPick(r[0] ?? null);
      setBusy(r.length ? '' : 'No matches found.');
    } catch (e) {
      setBusy((e as Error).message);
    }
  };
  const apply = async () => {
    if (!pick) return;
    try {
      const patch = await loadGis(store.get().project, pick, opts, setBusy);
      const { houses, ...rest } = patch;
      store.update((p) => {
        Object.assign(p, rest);
        p.info.address = p.info.address || pick.label;
      });
      if (houses.length) addObjects(houses, false);
      store.toast(`Lot loaded${houses.length ? ` with ${houses.length} building footprint${houses.length > 1 ? 's' : ''}` : ''}`, 'success');
      onClose();
    } catch (e) {
      setBusy('Failed: ' + (e as Error).message);
    }
  };
  return (
    <Modal
      title="Design on the client's lot (GIS)"
      onClose={onClose}
      foot={
        <>
          <Button onClick={onClose}>Cancel</Button>
          <Button variant="primary" disabled={!pick || busy.endsWith('…')} onClick={apply}>
            Load lot
          </Button>
        </>
      }
    >
      <div className="tip">
        The address is sent to OpenStreetMap to find the location. Imagery, elevation (open terrain tiles) and building footprints (OpenStreetMap) are downloaded and placed to scale. Parcel lines aren't available from free sources: trace them over the aerial with the property line tool.
      </div>
      <Row label="Address">
        <span className="btn-row" style={{ width: '100%', flexWrap: 'nowrap' }}>
          <TextInput value={q} onChange={setQ} placeholder="Street, city, state" />
          <Button onClick={search}>Find</Button>
        </span>
      </Row>
      {results.length > 0 && (
        <Row label="Match">
          <Select value={String(results.indexOf(pick!))} onChange={(v) => setPick(results[Number(v)])} options={results.map((r, i) => ({ value: String(i), label: r.label.slice(0, 90) }))} />
        </Row>
      )}
      <Row label="Aerial imagery">
        <Toggle value={opts.imagery} onChange={(v) => setOpts({ ...opts, imagery: v })} />
      </Row>
      {opts.imagery && (
        <Row label="Imagery source">
          <Select value={opts.source} onChange={(v) => setOpts({ ...opts, source: v })} options={IMAGERY_SOURCES.map((s) => ({ value: s.id, label: s.label }))} />
        </Row>
      )}
      <Row label="3D terrain">
        <Toggle value={opts.terrain} onChange={(v) => setOpts({ ...opts, terrain: v })} />
      </Row>
      <Row label="Building footprints">
        <Toggle value={opts.buildings} onChange={(v) => setOpts({ ...opts, buildings: v })} />
      </Row>
      {busy && <div className="panel-sub" style={{ padding: 0 }}>{busy}</div>}
    </Modal>
  );
}

function Bearings({ onClose }: { onClose: () => void }) {
  const [text, setText] = useState("N 90°00'00\" E 80'\nS 0°00'00\" E 120'\nS 90°00'00\" W 80'\nN 0°00'00\" W 120'");
  const [err, setErr] = useState('');
  const apply = () => {
    const s = store.get().project.site;
    let x = s.x,
      y = s.y + s.depth;
    const pts = [{ x, y }];
    for (const line of text.split('\n').map((l) => l.trim()).filter(Boolean)) {
      const m = line.match(/^([NS])\s*(\d+(?:\.\d+)?)[°\s]*(?:(\d+)['\s]*)?(?:(\d+(?:\.\d+)?)["\s]*)?\s*([EW])\s+(.+)$/i);
      if (!m) return setErr('Could not read: ' + line);
      const deg = Number(m[2]) + Number(m[3] ?? 0) / 60 + Number(m[4] ?? 0) / 3600;
      const L = parseLength(m[6], getUnits());
      if (L === null) return setErr('Bad distance: ' + m[6]);
      const ns = m[1].toUpperCase() === 'N' ? 1 : -1,
        ew = m[5].toUpperCase() === 'E' ? 1 : -1;
      const a = (deg * Math.PI) / 180;
      x += Math.sin(a) * L * ew;
      y += Math.cos(a) * L * ns;
      pts.push({ x, y });
    }
    const closed = Math.hypot(pts[0].x - x, pts[0].y - y) < 0.05;
    if (closed) pts.pop();
    addObjects([newPropertyLine(pts, closed)]);
    keepSiteFile('bearings', new Blob([text.trim() + '\n'], { type: 'text/plain' }), bearingsFileName(), closed ? `Closed property line, ${pts.length} corners` : `Property line, ${pts.length} points (does not close)`);
    store.toast(closed ? 'Property line closed' : `Property line does not close by ${fmtLen(Math.hypot(pts[0].x - x, pts[0].y - y))}`, closed ? 'success' : 'error');
    onClose();
  };
  return (
    <Modal title="Property line from bearings & distances" onClose={onClose} foot={<Button variant="primary" onClick={apply}>Create property line</Button>}>
      <div className="panel-sub" style={{ padding: 0 }}>
        One course per line, starting at the site's back-left corner. Example: <code>N 45°30'00" E 102.5'</code>
      </div>
      <TextInput multiline value={text} onChange={setText} />
      {err && <div className="warn">{err}</div>}
    </Modal>
  );
}

function BackgroundScale({ onClose, data }: { onClose: () => void; data: { a: { x: number; y: number }; b: { x: number; y: number } } }) {
  const measured = Math.hypot(data.b.x - data.a.x, data.b.y - data.a.y);
  const [real, setReal] = useState(measured);
  const apply = () => {
    const f = real / measured;
    store.update((p) => {
      const bg = p.background;
      if (!bg) return;
      // scale about point a
      bg.x = data.a.x + (bg.x - data.a.x) * f;
      bg.y = data.a.y + (bg.y - data.a.y) * f;
      bg.scale *= f;
    });
    onClose();
  };
  return (
    <Modal title="Scale background image" onClose={onClose} foot={<Button variant="primary" onClick={apply}>Apply scale</Button>}>
      <Row label="Measured">
        <span>{fmtLen(measured)}</span>
      </Row>
      <Row label="Real distance">
        <LengthInput value={real} min={0.01} onChange={setReal} />
      </Row>
    </Modal>
  );
}

function DxfImport({ onClose }: { onClose: () => void }) {
  const [units, setUnits] = useState<'in' | 'ft' | 'm' | 'mm'>('ft');
  const [as, setAs] = useState<'markup' | 'hardscape'>('markup');
  const go = async () => {
    const f = await pickFile('.dxf');
    if (!f) return;
    const s = store.get().project.site;
    try {
      const objs = importDXF(await f.text(), { units, as, layer: 'notes', center: { x: s.x + s.width / 2, y: s.y + s.depth / 2 } });
      addObjects(objs, false);
      invalidateSnapCache();
      store.toast(`Imported ${objs.length} DXF entities`, 'success');
      keepSiteFile('dxf', f, f.name, `${objs.length} entities, ${units}, as ${as === 'markup' ? 'linework' : 'hardscape'}`);
      onClose();
    } catch (e) {
      store.toast('DXF import failed: ' + (e as Error).message, 'error');
    }
  };
  return (
    <Modal title="Import AutoCAD DXF" onClose={onClose} foot={<Button variant="primary" onClick={go}>Choose DXF file…</Button>}>
      <Row label="Drawing units">
        <Segmented value={units} onChange={setUnits} options={[{ value: 'in', label: 'Inches' }, { value: 'ft', label: 'Feet' }, { value: 'm', label: 'Meters' }, { value: 'mm', label: 'mm' }]} />
      </Row>
      <Row label="Import as">
        <Segmented value={as} onChange={setAs} options={[{ value: 'markup', label: 'Linework (traceable)' }, { value: 'hardscape', label: 'Closed shapes → hardscape' }]} />
      </Row>
      <div className="tip">DWG files must be saved as DXF first (AutoCAD: Save As → DXF).</div>
    </Modal>
  );
}

function UnsavedChangesDialog({
  onClose,
  data,
}: {
  onClose: () => void;
  data?: { action?: UnsavedActionKind; proceed?: () => void | Promise<void> };
}) {
  const name = useStore((s) => s.project.name) || 'Untitled';
  const [saving, setSaving] = useState(false);
  const action = data?.action ?? 'close-app';
  const verb =
    action === 'close-app'
      ? 'closing Landscape Logics'
      : action === 'go-home'
        ? 'returning to Home'
        : action === 'new-project'
          ? 'starting a new project'
          : 'opening another project';
  const saveLabel = action === 'close-app' ? 'Save & Close' : 'Save & Continue';
  const discardLabel = action === 'close-app' ? "Don't Save & Close" : "Don't Save";

  const handleSave = async () => {
    if (saving) return;
    setSaving(true);
    const ok = await saveNow();
    setSaving(false);
    if (!ok) return;
    onClose();
    await data?.proceed?.();
  };

  const handleDiscard = async () => {
    if (saving) return;
    store.set({ dirty: false });
    onClose();
    await data?.proceed?.();
  };

  return (
    <Modal
      title="Unsaved changes"
      onClose={onClose}
      foot={
        <>
          <Button variant="danger" disabled={saving} onClick={handleDiscard}>
            {discardLabel}
          </Button>
          <span className="grow" />
          <Button disabled={saving} onClick={onClose}>
            Cancel
          </Button>
          <Button variant="primary" disabled={saving} onClick={handleSave}>
            {saving ? 'Saving…' : saveLabel}
          </Button>
        </>
      }
    >
      <p style={{ margin: '2px 0 6px', fontSize: 13.5, lineHeight: 1.5 }}>
        Do you want to save your changes to <strong>{name}</strong> before {verb}?
      </p>
      <div className="tip">If you choose Don&apos;t Save, any changes made since your last save will be lost.</div>
    </Modal>
  );
}

/** Settings → Features: switch feature groups on or off so menus, toolbars and panels only show what is used. */
function FeatureSettings() {
  const flags = useStore((s) => s.config.features);
  // Field visits only exist in editions that ship the Field app or its inbox.
  const shown = FEATURES.filter((f) => f.id !== 'fieldVisits' || edition.fieldApp || edition.fieldVisits);
  const on = shown.filter((f) => featureOn(flags, f.id)).length;
  const core = shown.filter((f) => featureOn({}, f.id));
  const specialist = shown.filter((f) => !featureOn({}, f.id));
  const specialistOn = specialist.filter((f) => featureOn(flags, f.id)).length;
  return (
    <>
      <div className="ll-form-group">
        <div className="ll-form-group-head">
          <span>Core Workspace Features</span>
          <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
            <span className="settings-group-note tabular-nums">
              {on} of {shown.length} on
            </span>
            <Button small onClick={() => setFeatures(allFeaturesOn())}>
              Show all
            </Button>
            <Button small onClick={resetFeatures}>
              Defaults
            </Button>
          </div>
        </div>
        <div className="settings-hint">Turn off what you don&apos;t use to hide its buttons and panels. Your projects keep all their data.</div>
        {core.map((f) => (
          <label key={f.id} className="feature-row">
            <span className="feature-text">
              <span className="feature-label">{f.label}</span>
              <span className="feature-desc">{f.description}</span>
            </span>
            <Toggle value={featureOn(flags, f.id)} onChange={(v) => setFeature(f.id, v)} />
          </label>
        ))}
      </div>
      {specialist.length > 0 && (
        <Disclosure
          title="Specialist Tools"
          summary={`${specialistOn} of ${specialist.length} active`}
          defaultOpen={specialistOn > 0}
        >
          <div className="settings-hint">Off by default until you need construction sheets, site compliance, or advanced camera tools.</div>
          {specialist.map((f) => (
            <label key={f.id} className="feature-row">
              <span className="feature-text">
                <span className="feature-label">{f.label}</span>
                <span className="feature-desc">{f.description}</span>
              </span>
              <Toggle value={featureOn(flags, f.id)} onChange={(v) => setFeature(f.id, v)} />
            </label>
          ))}
        </Disclosure>
      )}
    </>
  );
}

/** Settings row: show first-use tool tips, and bring back the ones already seen. */
function TipSettings() {
  const [on, setOn] = useState(tipsEnabled());
  return (
    <Row label="Tool tips" hint="A short tip the first time you use each tool">
      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
        <Toggle
          value={on}
          onChange={(v) => {
            setTipsEnabled(v);
            setOn(v);
          }}
        />
        <Button
          small
          onClick={() => {
            resetTips();
            setOn(true);
            store.toast('Tips will show again the next time you use each tool', 'success');
          }}
        >
          Show all tips again
        </Button>
      </div>
    </Row>
  );
}
