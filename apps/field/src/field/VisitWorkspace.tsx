import { Camera, Check, ChevronLeft, Crosshair, Download, FileDown, Footprints, LocateFixed, Map, MapPin, Mic, NotebookPen, Package, PencilLine, Plus, Ruler, Square, Trash2, Undo2 } from 'lucide-react';
import { useEffect, useRef, useState } from 'react';
import { BlobMedia, CameraDialog } from './Capture';
import { FieldMap } from './FieldMap';
import { currentLocation, recentFix, recordMemo } from './device';
import { contains, dimensions, distance, inParcel, kinds, openRing, perimeterStops, selfIntersects, tags, zoneAt, type Fix, type JobPack, type Orientation, type Position, type Tag, type Visit, type Zone, type ZoneKind } from './model';
import { speechReady, transcribe } from './speech';
import { isWalkNote, photoWords, WALK_MIN_SEGMENT_MS, wordsForPhoto } from './walk';
import { distToPolyline } from '@landscapelogics/studio/geom/path';
import { projectPoint } from './model';

type Edit = (change: (visit: Visit) => Visit) => Promise<Visit>;
type Tab = 'map' | 'photos' | 'notes' | 'pack';
type Memo = Awaited<ReturnType<typeof recordMemo>>;
/** A walk and talk in progress: the stretch being recorded now, and one waiting for the photo it goes with. */
interface TalkWalk { id: string; mic?: Memo; started: number; zoneId: string | null; pending?: { audio: Blob; zoneId: string | null } }
interface Props {
  visit: Visit; pack?: JobPack; fix: Fix | null; gpsStatus: string; online: boolean;
  syncLabel: string; busy: string; speech: boolean;
  leave: () => void; edit: Edit; download: () => void; speechDownload: () => void;
  exportZip: () => void; close: () => void; status: (s: string) => void;
}
const wholeSite = '';
const emptyTape = { feet: '', sqFt: '' };
const numberLabel = (n: number) => Math.round(n).toLocaleString();
const tabs = [
  { key: 'map', label: 'Site map', icon: Map },
  { key: 'photos', label: 'Photos', icon: Camera },
  { key: 'notes', label: 'Notes', icon: NotebookPen },
  { key: 'pack', label: 'Job pack', icon: Package },
] as const;
type Draft = { kind: ZoneKind; name: string; points: Position[]; gps: boolean; accuracy?: number };
const newDraft = (kind: ZoneKind, gps = false): Draft => ({ kind, name: '', points: [], gps });
const errorText = (e: unknown) => e instanceof Error ? e.message : String(e);

export function VisitWorkspace({ visit, pack, fix, gpsStatus, online, syncLabel, busy, speech, leave, edit, download, speechDownload, exportZip, close, status }: Props) {
  const [tab, setTab] = useState<Tab>('map');
  const [selected, setSelected] = useState<string | null>(null);
  const [draft, setDraft] = useState<Draft>();
  const [walk, setWalk] = useState(false);
  const [camera, setCamera] = useState(false);
  const [tape, setTape] = useState(emptyTape);
  const [noteText, setNoteText] = useState('');
  const [editingNote, setEditingNote] = useState<string>();
  const [recording, setRecording] = useState(false);
  const [micPending, setMicPending] = useState(false);
  const [transcribing, setTranscribing] = useState<string>();
  const [confirmRemove, setConfirmRemove] = useState(false);
  const [locationPending, setLocationPending] = useState(false);
  const mic = useRef<Memo | undefined>(undefined);
  const talk = useRef<TalkWalk | undefined>(undefined);
  const [talking, setTalking] = useState(false);
  const [talkPhotos, setTalkPhotos] = useState(0);
  const transcriptions = useRef<Promise<void>>(Promise.resolve());
  const alive = useRef(true);
  const gpsDraftTime = useRef(0);
  const zone = visit.zones.find((z) => z.id === selected);
  const stops = perimeterStops(visit.parcel);
  const completed = new Set(visit.photos.flatMap((p) => p.checkpointId ? [p.checkpointId] : []));
  const checkpoint = walk ? stops.find((stop) => !completed.has(stop.id)) : undefined;
  const noteScope = selected ?? null;

  useEffect(() => () => { alive.current = false; mic.current?.stop(); const t = talk.current; talk.current = undefined; t?.mic?.stop(); }, []);
  useEffect(() => {
    if (!fix || !draft?.gps || fix.time <= gpsDraftTime.current) return;
    gpsDraftTime.current = fix.time;
    if (fix.accuracy > 12 || !recentFix(fix) || distance(visit.target, fix.point) > 500) return;
    setDraft((current) => {
      if (!current?.gps || current.points.length >= 400) return current;
      const last = current.points.at(-1);
      if (last && distance(last, fix.point) < Math.max(1.2, Math.min(4, fix.accuracy * 0.4))) return current;
      return { ...current, points: [...current.points, fix.point], accuracy: Math.max(current.accuracy ?? 0, fix.accuracy) };
    });
  }, [fix, draft?.gps, visit.target]);
  useEffect(() => {
    setTape({ feet: zone?.tapeFeet?.toString() ?? '', sqFt: zone?.tapeSqFt?.toString() ?? '' });
    setConfirmRemove(false);
    setEditingNote(undefined);
    setNoteText('');
  }, [zone?.id, zone?.tapeFeet, zone?.tapeSqFt]);

  function mapTap(point: Position) {
    if (draft) {
      if (draft.gps) return;
      const shape = kinds[draft.kind].shape;
      setDraft((current) => {
        if (!current) return current;
        if (shape === 'point') return { ...current, points: [point] };
        const last = current.points.at(-1);
        if (current.points.length >= 400 || (last && distance(last, point) < 0.15)) return current;
        return { ...current, points: [...current.points, point] };
      });
      return;
    }
    const hit = zoneAt(visit.zones, point) ?? visit.zones.find((z) => {
      const shape = kinds[z.kind].shape;
      if (shape === 'point') return distance(z.points[0], point) < 2.2;
      if (shape === 'line') return distToPolyline({ x: 0, y: 0 }, z.points.map((p) => projectPoint(point, p)), false) < 1.8;
      return false;
    });
    setSelected(hit?.id ?? null);
  }

  const save = async (change: (v: Visit) => Visit) => {
    try { return await edit(change); } catch (error) { status(errorText(error)); }
  };

  async function finishZone() {
    if (!draft) return;
    const shape = kinds[draft.kind].shape;
    const points = openRing(draft.points);
    if (shape === 'polygon' && (points.length < 3 || selfIntersects(points) || dimensions(points, true).sqFt < 0.5)) {
      status('Draw a closed area with at least three corners and no crossing sides.');
      return;
    }
    if (shape === 'line' && points.length < 2) { status('Add at least two points to the edge.'); return; }
    if (!points.length) { status('Tap the map to place this pin.'); return; }
    const newZone: Zone = {
      id: crypto.randomUUID(), kind: draft.kind, name: draft.name.trim() || kinds[draft.kind].name,
      points, method: draft.gps ? 'gps' : 'map', traceAccuracyM: draft.accuracy,
    };
    if (await save((v) => ({ ...v, zones: [...v.zones, newZone] }))) {
      setSelected(newZone.id);
      setDraft(undefined);
      status(`${newZone.name} saved on this device.`);
    }
  }

  async function saveTape() {
    if (!zone) return;
    const ft = tape.feet.trim(), sq = tape.sqFt.trim();
    const length = ft ? Number(ft) : undefined, area = sq ? Number(sq) : undefined;
    if ([length, area].some((v) => v !== undefined && (!Number.isFinite(v) || v <= 0))) { status('Enter positive measurements.'); return; }
    if (await save((v) => ({
      ...v, zones: v.zones.map((z) => z.id === zone.id ? { ...z, tapeFeet: length, tapeSqFt: area } : z),
    }))) status('Tape measurements saved.');
  }

  async function removeZone() {
    if (!zone) return;
    if (await save((v) => ({
      ...v, zones: v.zones.filter((z) => z.id !== zone.id),
      notes: v.notes.map((n) => n.zoneId === zone.id ? { ...n, zoneId: null } : n),
      photos: v.photos.map((p) => p.zoneId === zone.id ? { ...p, zoneId: null } : p),
      tasks: v.tasks.reduce<Visit['tasks']>((all, t) => {
        const task = t.zoneId === zone.id ? { ...t, zoneId: null } : t;
        const existing = all.find((x) => x.zoneId === task.zoneId && x.tag === task.tag);
        if (existing) existing.done = existing.done || task.done;
        else all.push({ ...task });
        return all;
      }, []),
    }))) { setSelected(null); status('Zone removed. Its photos, notes and checklist are under Whole property.'); }
  }

  async function savePhoto(blob: Blob, reading: Fix | null, orientation: Orientation) {
    const stamp = Date.now();
    const result = await edit((latest) => {
      const gpsReliable = reading && reading.accuracy <= 25;
      const matches = Boolean(gpsReliable && latest.parcel && inParcel(latest.parcel, reading.point));
      const found = gpsReliable ? zoneAt(latest.zones, reading.point)?.id ?? null : selected;
      return { ...latest, photos: [...latest.photos, {
        id: crypto.randomUUID(), blob, created: stamp, fix: reading, zoneId: found,
        parcelId: latest.parcel?.id ?? null, parcelMatch: matches ? 'gps' : latest.parcel ? 'visit' : null,
        checkpointId: checkpoint?.id ?? null, ...orientation,
      }] };
    });
    const photo = result.photos.at(-1);
    status(photo?.zoneId ? `Photo saved in ${result.zones.find((z) => z.id === photo.zoneId)?.name ?? 'the selected zone'}.` : 'Photo saved to the visit.');
    return photo;
  }

  // ---- Walk and talk (walk.ts): talk while walking the yard; what was said goes with the next photo.

  /** Transcribe walk notes one after another, in the background, while the walk goes on. */
  function queueTranscription(id: string, audio: Blob) {
    transcriptions.current = transcriptions.current.then(async () => {
      if (!(await speechReady())) return;
      try {
        const text = await transcribe(audio);
        if (text.trim()) await edit((v) => ({ ...v, notes: v.notes.map((n) => n.id === id && !n.text.trim() ? { ...n, text, transcription: 'transcribed' } : n) }));
      } catch { /* the recording is saved; Transcribe on device stays on the note */ }
    });
  }

  async function saveWalkNote(walk: TalkWalk, audio: Blob, zoneId: string | null, photoId: string | null) {
    const id = crypto.randomUUID();
    await edit((v) => ({ ...v, notes: [...v.notes, { id, zoneId, created: Date.now(), text: '', audio, transcription: 'recorded', walkId: walk.id, photoId }] }));
    queueTranscription(id, audio);
  }

  /** Start the next stretch of talk. A stretch that hits the recorder's 5-minute cap is saved and a new one starts. */
  async function startStretch(walk: TalkWalk) {
    try {
      const active = await recordMemo();
      if (!alive.current || talk.current !== walk) { active.stop(); void active.result.catch(() => {}); return; }
      walk.mic = active;
      walk.started = Date.now();
      walk.zoneId = selected ?? null;
      void active.result.then(async (audio) => {
        if (walk.mic !== active || talk.current !== walk) return;
        walk.mic = undefined;
        await saveWalkNote(walk, audio, walk.zoneId, null);
        void startStretch(walk);
      }, () => {});
    } catch (e) {
      status(errorText(e));
      if (talk.current === walk) { talk.current = undefined; if (alive.current) setTalking(false); }
    }
  }

  /** Stop the stretch being recorded; null when there's nothing worth keeping. */
  async function stopStretch(walk: TalkWalk): Promise<{ audio: Blob; zoneId: string | null } | null> {
    const active = walk.mic;
    if (!active) return null;
    walk.mic = undefined;
    const long = Date.now() - walk.started >= WALK_MIN_SEGMENT_MS;
    active.stop();
    const audio = await active.result.catch(() => null);
    return audio && long ? { audio, zoneId: walk.zoneId } : null;
  }

  async function startTalk() {
    if (talk.current || recording || micPending) return;
    const walk: TalkWalk = { id: crypto.randomUUID(), started: Date.now(), zoneId: selected ?? null };
    talk.current = walk;
    setTalking(true);
    setTalkPhotos(0);
    status(await speechReady() ? 'Walk and talk started. Talk about what you see, then take the photo.' : 'Walk and talk started. Download offline English in Job pack to get transcripts.');
    await startStretch(walk);
  }

  async function talkPhoto() {
    const walk = talk.current;
    if (!walk) return;
    walk.pending = await stopStretch(walk) ?? undefined;
    setCamera(true);
  }

  async function saveTalkPhoto(blob: Blob, reading: Fix | null, orientation: Orientation) {
    const photo = await savePhoto(blob, reading, orientation);
    const walk = talk.current;
    if (!walk || !photo) return;
    setTalkPhotos((n) => n + 1);
    const pending = walk.pending;
    walk.pending = undefined;
    if (pending) await saveWalkNote(walk, pending.audio, photo.zoneId ?? pending.zoneId, photo.id);
  }

  async function closeTalkCamera() {
    setCamera(false);
    const walk = talk.current;
    if (!walk) return;
    const pending = walk.pending;
    walk.pending = undefined;
    if (pending) await saveWalkNote(walk, pending.audio, pending.zoneId, null);
    if (talk.current === walk) await startStretch(walk);
  }

  async function endTalk() {
    const walk = talk.current;
    if (!walk) return;
    talk.current = undefined;
    setTalking(false);
    const last = await stopStretch(walk);
    if (last) await saveWalkNote(walk, last.audio, last.zoneId, null);
    status('Walk saved to Notes. Transcripts finish on the phone.');
  }

  async function toggleTag(tag: Tag) {
    await save((v) => {
      const existing = v.tasks.find((t) => t.zoneId === noteScope && t.tag === tag);
      return {
        ...v, tasks: existing ? v.tasks.filter((task) => task !== existing) : [...v.tasks, { zoneId: noteScope, tag, done: false }],
      };
    });
  }

  async function submitText() {
    if (!noteText.trim()) return;
    const text = noteText.trim();
    if (await save((v) => ({
      ...v,
      notes: editingNote ? v.notes.map((n) => n.id === editingNote ? { ...n, text } : n)
        : [...v.notes, { id: crypto.randomUUID(), zoneId: noteScope, created: Date.now(), text }],
    }))) {
      setNoteText('');
      setEditingNote(undefined);
      status('Note saved.');
    }
  }

  async function runTranscription(id: string, audio: Blob) {
    setTranscribing(id);
    try {
      const text = await transcribe(audio);
      if (!text.trim()) { status('No speech was detected. The recording is saved and you can enter a transcript.'); return; }
      await edit((v) => ({ ...v, notes: v.notes.map((n) => n.id === id && !n.text.trim()
        ? { ...n, text, transcription: 'transcribed' } : n) }));
      status('English transcript saved.');
    } catch (e) { status(errorText(e)); }
    finally { if (alive.current) setTranscribing(undefined); }
  }

  async function beginMemo() {
    if (mic.current) { mic.current.stop(); return; }
    const pinned = noteScope;
    setMicPending(true);
    try {
      const active = await recordMemo();
      if (!alive.current) { active.stop(); void active.result.catch(() => {}); return; }
      mic.current = active;
      setRecording(true);
      setMicPending(false);
      const audio = await active.result;
      mic.current = undefined;
      setRecording(false);
      const id = crypto.randomUUID();
      await edit((v) => ({ ...v, notes: [...v.notes, { id, zoneId: pinned, created: Date.now(), text: '', audio, transcription: 'recorded' }] }));
      if (await speechReady()) await runTranscription(id, audio);
      else status('Recording saved. Download offline English in Job pack to transcribe it.');
    } catch (e) { status(errorText(e)); }
    finally {
      mic.current = undefined;
      if (alive.current) { setMicPending(false); setRecording(false); }
    }
  }

  async function locatePin() {
    if (!draft || kinds[draft.kind].shape !== 'point') return;
    setLocationPending(true);
    try {
      const current = recentFix(fix) ?? await currentLocation();
      if (distance(visit.target, current.point) > 500) throw new Error('Your GPS position is outside this job. Tap the map to place the pin.');
      setDraft({ ...draft, points: [current.point], accuracy: current.accuracy });
      status(`Pin placed with GPS (±${Math.round(current.accuracy)} m).`);
    } catch (error) { status(errorText(error)); } finally { setLocationPending(false); }
  }

  const draftShape = draft && kinds[draft.kind].shape;
  const measure = draft ? dimensions(draft.points, draftShape === 'polygon' && draft.points.length > 2) : null;
  const zoneMeasure = zone ? dimensions(zone.points, kinds[zone.kind].shape === 'polygon') : null;
  const showZoneMeasure = zone && kinds[zone.kind].shape !== 'point';
  const activeNotes = visit.notes.filter((n) => n.zoneId === noteScope).slice().reverse();
  return <section className="field-workspace" aria-label="Visit">
    <div className="field-visit-head">
      <button className="field-back" onClick={leave} disabled={recording || micPending || talking}><ChevronLeft size={18} /> My visits</button>
      <div className="field-title-line"><div>
        <p className="field-eyebrow">{visit.practice ? 'Practice visit' : visit.parcel ? 'Monroe County field visit' : 'Field visit'}</p>
        <h1>{visit.title}</h1>
        <p>{visit.parcel && !visit.practice ? `Parcel ${visit.parcel.record.parcelID ?? visit.parcel.id}` : visit.practice ? 'Fictional site for practicing the field tools' : 'Parcel unavailable'}{visit.projectName ? ` · ${visit.projectName}` : ''}</p>
      </div><span className="field-pill"><span />{syncLabel}</span></div>
    </div>
    <nav className="field-tabs" aria-label="Visit tools">
      {tabs.map(({ key, label, icon: Icon }) => <button key={key} className={tab === key ? 'active' : ''}
        aria-current={tab === key ? 'page' : undefined} onClick={() => setTab(key)}>
        <Icon size={18} /> <span>{label}</span>
        {key === 'photos' && visit.photos.length > 0 && <small>{visit.photos.length}</small>}
        {key === 'notes' && visit.notes.length > 0 && <small>{visit.notes.length}</small>}
      </button>)}
    </nav>

    {talking && <div className="field-card field-talk active" role="status">
      <div className="field-line"><div><h2><span className="field-talk-dot" /> Walk and talk</h2>
        <p>Listening. Talk about what you see, then take the photo: what you said goes with it.{talkPhotos ? ` ${talkPhotos} photo${talkPhotos === 1 ? '' : 's'} so far.` : ''}</p></div></div>
      <div className="field-actions"><button className="field-btn primary" disabled={camera} onClick={() => void talkPhoto()}><Camera size={18} /> Take photo</button>
        <button className="field-btn secondary" disabled={camera} onClick={() => void endTalk()}><Square size={16} /> End walk</button></div>
    </div>}

    {tab === 'map' && <div className="field-map-layout">
      <section className="field-map-panel">
        <div className="field-panel-head"><div><h2>Site map</h2><p>{draft?.gps ? 'Walk the edge with the screen open' : draft ? 'Tap the map to add points' : 'Tap a zone to inspect it'}</p></div>
          <span className="field-gps"><LocateFixed size={16} />{gpsStatus}</span>
        </div>
        <FieldMap visit={visit} pack={pack} fix={fix} selected={selected} draft={draft?.points} draftPolygon={draftShape === 'polygon'}
          online={online && !visit.practice} checkpoint={checkpoint?.point} onTap={mapTap} onMapNote={status} />
        {walk && <div className="walk-strip">
          <div><strong>{checkpoint ? `${checkpoint.title} · ${completed.size + 1} of ${stops.length}` : 'Perimeter complete'}</strong>
            <small>{checkpoint && fix ? `${numberLabel(distance(fix.point, checkpoint.point) / 0.3048)} ft to checkpoint`
              : checkpoint ? 'Follow the amber checkpoint on the map' : `${completed.size} checkpoints photographed`}</small></div>
          {checkpoint && <button className="field-btn primary" onClick={() => setCamera(true)}><Camera size={17} /> Capture</button>}
          <button className="field-btn tertiary" onClick={() => setWalk(false)}>{checkpoint ? 'Pause' : 'Done'}</button>
        </div>}
      </section>
      <aside className="field-zone-panel">
        {draft ? <div className="field-card zone-editor">
          <h2>{draft.gps ? 'GPS trace' : 'New map feature'}</h2>
          <label>Type<select value={draft.kind} onChange={(e) => setDraft(newDraft(e.target.value as ZoneKind, draft.gps))}>
            {Object.entries(kinds).filter(([, v]) => !draft.gps || v.shape !== 'point').map(([k, v]) => <option key={k} value={k}>{v.name}</option>)}
          </select></label>
          <label>Name<input value={draft.name} maxLength={80} onChange={(e) => setDraft({ ...draft, name: e.target.value })} placeholder={kinds[draft.kind].name} /></label>
          <div className="field-measures"><span><b>{draft.points.length}</b> points</span>
            {draftShape !== 'point' && <span><b>{numberLabel(measure?.feet ?? 0)}</b> ft</span>}
            {draftShape === 'polygon' && <span><b>{numberLabel(measure?.sqFt ?? 0)}</b> sq ft</span>}</div>
          {draft.gps && <p className="field-help">{draft.accuracy ? `Samples within ±${Math.round(draft.accuracy)} m` : 'Waiting for GPS accuracy of ±12 m or better.'}</p>}
          {draftShape === 'point' && <button className="field-btn secondary" disabled={locationPending} onClick={() => void locatePin()}><Crosshair size={17} /> {locationPending ? 'Locating…' : 'Place at my GPS'}</button>}
          <div className="field-actions">
            <button className="field-btn tertiary" onClick={() => setDraft(undefined)}>Cancel</button>
            <button className="field-icon" aria-label="Undo last point" disabled={!draft.points.length} onClick={() => setDraft({ ...draft, points: draft.points.slice(0, -1) })}><Undo2 size={20} /></button>
            <button className="field-btn primary" disabled={!draft.points.length} onClick={() => void finishZone()}><Check size={18} /> Save feature</button>
          </div>
        </div> : <div className="field-card zones">
          <div className="field-line"><div><h2>Zones &amp; pins</h2><p>{visit.zones.length ? `${visit.zones.length} mapped ${visit.zones.length === 1 ? 'feature' : 'features'}` : 'Draw an area, trace an edge, or place a pin.'}</p></div>
            <button className="field-icon zone-add" aria-label="Draw feature" onClick={() => setDraft(newDraft('bed'))}><Plus size={20} /></button></div>
          <div className="zone-actions">
            <button className="field-btn secondary" onClick={() => setDraft(newDraft('bed'))}><PencilLine size={16} /> Draw zone</button>
            <button className="field-btn secondary" onClick={() => setDraft(newDraft('edge', true))}><Footprints size={16} /> Trace GPS</button>
            <button className="field-btn secondary" onClick={() => setDraft(newDraft('utility'))}><MapPin size={16} /> Drop pin</button>
            {Boolean(stops.length) && !walk && <button className="field-btn secondary" onClick={() => setWalk(true)}><Camera size={16} /> Walk perimeter</button>}
          </div>
          {visit.zones.length > 0 && <div className="zone-list">
            {visit.zones.map((feature) => <button key={feature.id} aria-pressed={selected === feature.id} onClick={() => setSelected(selected === feature.id ? null : feature.id)}>
              <i style={{ background: kinds[feature.kind].color }} /><span>{feature.name}<small>{kinds[feature.kind].name}</small></span>
              {kinds[feature.kind].shape === 'polygon' && <strong>{numberLabel(dimensions(feature.points, true).sqFt)} ft²</strong>}
              {kinds[feature.kind].shape === 'line' && <strong>{numberLabel(dimensions(feature.points, false).feet)} ft</strong>}
            </button>)}
          </div>}
        </div>}
        {zone && !draft && <div className="field-card zone-editor">
          <div className="field-line"><div><p className="field-eyebrow">Selected zone</p><h2>{zone.name}</h2></div>
            <button className="field-icon" aria-label="Remove zone" onClick={() => setConfirmRemove(true)}><Trash2 size={17} /></button></div>
          {confirmRemove && <div className="field-actions"><button className="field-btn tertiary" onClick={() => setConfirmRemove(false)}>Keep zone</button>
            <button className="field-btn secondary" onClick={() => void removeZone()}>Remove zone</button></div>}
          {showZoneMeasure && <><div className="field-measures"><span><b>{numberLabel(zoneMeasure!.feet)}</b> map ft</span>
            {kinds[zone.kind].shape === 'polygon' && <span><b>{numberLabel(zoneMeasure!.sqFt)}</b> map sq ft</span>}</div>
            <div className="tape"><label>Tape length (ft)<input type="number" min="0.01" step="any" inputMode="decimal" value={tape.feet}
              onChange={(e) => setTape({ ...tape, feet: e.target.value })} /></label>
              {kinds[zone.kind].shape === 'polygon' && <label>Tape area (sq ft)<input type="number" min="0.01" step="any" inputMode="decimal" value={tape.sqFt}
                onChange={(e) => setTape({ ...tape, sqFt: e.target.value })} /></label>}</div>
            <button className="field-btn secondary" onClick={() => void saveTape()}><Ruler size={17} /> Save measurements</button></>}
          <button className="field-btn primary" onClick={() => setTab('notes')}><NotebookPen size={17} /> Zone notes</button>
        </div>}
      </aside>
    </div>}

    {tab === 'photos' && <div className="field-card field-detail">
      <div className="field-line"><div><h2>Field photos</h2><p>{visit.photos.length ? `${visit.photos.length} photos saved to this visit` : 'Capture site conditions or work through the parcel perimeter.'}</p></div>
        <button className="field-btn primary" onClick={() => setCamera(true)}><Camera size={18} /> Add photo</button></div>
      {stops.length > 0 && <div className="mini-strip"><span><Footprints size={18} /> {completed.size} of {stops.length} perimeter checkpoints</span>
        <button className="field-btn secondary" onClick={() => { setWalk(true); setTab('map'); }}>Walk perimeter</button></div>}
      <div className="field-gallery">{[...visit.photos].reverse().map((photo) => {
        const scope = visit.zones.find((z) => z.id === photo.zoneId)?.name || 'Whole property';
        return <figure key={photo.id}><BlobMedia blob={photo.blob} kind="image" label={scope} />
          <figcaption><strong>{scope}</strong><small>{photo.fix ? `GPS ±${Math.round(photo.fix.accuracy)} m` : 'GPS unavailable'}
            {photo.heading !== null ? ` · ${Math.round(photo.heading)}° heading` : ''}
            {photo.lookDown !== null ? ` · ${Math.round(photo.lookDown)}° tilt` : ''}</small>
            {photoWords(visit.notes, photo.id) && <small className="field-said">“{photoWords(visit.notes, photo.id)}”</small>}
            {!photoWords(visit.notes, photo.id) && wordsForPhoto(visit.notes, photo.id).length > 0 && <small className="field-said">Walk and talk recording · transcript pending</small>}
            <small>{photo.parcelMatch === 'gps' ? 'GPS matched parcel' : photo.parcelMatch === 'visit' ? 'Tagged to visit parcel' : 'Parcel unavailable'}
              {photo.checkpointId ? ` · ${stops.find((p) => p.id === photo.checkpointId)?.title ?? 'Perimeter'}` : ''}</small></figcaption></figure>;
      })}</div>
      {!visit.photos.length && <div className="field-empty"><Camera size={30} strokeWidth={1.3} /><p>No photos captured yet.</p></div>}
    </div>}

    {tab === 'notes' && <div className="field-map-layout">
      {!talking && <section className="field-card field-detail field-talk">
        <div className="field-line"><div><h2>Walk and talk</h2><p>Walk the yard and talk about what you see: trees, drainage, what the client wants. Take a photo whenever you point something out, and what you said goes with that photo.</p></div><Mic size={22} /></div>
        <div className="field-actions"><button className="field-btn primary" disabled={recording || micPending} onClick={() => void startTalk()}><Mic size={17} /> Start walk and talk</button></div>
      </section>}
      <section className="field-card field-detail">
        <div className="field-line"><div><h2>Visit notes</h2><p>Record an observation for a zone or the whole property.</p></div></div>
        <label>Pin to<select value={selected ?? wholeSite} disabled={recording || micPending} onChange={(e) => setSelected(e.target.value || null)}>
          <option value={wholeSite}>Whole property</option>{visit.zones.map((z) => <option key={z.id} value={z.id}>{z.name}</option>)}
        </select></label>
        <label>{editingNote ? 'Edit note or transcript' : 'New note'}<textarea value={noteText} maxLength={12_000} rows={4}
          onChange={(e) => setNoteText(e.target.value)} placeholder="What should the proposal account for?" /></label>
        <div className="field-actions note-actions">
          {editingNote && <button className="field-btn tertiary" onClick={() => { setEditingNote(undefined); setNoteText(''); }}>Cancel edit</button>}
          <button className={`field-btn ${recording ? 'recording' : 'secondary'}`} disabled={micPending || talking || Boolean(transcribing)} onClick={() => void beginMemo()}>
            {recording ? <Square size={16} /> : <Mic size={17} />}{recording ? 'Stop recording' : micPending ? 'Opening mic…' : 'Record memo'}
          </button>
          <button className="field-btn primary" disabled={!noteText.trim()} onClick={() => void submitText()}><Check size={18} /> Save note</button>
        </div>
        {activeNotes.length ? <div className="field-notes">{activeNotes.map((note) => <article key={note.id}>
          <div className="field-line"><strong>{isWalkNote(note) ? note.photoId ? 'Walk and talk · with photo' : 'Walk and talk' : note.audio ? 'Voice memo' : 'Observation'}</strong><small>{new Date(note.created).toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' })}</small></div>
          {note.photoId && (() => { const photo = visit.photos.find((p) => p.id === note.photoId); return photo ? <BlobMedia blob={photo.blob} kind="image" label="Photo taken after this" /> : null; })()}
          {note.text ? <p>{note.text}</p> : isWalkNote(note) && <small>{transcribing === note.id ? 'Transcribing…' : 'No transcript yet.'}</small>}
          {note.audio && <BlobMedia blob={note.audio} label="Voice memo" kind="audio" />}
          <div className="field-actions">
            <button className="field-btn tertiary" onClick={() => { setEditingNote(note.id); setNoteText(note.text); }}>{note.text ? 'Edit text' : 'Add transcript'}</button>
            {note.audio && !note.text && <button className="field-btn secondary" disabled={!speech || Boolean(transcribing)} onClick={() => void runTranscription(note.id, note.audio!)}>
              {transcribing === note.id ? 'Transcribing…' : 'Transcribe on device'}</button>}
          </div>
        </article>)}</div> : <div className="field-empty compact">No notes for this area yet.</div>}
      </section>
      <section className="field-card field-detail field-checklist">
        <div><h2>Proposal checklist</h2><p>{zone ? zone.name : 'Whole property'}</p></div>
        <div className="tag-list">{tags.map((tag) => <button key={tag} className="field-btn secondary" aria-pressed={visit.tasks.some((t) => t.tag === tag && t.zoneId === noteScope)} onClick={() => void toggleTag(tag)}>
          {visit.tasks.some((t) => t.tag === tag && t.zoneId === noteScope) ? <Check size={16} /> : <Plus size={16} />}{tag}</button>)}</div>
        {visit.tasks.length > 0 && <ul className="field-task-list">{visit.tasks.map((task) => <li key={`${task.zoneId}-${task.tag}`}>
          <label><input type="checkbox" checked={task.done} onChange={() => void save((v) => ({
            ...v, tasks: v.tasks.map((t) => t.zoneId === task.zoneId && t.tag === task.tag ? { ...t, done: !t.done } : t),
          }))} /><span>{task.tag}<small>{visit.zones.find((z) => z.id === task.zoneId)?.name ?? 'Whole property'}</small></span></label>
        </li>)}</ul>}
      </section>
    </div>}

    {tab === 'pack' && <div className="field-map-layout">
      <section className="field-card field-detail">
        <div className="field-line"><div><h2>Offline job pack</h2><p>{pack?.savedAt ? 'Map resources are saved on this device.' : 'Download map resources before going to the site.'}</p></div><Package size={24} /></div>
        <ul className="field-pack-list">
          <li><span>Monroe County parcel</span><strong>{visit.parcel ? visit.practice ? 'Practice parcel' : 'Ready' : 'Missing'}</strong></li>
          <li><span>NYS aerial tiles</span><strong>{pack?.tiles.length ? `${pack.tiles.length} downloaded` : 'Waiting'}</strong></li>
          <li><span>USGS 3DEP elevation patch</span><strong>{pack?.terrain ? `${pack.terrain.size} × ${pack.terrain.size} samples` : 'Waiting'}</strong></li>
          <li><span>Building footprints</span><strong>{pack?.buildings === null || pack?.buildings === undefined ? 'Waiting' :
            pack.buildings.some((b) => visit.parcel?.rings.some((ring) => contains(ring, [b.lon, b.lat]))) ? 'Ready' : 'No mapped building on parcel'}</strong></li>
          <li><span>English voice transcription</span><strong>{speech ? 'Ready' : 'Optional download · 40 MB'}</strong></li>
        </ul>
        {busy && <p className="field-help" role="status">{busy}</p>}
        <div className="field-actions"><button className="field-btn secondary" disabled={!online || speech || Boolean(busy)} onClick={speechDownload}><Mic size={17} /> Download offline English</button>
          <button className="field-btn primary" disabled={!online || visit.practice || Boolean(busy) || Boolean(pack?.savedAt)} onClick={download}><Download size={18} /> {pack?.savedAt ? 'Pack downloaded' : pack ? 'Retry job pack' : 'Download job pack'}</button></div>
      </section>
      <section className="field-card field-detail">
        <div><h2>Handoff</h2><p>The full capture includes photos, notes, design, 3D views and every downloaded job-pack map, up to 200 MB. Open it in Landscape Logics Studio or use the included design file in the desktop app.</p></div>
        <div className="field-actions field-handoff"><button className="field-btn secondary" disabled={Boolean(busy)} onClick={exportZip}><FileDown size={17} /> Export visit ZIP</button>
          <button className="field-btn primary" disabled={recording || micPending || talking} onClick={close}><Check size={18} /> Finish visit</button></div>
      </section>
    </div>}
    {camera && <CameraDialog fix={fix} checkpoint={checkpoint?.title} target={visit.title}
      close={() => void (talking ? closeTalkCamera() : setCamera(false))}
      onSave={async (blob, reading, orientation) => { await (talking ? saveTalkPhoto(blob, reading, orientation) : savePhoto(blob, reading, orientation)); }} />}
  </section>;
}
