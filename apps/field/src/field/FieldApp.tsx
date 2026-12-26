import { ArrowDownToLine, ArrowLeft, ArrowRight, Check, ChevronRight, Cloud, CloudOff, Compass, Download, FolderOpen, Layers3, LocateFixed, MapPin, Plus, Search, Settings, Smartphone, WifiOff } from 'lucide-react';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useAppearance } from './appearance';
import { themeChoices } from './themeChoices';
import { VisitWorkspace } from './VisitWorkspace';
import { currentLocation, recentFix, watchLocation } from './device';
import { downloadPack, parcelsAt } from './gis';
import { addressCoordinates, addressKey, canSuggestAddresses, findNysAddresses, matchesAddress, suggestNysAddresses,
  type AddressLocation, type AddressSuggestion } from '@landscapelogics/studio/gis/addressLookup';
import { archiveLimit, decodeVisit, disposeArchiveBlob, exportVisit, mergeVisit, newProjectFromVisit, type ImportedVisit } from './files';
import { inParcel, newVisit, type Fix, type JobPack, type Parcel, type Position, type Visit } from './model';
import { practiceVisit } from './practice';
import { prepareSpeech, speechReady } from './speech';
import { changeVisit, claimUnownedVisits, countUnownedVisits, fieldStorage, getPack, loadVisits, savePack, saveVisit } from './storage';
import { getTeamKey, getTeamServer, readInbox, receive, setTeamConfiguration, syncVisits, validateServer, type InboxEntry } from './sync';
import { isNativeField, openExternal, shareZip } from './native';
import { captureFolderName } from '@landscapelogics/studio/gis/captureDesign';
import { signInWithGoogle, signOut, useAuth } from '@landscapelogics/studio/cloud/auth';

type Page = 'visits' | 'setup' | 'workspace' | 'inbox' | 'settings' | 'privacy';
interface Candidate { label: string; point: Position; parcel?: Parcel; gps?: number }
interface PromptInstall extends Event { prompt(): Promise<{ outcome: 'accepted' | 'dismissed' }> }
const activeKey = (namespace: string) => `groundwork-field-active:${namespace}`;
const errorText = (e: unknown) => e && typeof e === 'object' && 'message' in e ? String(e.message) : e == null ? 'The device could not finish saving the data.' : String(e);
const formatTime = (time: number) => new Date(time).toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });

async function downloadFile(blob: Blob, title: string, releaseArchive = true) {
  if (isNativeField) {
    try { await shareZip(blob, title); } finally { if (releaseArchive) await disposeArchiveBlob(blob); }
    return;
  }
  const url = URL.createObjectURL(blob);
  const el = document.createElement('a');
  el.href = url;
  el.download = title;
  document.body.append(el);
  el.click();
  el.remove();
  setTimeout(() => {
    URL.revokeObjectURL(url);
    if (releaseArchive) void disposeArchiveBlob(blob);
  }, 15_000);
}

const lockedSiteLink = new URL(location.href).searchParams.get('project') ?? '';

export function FieldApp() {
  const { appearance, appearanceStatus, setAppearance } = useAppearance();
  const auth = useAuth();
  const authReady = auth.status !== 'loading';
  const uid = auth.status === 'signed-in' ? auth.user?.uid ?? null : null;
  const storage = useMemo(() => fieldStorage(uid), [uid]);
  const storageRef = useRef(storage);
  storageRef.current = storage;
  const [page, setPage] = useState<Page>(location.pathname.endsWith('/inbox') ? 'inbox' : 'visits');
  const [storedVisits, setStoredVisits] = useState<Visit[]>([]);
  const [loadedNamespace, setLoadedNamespace] = useState('');
  const visits = loadedNamespace === storage.namespace ? storedVisits : [];
  const [active, setActive] = useState<string>();
  const [pack, setPack] = useState<JobPack>();
  const [fix, setFix] = useState<Fix | null>(null);
  const [gpsError, setGpsError] = useState('');
  const [online, setOnline] = useState(navigator.onLine);
  const [candidates, setCandidates] = useState<Candidate[]>([]);
  const [addressResults, setAddressResults] = useState<AddressLocation[]>([]);
  const [addressSuggestions, setAddressSuggestions] = useState<AddressSuggestion[]>([]);
  const [addressMode, setAddressMode] = useState<'typing' | 'searched' | 'selected'>('selected');
  const addressRequest = useRef(0);
  const [query, setQuery] = useState('');
  const [status, setStatus] = useState('');
  const [busy, setBusy] = useState('');
  const [syncProgress, setSyncProgress] = useState('');
  const [syncError, setSyncError] = useState('');
  const [key, setKey] = useState(getTeamKey);
  const [typedKey, setTypedKey] = useState(getTeamKey);
  const [typedServer, setTypedServer] = useState(getTeamServer);
  const [inbox, setInbox] = useState<InboxEntry[]>([]);
  const [review, setReview] = useState<ImportedVisit>();
  const [reviewBlob, setReviewBlob] = useState<Blob>();
  const [projects, setProjects] = useState<{ id: string; name: string; address?: string }[]>([]);
  const [linkedProject, setLinkedProject] = useState(lockedSiteLink);
  const [speech, setSpeech] = useState(false);
  const [install, setInstall] = useState<PromptInstall>();
  const [installed, setInstalled] = useState(isNativeField || matchMedia('(display-mode: standalone)').matches ||
    Boolean((navigator as Navigator & { standalone?: boolean }).standalone));
  const [ready, setReady] = useState(false);
  const [preselecting, setPreselecting] = useState(false);
  const [claimableCount, setClaimableCount] = useState(0);
  const [claimConfirmation, setClaimConfirmation] = useState(false);
  const [claiming, setClaiming] = useState(false);
  const syncTimer = useRef<number>(0);
  const retryTimer = useRef<number>(0);
  const fileInput = useRef<HTMLInputElement>(null);
  const autoLookup = useRef(false);
  const userLookup = useRef(false);
  const packGeneration = useRef(0);
  const visit = visits.find((v) => v.id === active);

  const reload = useCallback(async (target = storageRef.current) => {
    const rows = await loadVisits(target);
    if (storageRef.current !== target) return [];
    setStoredVisits(rows);
    setLoadedNamespace(target.namespace);
    return rows;
  }, []);
  useEffect(() => {
    if (!authReady) {
      setReady(false);
      setStoredVisits([]);
      setLoadedNamespace('');
      setActive(undefined);
      setPack(undefined);
      setReview(undefined);
      setReviewBlob(undefined);
      setCandidates([]);
      setStatus('');
      setBusy('');
      setSyncProgress('');
      setSyncError('');
      return;
    }
    let stopped = false;
    const target = storage;
    setStoredVisits([]);
    setLoadedNamespace('');
    setActive(undefined);
    setPack(undefined);
    setReview(undefined);
    setReviewBlob(undefined);
    setCandidates([]);
    setBusy('');
    setSyncProgress('');
    setSyncError('');
    setClaimConfirmation(false);
    autoLookup.current = false;
    setStatus('');
    void reload(target).then((rows) => {
      if (stopped || storageRef.current !== target) return;
      const saved = localStorage.getItem(activeKey(target.namespace)) ??
        (target.namespace === 'unowned' ? localStorage.getItem('groundwork-field-active') : null);
      const preferred = rows.find((v) => v.id === saved);
      if (preferred && !lockedSiteLink) {
        setActive(preferred.id);
        setPage((current) => current === 'inbox' || current === 'settings' || current === 'privacy' ? current : 'workspace');
      } else if (lockedSiteLink) setPage((current) => current === 'inbox' ? current : 'setup');
      setReady(true);
    }).catch((e) => { setStatus(errorText(e)); setReady(true); });
    void speechReady().then(setSpeech).catch(() => {});
    return () => { stopped = true; };
  }, [authReady, reload, storage]);
  useEffect(() => () => { void review?.dispose(); }, [review]);
  useEffect(() => () => { if (reviewBlob) void disposeArchiveBlob(reviewBlob); }, [reviewBlob]);

  const savedAddresses = new Set<string>();
  const matchingVisits = addressMode === 'selected' ? [] : visits.flatMap((saved) => {
    const label = saved.parcel?.record.address || saved.title;
    const id = addressKey(label);
    if (saved.practice || !matchesAddress(label, query) || savedAddresses.has(id)) return [];
    savedAddresses.add(id);
    return [{ saved, label }];
  }).slice(0, 4);
  const matchingProjects = addressMode === 'selected' ? [] : projects.flatMap((project) => {
    const label = project.address?.trim();
    if (!label || !matchesAddress(label, query) || savedAddresses.has(addressKey(label))) return [];
    savedAddresses.add(addressKey(label));
    return [{ project, label }];
  }).slice(0, 4);
  const exactSavedVisit = matchingVisits.find(({ label }) => addressKey(label) === addressKey(query));
  const exactSavedAddress = Boolean(exactSavedVisit) || matchingProjects
    .some(({ label }) => addressKey(label) === addressKey(query));
  const publicSuggestions = addressSuggestions.filter(({ label }) => !savedAddresses.has(addressKey(label)));

  useEffect(() => {
    if (page !== 'setup' || addressMode !== 'typing' || !online || exactSavedAddress || !canSuggestAddresses(query)) return;
    const controller = new AbortController();
    const version = addressRequest.current;
    const timer = window.setTimeout(() => {
      void suggestNysAddresses(query.trim(), controller.signal).then((results) => {
        if (version === addressRequest.current && !controller.signal.aborted) setAddressSuggestions(results);
      }).catch(() => {});
    }, 350);
    return () => {
      window.clearTimeout(timer);
      controller.abort();
    };
  }, [page, query, online, addressMode, exactSavedAddress]);

  useEffect(() => {
    if (isNativeField || (page !== 'setup' && page !== 'inbox')) return;
    void import('@landscapelogics/studio/app/persistence').then((m) => m.listProjects()).then(setProjects).catch(() => {});
  }, [page]);
  useEffect(() => {
    const generation = ++packGeneration.current;
    setPack(undefined);
    const target = storage;
    if (active) void getPack(target, active).then((value) => {
      if (generation === packGeneration.current && storageRef.current === target) setPack(value);
    }).catch((error) => {
      if (storageRef.current === target) setStatus(errorText(error));
    });
  }, [active, storage]);

  useEffect(() => {
    const connected = () => setOnline(navigator.onLine);
    const newInstall = (event: Event) => { event.preventDefault(); setInstall(event as PromptInstall); };
    const appInstalled = () => { setInstalled(true); setInstall(undefined); };
    window.addEventListener('online', connected);
    window.addEventListener('offline', connected);
    window.addEventListener('beforeinstallprompt', newInstall);
    window.addEventListener('appinstalled', appInstalled);
    return () => {
      window.removeEventListener('online', connected);
      window.removeEventListener('offline', connected);
      window.removeEventListener('beforeinstallprompt', newInstall);
      window.removeEventListener('appinstalled', appInstalled);
    };
  }, []);

  useEffect(() => {
    if (page === 'inbox' || page === 'settings' || page === 'privacy' || visit?.practice) return;
    try {
      return watchLocation((position) => { setFix(position); setGpsError(''); }, (error) => setGpsError(error.code === 1 ? 'Location permission is off' : 'GPS signal unavailable'));
    } catch (e) { setGpsError(errorText(e)); }
  }, [page, visit?.practice]);

  useEffect(() => {
    if (!ready || page !== 'visits' || active || autoLookup.current || !fix || fix.accuracy > 30 || userLookup.current) return;
    const existing = visits.find((v) => v.parcel && !v.practice && inParcel(v.parcel, fix.point));
    if (existing) {
      autoLookup.current = true;
      localStorage.setItem(activeKey(storage.namespace), existing.id);
      setActive(existing.id);
      setPage('workspace');
      return;
    }
    if (!online) return;
    autoLookup.current = true;
    setPreselecting(true);
    void parcelsAt(fix.point).then((matches) => {
      if (userLookup.current) return;
      setCandidates(matches.map((parcel) => ({ parcel, point: fix.point, label: parcel.record.address || 'Current parcel', gps: fix.accuracy })));
    }).catch((e) => {
      if (!userLookup.current) setStatus(`Could not load the current parcel. ${errorText(e)}`);
    }).finally(() => setPreselecting(false));
  }, [ready, online, page, active, fix, visits, storage]);

  const syncNow = useCallback(() => {
    window.clearTimeout(syncTimer.current);
    if (!online || !key) return;
    const target = storageRef.current;
    setSyncError('');
    void syncVisits(target, key, (text) => {
      if (storageRef.current === target) setSyncProgress(text);
    }).then(() => reload(target)).catch((error) => {
      if (storageRef.current === target) setSyncError(errorText(error));
    }).finally(() => {
      if (storageRef.current === target) setSyncProgress('');
    });
  }, [online, key, reload]);
  const pending = visits.filter((v) => !v.practice && (v.syncedRevision ?? 0) < v.revision).length;
  const revisions = visits.map((v) => `${v.id}:${v.revision}`).join(',');
  useEffect(() => {
    if (auth.status !== 'signed-in' || !storage.uid) {
      setClaimableCount(0);
      setClaimConfirmation(false);
      return;
    }
    let stopped = false;
    void countUnownedVisits().then((count) => {
      if (!stopped && storageRef.current === storage) setClaimableCount(count);
    }).catch(() => {});
    return () => { stopped = true; };
  }, [auth.status, storage]);
  useEffect(() => {
    if (!key || !online || !pending) return;
    syncTimer.current = window.setTimeout(syncNow, 6000);
    retryTimer.current = window.setInterval(syncNow, 60_000);
    const visibility = () => { if (document.visibilityState === 'visible') syncNow(); };
    document.addEventListener('visibilitychange', visibility);
    return () => {
      window.clearTimeout(syncTimer.current);
      window.clearInterval(retryTimer.current);
      document.removeEventListener('visibilitychange', visibility);
    };
  }, [online, key, pending, revisions, syncNow]);

  const refreshInbox = useCallback(async () => {
    if (!key || !online) return;
    try { setInbox(await readInbox(key)); } catch (e) { setStatus(errorText(e)); }
  }, [key, online]);
  useEffect(() => { if (page === 'inbox') void refreshInbox(); }, [page, refreshInbox]);

  function open(v: Visit) {
    userLookup.current = true;
    localStorage.setItem(activeKey(storage.namespace), v.id);
    setActive(v.id);
    setPage('workspace');
    setStatus('');
    window.scrollTo(0, 0);
  }
  function go(next: Page) {
    if (page === 'setup' && next !== 'setup') {
      addressRequest.current++;
      setBusy('');
    }
    userLookup.current = true;
    if (next !== 'inbox') {
      setReview(undefined);
      setReviewBlob(undefined);
    }
    setStatus('');
    setPage(next);
    if (next === 'visits') {
      setActive(undefined);
      localStorage.removeItem(activeKey(storage.namespace));
      if (storage.namespace === 'unowned') localStorage.removeItem('groundwork-field-active');
    }
    window.scrollTo(0, 0);
  }
  async function start(candidate: Candidate) {
    const target = storage;
    setBusy('Saving visit…');
    try {
      const r = newVisit(candidate.label, candidate.point, candidate.parcel);
      const link = projects.find((p) => p.id === linkedProject);
      if (link) { r.projectId = link.id; r.projectName = link.name; }
      await saveVisit(target, r);
      await reload(target);
      if (storageRef.current !== target) return;
      open(r);
      // The parcel is saved immediately. Preview imagery, terrain and footprints can be downloaded
      // from Job pack, so opening a visit never waits on the slower services.
    } catch (e) { if (storageRef.current === target) setStatus(errorText(e)); }
    finally { setBusy(''); }
  }
  async function practice() {
    const target = storage;
    setBusy('Opening practice visit…');
    try {
      const existing = visits.find((v) => v.practice);
      if (existing) { open(existing); return; }
      const result = practiceVisit();
      await savePack(target, result.visit.id, result.pack);
      await saveVisit(target, result.visit);
      await reload(target);
      if (storageRef.current !== target) return;
      open(result.visit);
    } catch (e) { if (storageRef.current === target) setStatus(errorText(e)); } finally { setBusy(''); }
  }

  function changeAddress(text: string) {
    addressRequest.current++;
    setQuery(text);
    setAddressMode('typing');
    setAddressResults([]);
    setAddressSuggestions([]);
    setCandidates([]);
    setStatus('');
    setBusy('');
  }

  async function lookup(point: Position, label: string, accuracy?: number) {
    const version = ++addressRequest.current;
    userLookup.current = true;
    setAddressMode('selected');
    setAddressResults([]);
    setAddressSuggestions([]);
    setBusy('Loading Monroe County parcels…');
    setStatus('');
    setCandidates([]);
    const cached = visits.find((v) => v.parcel && !v.practice && inParcel(v.parcel, point))?.parcel;
    try {
      const matches = online ? await parcelsAt(point) : [];
      if (addressRequest.current !== version) return;
      const parcels = matches.length ? matches : cached ? [cached] : [];
      setCandidates(parcels.length ? parcels.map((parcel) => ({ point, label: parcel.record.address ?? label, parcel, gps: accuracy }))
        : [{ point, label, gps: accuracy }]);
    } catch (e) {
      if (addressRequest.current !== version) return;
      setCandidates([{ point, label, parcel: cached, gps: accuracy }]);
      setStatus('Parcel lookup is unavailable. You can continue with the selected location.');
    } finally {
      if (addressRequest.current === version) setBusy('');
    }
  }

  function selectSavedVisit(saved: Visit, label: string) {
    changeAddress(label);
    setAddressMode('selected');
    if (saved.projectId && !lockedSiteLink) setLinkedProject(saved.projectId);
    setCandidates([{ point: saved.target, parcel: saved.parcel, label }]);
  }

  async function locate() {
    const version = ++addressRequest.current;
    userLookup.current = true;
    setAddressMode('selected');
    setAddressSuggestions([]);
    setAddressResults([]);
    setCandidates([]);
    setBusy('Finding your GPS position…');
    setStatus('');
    try {
      const result = recentFix(fix) ?? await currentLocation();
      if (addressRequest.current === version) await lookup(result.point, 'Current location', result.accuracy);
    } catch (e) {
      if (addressRequest.current === version) { setStatus(errorText(e)); setBusy(''); }
    }
  }

  async function search(text = query, key?: string) {
    if (!key && text === query && exactSavedVisit) {
      selectSavedVisit(exactSavedVisit.saved, exactSavedVisit.label);
      return;
    }
    const version = ++addressRequest.current;
    userLookup.current = true;
    setAddressMode('searched');
    setBusy('Searching addresses…');
    setCandidates([]);
    setAddressResults([]);
    setAddressSuggestions([]);
    setStatus('');
    const input = text.trim();
    try {
      const coordinates = key ? undefined : addressCoordinates(input);
      if (coordinates) { await lookup(coordinates.point, coordinates.label); return; }
      if (!canSuggestAddresses(input)) {
        setStatus('Enter a street address or coordinates.');
        return;
      }
      if (!online) {
        setStatus('Address search needs an internet connection. You can still use a saved visit, GPS, or coordinates.');
        return;
      }
      const results = await findNysAddresses(input, key);
      if (addressRequest.current !== version) return;
      if (key && results[0]) { await lookup(results[0].point, results[0].label); return; }
      if (results.length) { setAddressResults(results); return; }
      const suggestions = key ? [] : await suggestNysAddresses(input);
      if (addressRequest.current !== version) return;
      setAddressSuggestions(suggestions);
      if (!suggestions.length && !exactSavedAddress) {
        setStatus('No matching New York address. Check the street number and add a city or ZIP code.');
      }
    } catch (e) {
      if (addressRequest.current === version) setStatus(errorText(e));
    } finally {
      if (addressRequest.current === version) setBusy('');
    }
  }
  async function edit(change: (current: Visit) => Visit) {
    if (!visit) throw new Error('Open a visit first.');
    const target = storage;
    const updated = await changeVisit(target, visit.id, change);
    if (storageRef.current === target) {
      setStoredVisits((current) => current.map((v) => v.id === updated.id && updated.revision >= v.revision ? updated : v));
    }
    return updated;
  }
  async function previewCandidate(token: Candidate) {
    const saved = visits.find((v) => !v.practice && token.parcel && v.parcel?.id === token.parcel.id);
    if (saved && page === 'visits') { open(saved); return; }
    await start(token);
  }
  async function packDownload() {
    if (!visit || busy) return;
    setBusy('Preparing the job pack…');
    setStatus('');
    const target = storage;
    try {
      // Also handles visits started on a disconnected device, or when GPS landed outside the parcel.
      let target = visit;
      if (!target.parcel) {
        const matches = await parcelsAt(target.target);
        if (matches.length === 1) target = await edit((v) => ({ ...v, parcel: matches[0], title: matches[0].record.address ?? v.title }));
        if (matches.length > 1) throw new Error('More than one parcel matches this location. Open a visit by street address to choose the correct parcel.');
      }
      const saved = await downloadPack(target, target.parcel?.id === visit.parcel?.id ? pack : undefined, setBusy);
      await savePack(storage, target.id, saved);
      if (storageRef.current === storage) setPack(saved);
      await edit((v) => v); // A newly available elevation patch changes the handoff package.
      if (saved.savedAt) {
        void navigator.storage?.persist?.().catch(() => {});
        if (storageRef.current === storage) setStatus('The job pack is ready for offline use.');
      } else if (storageRef.current === storage) setStatus('Part of the pack was saved. Retry when connected to get missing resources.');
    } catch (e) { if (storageRef.current === storage) setStatus(errorText(e)); } finally { setBusy(''); }
  }
  async function downloadSpeech() {
    setBusy('Preparing offline English…');
    try { await prepareSpeech(setBusy); setSpeech(true); setStatus('Offline English transcription is ready.'); }
    catch (e) { setStatus(errorText(e)); } finally { setBusy(''); }
  }

  async function saveZip() {
    if (!visit) return;
    const target = storage;
    setBusy('Building the Landscape Logics ZIP…');
    try {
      await downloadFile(await exportVisit(visit, pack), `${captureFolderName(visit.title)}.landscapelogics.zip`);
      if (storageRef.current === target) setStatus('Visit export created.');
    } catch (e) { if (storageRef.current === target) setStatus(errorText(e)); } finally { setBusy(''); }
  }
  async function teamSettings() {
    const token = typedKey.trim();
    if (token.length && token.length < 24) { setStatus('Enter the team key from the Landscape Logics server.'); return; }
    setBusy('Connecting to Landscape Logics…');
    try {
      const server = token ? validateServer(typedServer) : '';
      if (token) {
        if (!online) throw new Error('Connect to the internet before pairing.');
        setInbox(await readInbox(token, server));
      }
      setTeamConfiguration(token, server);
      setKey(token);
      setStatus(token ? 'Landscape Logics is connected. Saved visits will sync automatically.' : 'Sync disconnected.');
    } catch (e) { setStatus(errorText(e)); } finally { setBusy(''); }
  }

  async function claimVisits() {
    const target = storage;
    if (!target.uid) return;
    setClaiming(true);
    setStatus('');
    try {
      const claimed = await claimUnownedVisits(target);
      if (storageRef.current !== target) return;
      setClaimConfirmation(false);
      setClaimableCount(await countUnownedVisits());
      await reload(target);
      setStatus(claimed ? `${claimed} ${claimed === 1 ? 'visit is' : 'visits are'} now saved to this account.` : 'No visits were claimed. Newer local edits can be retried.');
    } catch (e) {
      if (storageRef.current === target) setStatus(errorText(e));
    } finally {
      if (storageRef.current === target) setClaiming(false);
    }
  }

  async function reviewZip(source: Blob | Promise<Blob>) {
    setBusy('Opening the visit package…');
    let blob: Blob | undefined;
    try {
      blob = await source;
      if (blob.size > archiveLimit) throw new Error('This ZIP exceeds the 200 MB full-capture limit.');
      const data = await decodeVisit(blob);
      setReview(data);
      setReviewBlob(blob);
      setPage('inbox');
      setLinkedProject(projects.some((p) => p.id === data.visit.projectId) ? data.visit.projectId! : lockedSiteLink);
      setStatus('');
    } catch (e) {
      if (blob) await disposeArchiveBlob(blob);
      setStatus(errorText(e));
    } finally { setBusy(''); }
  }

  async function importToStudio() {
    if (!review) return;
    const decoded = review;
    const packageBlob = reviewBlob;
    setBusy('Creating the Landscape Logics design…');
    try {
      const p = await import('@landscapelogics/studio/app/persistence');
      const existing = linkedProject ? await p.loadProject(linkedProject) : null;
      if (linkedProject && !existing) throw new Error('Choose a project available in this browser.');
      const design = existing ? mergeVisit(existing, decoded) : newProjectFromVisit(decoded);
      await p.saveProject(design, { thumb: false });
      for (const asset of decoded.assets) {
        const photo = decoded.visit.photos.find((item) => item.id === asset.id);
        const name = photo
          ? `${decoded.visit.zones.find((z) => z.id === photo.zoneId)?.name ?? 'Whole property'} · ${formatTime(photo.created)}`
          : asset.name;
        await p.attachProjectMedia(design.id, {
          id: asset.id,
          mediaId: asset.category === 'photo'
            ? `field-photo-${design.id}-${asset.id}`
            : `field-asset-${design.id}-${asset.id}`,
          kind: asset.kind,
          blob: asset.blob,
          created: asset.created,
        }, name);
      }
      location.assign(`/?fieldProject=${encodeURIComponent(design.id)}`);
    } catch (e) { setStatus(errorText(e)); }
    finally {
      await decoded.dispose();
      if (packageBlob) await disposeArchiveBlob(packageBlob);
      setReview(undefined);
      setReviewBlob(undefined);
      setBusy('');
    }
  }

  function openStudio() {
    const server = getTeamServer();
    if (!server) { go('settings'); setStatus('Enter your Landscape Logics Studio URL and team key first.'); return; }
    void openExternal(server + (isNativeField ? '/field/inbox' : '/')).catch((e) => setStatus(errorText(e)));
  }
  const gpsStatus = visit?.practice ? 'Practice GPS off' : fix ? `GPS ±${Math.round(fix.accuracy)} m` : gpsError || 'Locating…';
  const syncLabel = visit?.practice ? 'Training only' : !key ? 'Saved on device' : syncProgress ? 'Syncing'
    : syncError ? 'Sync needs attention' : visit && (visit.syncedRevision ?? 0) >= visit.revision ? 'Synced'
    : online ? 'Queued for sync' : 'Offline · queued';

  const propertyOptions = candidates.map((candidate, i) => <div className="field-result" key={candidate.parcel?.id ?? i}>
    <div className="field-result-icon"><MapPin size={19} /></div><div><strong>{candidate.label}</strong>
      <p>{candidate.parcel ? `Monroe County parcel ${candidate.parcel.record.parcelID ?? candidate.parcel.id}` : 'Parcel unavailable'}{candidate.gps !== undefined ? ` · GPS ±${Math.round(candidate.gps)} m` : ''}</p></div>
    <button className="field-btn secondary" disabled={Boolean(busy)} onClick={() => void previewCandidate(candidate)}>{candidate.parcel ? 'Start visit' : 'Continue'} <ChevronRight size={16} /></button>
  </div>);

  return <div className="field-app">
    <header className="field-header"><div className="field-header-inner">
      <button onClick={() => go('visits')} className="field-brand" aria-label="Landscape Logics Field home">
        <span className="field-logo"><Layers3 size={21} strokeWidth={2.1} /></span><span>Landscape Logics <b>Field</b></span>
      </button>
      <div className="field-head-right">
        <button className="field-header-sync" onClick={() => go('inbox')} aria-label="Sync inbox">
          {online ? <Cloud size={18} /> : <CloudOff size={18} />} <span>{online ? 'Sync inbox' : 'Offline'}</span>
          {pending > 0 && <small>{pending}</small>}
        </button>
        <button className="field-icon settings-button" aria-label="Field settings" onClick={() => go('settings')}><Settings size={20} /></button>
      </div>
    </div></header>

    <main className="field-main">
      {(status || syncError) && <div className={`field-banner${syncError && !status ? ' warning' : ''}`} role="status">
        <span>{status || syncError}</span><button className="field-btn tertiary" onClick={() => { setStatus(''); setSyncError(''); }}>Dismiss</button>
      </div>}
      {page === 'workspace' && visit && <VisitWorkspace key={visit.id} visit={visit} pack={pack} fix={visit.practice ? null : fix} gpsStatus={gpsStatus}
        syncLabel={syncLabel} busy={busy} speech={speech} online={online} leave={() => go('visits')} edit={edit}
        status={(message) => { if (storageRef.current === storage) setStatus(message); }} download={() => void packDownload()} speechDownload={() => void downloadSpeech()}
        exportZip={() => void saveZip()} close={() => { syncNow(); go('visits'); setStatus('Visit saved to My visits.'); }} />}
      {page === 'visits' && <>
        <section className="field-hero">
          <div className="field-hero-copy"><p className="field-eyebrow"><span /> Landscape Logics Studio</p>
            <h1>Field visits</h1><p>Walk the property, map the work, and bring your site notes into the design.</p>
            <button className="field-btn hero-action" onClick={() => { go('setup'); changeAddress(''); }}><Plus size={19} /> New visit</button>
          </div>
          <div className="hero-map" aria-hidden="true"><div /><div /><div /><div /><div /><div /><i /><Compass size={31} strokeWidth={1.1} /></div>
        </section>
        {preselecting && <p className="field-help locating"><LocateFixed size={16} /> Looking up your current parcel…</p>}
        {candidates.length > 0 && <section className="field-card field-detail field-current"><div><h2>At your location</h2><p>Confirm the parcel for this visit.</p></div>{propertyOptions}</section>}
        <section className="field-my-visits">
          <div className="field-line"><div><h2>My visits</h2><p>{visits.some((v) => !v.practice)
            ? auth.status === 'signed-in' ? `Visits for ${auth.user?.email ?? 'this account'}` : 'Visits in the signed-out space on this device'
            : 'Your saved visits will appear here.'}</p></div>
            <span className="field-pill"><span />{online ? 'Connected' : 'Working offline'}</span></div>
          <div className="field-visit-grid">
            {visits.map((v) => <button key={v.id} className="field-card field-visit-card" onClick={() => open(v)}>
              <span className="field-result-icon">{v.practice ? <Layers3 size={20} /> : <MapPin size={20} />}</span><span>
                <strong>{v.title}</strong><small>{v.practice ? 'Practice visit' : formatTime(v.updated)}</small>
                <small>{v.zones.length} zones · {v.photos.length} photos · {v.notes.length} notes</small></span><ChevronRight size={19} />
            </button>)}
            {!visits.some((v) => v.practice) && <button className="field-card field-visit-card demo" onClick={() => void practice()} disabled={Boolean(busy)}>
              <span className="field-result-icon"><Layers3 size={20} /></span><span><strong>Open a practice visit</strong><small>Try the map, zones, and field tools on a sample site.</small></span><ArrowRight size={18} /></button>}
          </div>
        </section>
        <div className="field-footer">{isNativeField
          ? <button className="field-btn tertiary" onClick={openStudio}>Open Landscape Logics Studio <ArrowRight size={15} /></button>
          : <a href="/">Open Landscape Logics Studio <ArrowRight size={15} /></a>}
          {!installed && <button className="field-btn tertiary" onClick={() => go('settings')}><Smartphone size={16} /> Install on phone</button>}</div>
      </>}

      {page === 'setup' && <section className="field-page-small">
        <button className="field-back" onClick={() => go('visits')}><ArrowLeft size={17} /> My visits</button>
        <h1>New visit</h1><p>Find the property by GPS, street address, or coordinates.</p>
        <div className="field-card field-detail">
          <button className="field-btn primary locate" onClick={() => void locate()} disabled={Boolean(busy)}><LocateFixed size={19} /> Use my location</button>
          <form onSubmit={(e) => { e.preventDefault(); void search(); }}><label>Property address or coordinates
            <span className="field-search"><input type="search" placeholder="Street address, Rochester, NY" value={query} maxLength={220} autoComplete="off"
              onChange={(e) => changeAddress(e.target.value)} required /><button className="field-btn secondary" disabled={Boolean(busy)}><Search size={17} /> Search</button></span>
          </label></form>
          {(matchingVisits.length > 0 || matchingProjects.length > 0 || publicSuggestions.length > 0) &&
            <div className="field-address-options" role="group" aria-label="Address suggestions">
              {matchingVisits.map(({ saved, label }) => <button key={saved.id} type="button" className="field-result result-button" disabled={Boolean(busy)} onClick={() => selectSavedVisit(saved, label)}>
                <FolderOpen size={19} /> <span>{label}<small>Saved visit{saved.projectName ? ' · ' + saved.projectName : ''}</small></span><ChevronRight size={17} />
              </button>)}
              {matchingProjects.map(({ project, label }) => <button key={project.id} type="button" className="field-result result-button" disabled={Boolean(busy)} onClick={() => {
                if (!lockedSiteLink) setLinkedProject(project.id);
                setQuery(label);
                void search(label);
              }}>
                <FolderOpen size={19} /> <span>{label}<small>Saved project · {project.name}</small></span><ChevronRight size={17} />
              </button>)}
              {publicSuggestions.map(({ label, key }) =>
                <button key={key} type="button" className="field-result result-button" disabled={Boolean(busy)} onClick={() => { setQuery(label); void search(label, key); }}>
                  <MapPin size={19} /> <span>{label}</span><ChevronRight size={17} />
                </button>)}
            </div>}
          {projects.length > 0 && <label>Link to a Landscape Logics project<select value={linkedProject} onChange={(e) => setLinkedProject(e.target.value)}>
            <option value="">Choose later</option>{projects.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
          </select></label>}
          {busy && <p className="field-help" role="status">{busy}</p>}
          {addressResults.map((result) => <button key={`${result.label}-${result.point.join(',')}`} className="field-result result-button" onClick={() => void lookup(result.point, result.label)} disabled={Boolean(busy)}>
            <MapPin size={19} /> <span>{result.label}</span><ChevronRight size={17} /></button>)}
          {propertyOptions}
        </div>
      </section>}

      {page === 'settings' && <section className="field-page-small">
        <button className="field-back" onClick={() => go(active ? 'workspace' : 'visits')}><ArrowLeft size={17} /> Back</button>
        <h1>Field settings</h1>
        <section className="field-card field-detail field-account-settings">
          <div>
            <h2>Google account</h2>
            {auth.status === 'signed-in' ? <>
              <p>Visits and job packs in this browser are separated for <strong>{auth.user?.email}</strong>.</p>
              <button className="field-btn secondary" onClick={() => void signOut().catch((e) => setStatus(errorText(e)))}>Sign out</button>
            </> : auth.status === 'loading' ? <p>Checking your Landscape Logics account…</p>
              : <>
                <p>{auth.status === 'denied' ? `This Google account (${auth.user?.email ?? 'unknown'}) does not have Landscape Logics access. ` : ''}
                  Signed-out Field records stay in a separate, device-only unowned space.</p>
                {auth.error && <p className="field-help warning">{auth.error}</p>}
                <button className="field-btn secondary" onClick={() => void (auth.status === 'denied'
                  ? signOut().then(signInWithGoogle)
                  : signInWithGoogle())}>Continue with Google</button>
                {auth.status === 'denied' && <button className="field-btn tertiary" onClick={() => void signOut()}>Sign out</button>}
              </>}
          </div>
          {auth.status === 'signed-in' && claimableCount > 0 && <div className="field-claim">
            <div><h3>Unowned visits on this device</h3>
              <p>{claimableCount} {claimableCount === 1 ? 'regular visit is' : 'regular visits are'} available from before you signed in. Practice visits stay unowned.</p></div>
            {!claimConfirmation ? <button className="field-btn secondary" disabled={claiming} onClick={() => setClaimConfirmation(true)}>
              Review claim
            </button> : <div className="field-claim-confirm" role="alert">
              <p>Claim all {claimableCount} unowned {claimableCount === 1 ? 'visit' : 'visits'} for {auth.user?.email}? They will no longer be shown while signed out.</p>
              <div className="field-actions">
                <button className="field-btn tertiary" disabled={claiming} onClick={() => setClaimConfirmation(false)}>Cancel</button>
                <button className="field-btn primary" disabled={claiming} onClick={() => void claimVisits()}>{claiming ? 'Claiming…' : `Claim ${claimableCount}`}</button>
              </div>
            </div>}
          </div>}
        </section>
        <section className="field-card field-detail">
          <div><h2 id="appearance-heading">Appearance</h2><p>Choose a Studio theme. Your preference is saved on this device.</p></div>
          <div className="field-theme" role="group" aria-labelledby="appearance-heading">
            <div className="theme-grid">
              {themeChoices.map(({ id, name, description }) => <label key={id} className="theme-choice">
                <input type="radio" name="field-theme" value={id} checked={appearance === id} onChange={() => setAppearance(id)} />
                <span className="theme-card">
                  <span className="theme-preview" data-studio-theme={id} aria-hidden="true">
                    <span className="theme-preview-rail"><i /><i /><i /></span>
                    <span className="theme-preview-page"><b>Aa</b><i /></span>
                  </span>
                  <span className="theme-caption">
                    <span><strong>{name}</strong><small>{description}</small></span>
                    <span className="theme-mark" aria-hidden="true">{appearance === id && <Check size={10} strokeWidth={3} />}</span>
                  </span>
                </span>
              </label>)}
            </div>
          </div>
          <p className="field-help" role="status">{appearanceStatus}</p>
        </section>
        <div className="field-card field-detail">
          <div><h2>Connect to Landscape Logics Studio</h2><p>Use the same Landscape Logics server and team key on the phone and the computer.</p></div>
          <form className="field-settings-form" onSubmit={(e) => { e.preventDefault(); void teamSettings(); }}>
            {isNativeField && <label>Landscape Logics server URL<input type="url" autoComplete="url" inputMode="url"
              placeholder="https://studio.example.com" value={typedServer} onChange={(e) => setTypedServer(e.target.value)} /></label>}
            <label>Team key<input type="password" autoComplete="off" value={typedKey} onChange={(e) => setTypedKey(e.target.value)} /></label>
            <div className="field-actions"><button type="button" className="field-btn secondary" onClick={syncNow} disabled={!key || !online || Boolean(syncProgress)}>Sync now</button>
              <button className="field-btn primary" disabled={Boolean(busy)}>{typedKey.trim() ? 'Connect' : 'Save'}</button></div></form>
          <p className="field-help" role="status">{busy || syncProgress || (key ? `${pending} pending ${pending === 1 ? 'visit' : 'visits'}` : 'Visits are saved on this device.')}</p>
        </div>
        <div className="field-card field-detail">
          <div><h2>{isNativeField ? 'Landscape Logics Field app' : 'Install Landscape Logics Field'}</h2><p>{installed ? 'Landscape Logics Field is running as an installed app.' : 'On iPhone, open this page in Safari, tap Share, then Add to Home Screen. On Android, use Chrome’s Install app menu.'}</p></div>
          <button className="field-btn tertiary" onClick={() => go('privacy')}>Privacy and data</button>
          {install && <button className="field-btn primary" onClick={() => void install.prompt().then(({ outcome }) => { if (outcome === 'accepted') setInstalled(true); setInstall(undefined); })}><Download size={18} /> Install app</button>}
        </div>
      </section>}

      {page === 'privacy' && <section className="field-page-small">
        <button className="field-back" onClick={() => go('settings')}><ArrowLeft size={17} /> Field settings</button>
        <h1>Privacy and data</h1>
        <div className="field-card field-detail">
          <div><h2>Field records</h2><p>Landscape Logics uses foreground location to find parcels, map zones and tag photos. A voice memo stays on the device during transcription. Visits and downloaded maps are saved in a separate IndexedDB namespace for the verified Google account, or in an explicit signed-out space.</p></div>
          <div><h2>Map and sync services</h2><p>Map providers receive the coordinates or address needed to find a parcel and its imagery, buildings, and terrain. When you pair a team server, the visit ZIP, including location, photos, voice memos and notes, is sent to that server. People with the same team key can open it.</p></div>
          <div><h2>Access and removal</h2><p>Signing out switches to the unowned visit space; it does not reveal another account's records. Claiming old unowned visits requires confirmation in Field settings. Manage device permissions in system settings. Clearing local app data removes the device copies. Ask your Landscape Logics server operator to remove synced copies and backups.</p></div>
        </div>
      </section>}
      {page === 'inbox' && <section className="field-page-small inbox">
        <button className="field-back" onClick={() => go(active ? 'workspace' : 'visits')}><ArrowLeft size={17} /> Back</button>
        <h1>Landscape Logics inbox</h1><p>Bring field visits into an existing design or start a new one.</p>
        <div className="field-card field-detail">
          <div className="field-line"><div><h2>{review ? review.visit.title : 'Field visit packages'}</h2>
            <p>{review ? `${review.visit.zones.length} zones · ${review.visit.photos.length} photos · ${review.visit.notes.length} notes` :
              key ? 'Packages synced from paired devices' : 'Connect a team key to see automatic uploads.'}</p></div></div>
          {review ? <>
            {isNativeField ? <p>Share this ZIP, or open the synced inbox in Studio on your computer.</p>
              : <label>Landscape Logics project<select value={linkedProject} onChange={(e) => setLinkedProject(e.target.value)}>
                <option value="">Create a new design</option>{projects.map((p) => <option key={p.id} value={p.id}>{p.name}{p.address ? ` · ${p.address}` : ''}</option>)}
              </select></label>}
            <div className="field-actions"><button className="field-btn tertiary" onClick={() => { setReview(undefined); setReviewBlob(undefined); }}>Back to inbox</button>
              {reviewBlob && <button className="field-btn secondary" onClick={() => void downloadFile(reviewBlob, `${captureFolderName(review.visit.title)}.landscapelogics.zip`, false).catch((e) => setStatus(errorText(e)))}><ArrowDownToLine size={16} /> Save ZIP</button>}
              {isNativeField ? <button className="field-btn primary" onClick={openStudio}>Open Studio inbox</button>
                : <button className="field-btn primary" disabled={Boolean(busy)} onClick={() => void importToStudio()}><Check size={17} /> Open in Landscape Logics</button>}</div>
          </> : <>
            <div className="field-actions">
              <button className="field-btn secondary" onClick={() => fileInput.current?.click()} disabled={Boolean(busy)}><FolderOpen size={18} /> Open visit ZIP</button>
              <input type="file" hidden ref={fileInput} accept=".zip,application/zip" onChange={(e) => {
                const file = e.currentTarget.files?.[0]; if (file) void reviewZip(file); e.currentTarget.value = '';
              }} />
              {key ? <button className="field-btn secondary" disabled={!online} onClick={() => void refreshInbox()}>Refresh</button>
                : <button className="field-btn tertiary" onClick={() => go('settings')}>Connect team key</button>}
            </div>
            {!online && <p className="field-help"><WifiOff size={16} /> Offline. A saved ZIP can still be opened.</p>}
            {online && key && !inbox.length && <p className="field-help">No visits have synced yet.</p>}
            {inbox.map((entry) => <button className="field-result result-button" key={entry.id} disabled={Boolean(busy) || !online} onClick={() => void reviewZip(receive(entry, key))}>
              <PackageIcon /><span><strong>{formatTime(entry.updated)}</strong><small>Revision {entry.revision} · {Math.ceil(entry.bytes / 1024).toLocaleString()} KB</small></span><ChevronRight size={18} /></button>)}
          </>}
          {busy && <p className="field-help" role="status">{busy}</p>}
        </div>
      </section>}
    </main>
  </div>;
}

function PackageIcon() { return <span className="field-result-icon"><FolderOpen size={18} /></span>; }
