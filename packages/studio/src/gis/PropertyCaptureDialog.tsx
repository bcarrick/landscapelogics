// Property Capture modal: search an address, collect public aerial/map/street imagery + USA Structures / OSM
// building outlines + county parcels + USGS 3DEP 1 m elevation into a folder with context.md,
// metadata.json, and <address>.landscapelogics for 3D modeling or AI assistants. In the browser the folder is
// built in memory and downloaded as a ZIP; the captured design can be opened straight into the editor.

import { useEffect, useRef, useState } from 'react';
import { Camera, Download, FileText, FolderOpen, MapPin, Search, X, CheckCircle2, Layers, AlertTriangle, Minus, Maximize2, Copy, Check, MoreHorizontal } from 'lucide-react';
import { store, addObjects, useStore } from '../app/store';
import { listProjects, type ProjectMeta } from '../app/persistence';
import { captureLinkIds, keepCapturedProject, openCapturedProject, savedOpenProjectId } from '../app/captureKeep';
import { type CaptureHandoff } from '../app/captureHandoff';
import { edition } from '@landscapelogics/edition';
import { Button, Dialog, Disclosure, Row, Segmented, Toggle, ViewTransition } from '../ui/kit';
import { AnchoredMenu } from '../ui/AnchoredMenu';
import {
  captureFolderFileCount,
  captureFolderFiles,
  defaultCaptureFolder,
  discardCaptureFolder,
  downloadCaptureFolder,
  isTauri,
  openInExplorerNative,
  openPathDefaultNative,
  pickFolderNative,
} from '@landscapelogics/platform';
import {
  capturePrompt,
  runPropertyCapture,
  searchAddresses,
  type AddressMatch,
  type CaptureOptions,
  type CoverageLevel,
  type PropertyReport,
} from './propertyCapture';
import { generatorLabel } from './captureReport';
import { CAPTURE_LOG_MD, healthHeadline } from './captureLog';
import { appBuild } from '../app/buildInfo';
import type { Project } from '../model/types';
import { loadGis } from './gis';
import { CaptureTargetPicker } from './CaptureTargetPicker';
import { CaptureProgressView, type CaptureThumb } from './CaptureProgressView';
import { advanceStage, captureImageTitle, galleryGroupOf, plannedStages, type CaptureStageId } from './captureProgress';
import { fetchMapsKey, forgetStoredMapsKey } from '../cloud/functions';
import { useAuth } from '../cloud/auth';
import { saveCaptureToAccount } from '../cloud/captureArchive';
import { CaptureSaveStatus } from '../ui/CaptureDataPanel';
import { addressCoordinates, addressKey, canSuggestAddresses, findNysAddresses, matchesAddress, suggestNysAddresses,
  type AddressLocation, type AddressSuggestion } from './addressLookup';

// Google Street View, Static Maps and 3D tiles use a key that the mapsKey Cloud Function hands to a signed-in member
// for one capture. It is kept in memory only: never typed, saved in this browser, or built into the app.

/** How many previews the gallery keeps; the captured files themselves are all kept for the ZIP. */
const MAX_THUMBS = 240;

/**
 * Keeps Property Capture mounted outside the single dialog slot: any 'property-capture' dialog request opens (or
 * brings back) this window, and opening other dialogs while it's minimized doesn't cancel a capture in progress.
 */
const FOLDER_KEY = 'groundwork.captureFolder.v1';

export function PropertyCaptureHost() {
  const dialog = useStore((s) => s.dialog);
  const capture = useStore((s) => s.capture);
  useEffect(() => {
    if (dialog?.kind === 'property-capture') {
      // A capture already running keeps its own hand-off; a new one takes the request's (a website lead's).
      const handoff = (dialog.data?.handoff as CaptureHandoff | undefined) ?? store.get().capture?.handoff;
      store.set({ dialog: null, capture: { minimized: false, ...(handoff ? { handoff } : {}) } });
    }
  }, [dialog]);
  if (!capture) return null;
  return (
    <PropertyCaptureDialog
      minimized={capture.minimized}
      handoff={capture.handoff}
      onMinimize={(minimized) => store.set((st) => ({ capture: st.capture ? { ...st.capture, minimized } : null }))}
      onClose={() => store.set({ capture: null })}
    />
  );
}

export function PropertyCaptureDialog({
  onClose,
  minimized = false,
  onMinimize,
  handoff,
}: {
  onClose: () => void;
  minimized?: boolean;
  onMinimize?: (minimized: boolean) => void;
  /** Capturing an accepted website lead's property: its design becomes the lead's (app/captureHandoff.ts). */
  handoff?: CaptureHandoff;
}) {
  const projectAddress = store.get().project.info.address;
  const [address, setAddress] = useState(handoff?.address || projectAddress || '');
  const [matches, setMatches] = useState<AddressMatch[]>([]);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [targetPick, setTargetPick] = useState<{ lat: number; lon: number } | undefined>(undefined);
  const [searching, setSearching] = useState(false);
  const [searchError, setSearchError] = useState('');
  const [savedProjects, setSavedProjects] = useState<ProjectMeta[]>([]);
  const [suggestions, setSuggestions] = useState<AddressSuggestion[]>([]);
  const [addressMode, setAddressMode] = useState<'paused' | 'typing' | 'searched'>('paused');
  const addressRequest = useRef(0);

  const signedIn = useAuth().status === 'signed-in';
  useEffect(() => forgetStoredMapsKey(), []);
  const [options, setOptions] = useState<CaptureOptions>(() => ({
    siteInfo: true,
    lidar: false, // LiDAR point clouds need the desktop app (Python); only offered there
    aerial: true,
    usgsAerial: true,
    osmMap: true,
    streetView: true,
    googleSatellite: true,
    google3d: true,
    coverage: 'standard',
  }));

  const [phase, setPhase] = useState<'setup' | 'running' | 'finished' | 'cancelled' | 'failed'>('setup');
  const [errorMsg, setErrorMsg] = useState('');
  const [done, setDone] = useState(0);
  const [design, setDesign] = useState<Project | null>(null);
  const [total, setTotal] = useState(1);
  const [statusMsg, setStatusMsg] = useState('');
  const [thumbs, setThumbs] = useState<CaptureThumb[]>([]);
  const [stage, setStage] = useState<CaptureStageId | null>(null);
  const [planned, setPlanned] = useState<Set<CaptureStageId>>(() => new Set());
  const [startedAt, setStartedAt] = useState<number | null>(null);
  const [endedAt, setEndedAt] = useState<number | null>(null);
  const [outputFolder, setOutputFolder] = useState<string | null>(null);
  const [lastReport, setLastReport] = useState<PropertyReport | null>(null);
  const [health, setHealth] = useState<ReturnType<typeof healthHeadline> | null>(null);
  const [loadingLot, setLoadingLot] = useState(false);
  const [zipping, setZipping] = useState(false);
  const [copiedPrompt, setCopiedPrompt] = useState(false);
  const [moreOpen, setMoreOpen] = useState(false);
  const moreBtnRef = useRef<HTMLButtonElement>(null);
  /** The finished capture being saved to the account (Site tab → Capture data lists it). */
  const [savedCaptureId, setSavedCaptureId] = useState<string | null>(null);
  // Landscape Logics for Windows saves captures into a folder on disk; the web keeps them in memory for a ZIP download.
  const [baseFolder, setBaseFolder] = useState(() => {
    try {
      return localStorage.getItem(FOLDER_KEY) || '';
    } catch {
      return '';
    }
  });
  const [lidarStatus, setLidarStatus] = useState<string | undefined>(undefined);
  const abortRef = useRef<AbortController | null>(null);
  const folderRef = useRef<string | null>(null);

  // Captured files live in memory until downloaded; free them when the dialog closes.
  useEffect(
    () => () => {
      if (folderRef.current) discardCaptureFolder(folderRef.current);
    },
    [],
  );

  const downloadZip = async () => {
    if (!outputFolder || zipping) return;
    setZipping(true);
    try {
      if (await downloadCaptureFolder(outputFolder)) store.toast(`Downloaded ${outputFolder}.zip`, 'success');
      else store.toast('Nothing was captured to download', 'info');
    } catch (e) {
      store.toast('Could not build the ZIP: ' + (e instanceof Error ? e.message : String(e)), 'error');
    }
    setZipping(false);
  };

  const selectedMatch = matches.find((m) => m.id === selectedId) ?? null;
  const savedAddressKeys = new Set<string>();
  const savedMatches = addressMode === 'paused' ? [] : savedProjects.flatMap((project) => {
    const label = project.address?.trim();
    if (!label || !matchesAddress(label, address) || savedAddressKeys.has(addressKey(label))) return [];
    savedAddressKeys.add(addressKey(label));
    return [{ project, label }];
  }).slice(0, 5);
  const exactSavedAddress = savedMatches.some(({ label }) => addressKey(label) === addressKey(address));
  const publicSuggestions = suggestions.filter(({ label }) => !savedAddressKeys.has(addressKey(label)));

  useEffect(() => {
    let current = true;
    void listProjects().then((projects) => {
      if (current) setSavedProjects(projects);
    }).catch(() => {});
    return () => { current = false; addressRequest.current++; };
  }, []);

  useEffect(() => {
    if (phase !== 'setup' || addressMode !== 'typing' || exactSavedAddress || !canSuggestAddresses(address)) return;
    const controller = new AbortController();
    const version = addressRequest.current;
    const timer = window.setTimeout(() => {
      void suggestNysAddresses(address.trim(), controller.signal).then((results) => {
        if (addressRequest.current === version && !controller.signal.aborted) setSuggestions(results);
      }).catch(() => {});
    }, 350);
    return () => {
      window.clearTimeout(timer);
      controller.abort();
    };
  }, [address, addressMode, exactSavedAddress, phase]);

  const changeAddress = (text: string) => {
    addressRequest.current++;
    setAddress(text);
    setAddressMode('typing');
    setSuggestions([]);
    setMatches([]);
    setSelectedId(null);
    setTargetPick(undefined);
    setSearching(false);
    setSearchError('');
  };

  const doSearch = async (text = address, key?: string) => {
    const q = text.trim();
    if (!q) return;
    const version = ++addressRequest.current;
    setSearching(true);
    setAddressMode(key ? 'paused' : 'searched');
    setSuggestions([]);
    setMatches([]);
    setSelectedId(null);
    setTargetPick(undefined);
    setSearchError('');
    const result = ({ label, point: [lon, lat] }: AddressLocation, source: string): AddressMatch =>
      ({ id: source + ':' + lon + ',' + lat, label, lat, lon, source });
    try {
      const coordinates = key ? undefined : addressCoordinates(q);
      let found: AddressMatch[];
      if (coordinates) {
        found = [result(coordinates, 'Coordinates')];
      } else if (key) {
        found = (await findNysAddresses(q, key)).map((match) => result(match, 'NYS Geospatial Services'));
      } else {
        let submittedSearchError: unknown;
        try {
          found = await searchAddresses(q);
        } catch (e) {
          submittedSearchError = e;
          found = [];
        }
        if (addressRequest.current !== version) return;
        if (!found.length && canSuggestAddresses(q)) {
          const local = await findNysAddresses(q).catch(() => []);
          if (addressRequest.current !== version) return;
          found = local.map((match) => result(match, 'NYS Geospatial Services'));
          if (!found.length) {
            const alternatives = await suggestNysAddresses(q).catch(() => []);
            if (addressRequest.current !== version) return;
            if (alternatives.length) {
              setSuggestions(alternatives);
              return;
            }
          }
        }
        if (!found.length && submittedSearchError) throw submittedSearchError;
      }
      if (addressRequest.current !== version) return;
      setMatches(found);
      setSelectedId(found[0]?.id ?? null);
      if (found.length) setAddressMode('paused');
      else setSearchError('No matching address. Check the street number and add a city or ZIP code.');
    } catch (e) {
      if (addressRequest.current === version) setSearchError(e instanceof Error ? e.message : String(e));
    } finally {
      if (addressRequest.current === version) setSearching(false);
    }
  };

  const startCapture = async () => {
    if (!selectedMatch) return;
    const ctrl = new AbortController();
    abortRef.current = ctrl;
    setPhase('running');
    setDone(0);
    setTotal(1);
    setStatusMsg('Starting…');
    setThumbs([]);
    setStage(null);
    setPlanned(plannedStages(options, signedIn));
    setStartedAt(Date.now());
    setEndedAt(null);
    if (folderRef.current) discardCaptureFolder(folderRef.current);
    folderRef.current = null;
    setOutputFolder(null);
    setLastReport(null);
    setHealth(null);
    setDesign(null);
    setErrorMsg('');
    setLidarStatus(undefined);
    setSavedCaptureId(null);
    // A saved project open when the capture starts lists the capture too. The unsaved Home placeholder does not.
    const startProjectId = await savedOpenProjectId();

    try {
      const targetBase = baseFolder || (await defaultCaptureFolder());
      // Asked for once per capture and dropped with it. Signed out, the Google sources are skipped (the capture log
      // says so) and the free public sources still run.
      const wantsGoogle = options.streetView || options.googleSatellite || options.google3d;
      let key = '';
      if (wantsGoogle && signedIn) {
        setStatusMsg('Getting Google access…');
        key = await fetchMapsKey();
      }
      const res = await runPropertyCapture({
        match: selectedMatch,
        address: address.trim() || selectedMatch.label,
        options: { ...options, targetLat: targetPick?.lat, targetLon: targetPick?.lon },
        googleKey: key,
        baseFolder: targetBase,
        signal: ctrl.signal,
        onFolder: (f) => {
          folderRef.current = f;
          setOutputFolder(f);
        },
        onEvent: (ev) => {
          setDone(ev.done);
          setTotal(Math.max(1, ev.total));
          setStatusMsg(ev.message);
          setLidarStatus(ev.background);
          setStage((current) => advanceStage(current, ev.message));
          if (ev.previewDataUrl) {
            const file = ev.file ?? '';
            setThumbs((prev) =>
              [
                { id: `${file || prev.length}-${Date.now()}`, src: ev.previewDataUrl!, file, title: file ? captureImageTitle(file) : ev.message, group: galleryGroupOf(file) },
                ...prev,
              ].slice(0, MAX_THUMBS),
            );
          }
        },
      });
      setOutputFolder(res.folder);
      setLastReport(res.report);
      setHealth(healthHeadline(res.log));
      const finishedDesign = res.design ?? null;
      setDesign(finishedDesign);
      // Save the starter design now, while the finished summary stays on screen. Closing the window
      // then leaves the project in the library with this capture attached.
      let keptId = finishedDesign?.id;
      if (finishedDesign) {
        try {
          const kept = await keepCapturedProject(finishedDesign, { handoff });
          keptId = kept.project.id;
          setDesign(kept.project);
        } catch (e) {
          store.toast('Could not save the captured project: ' + (e instanceof Error ? e.message : String(e)), 'error');
        }
      }
      setEndedAt(Date.now());
      setPhase('finished');
      // Copy the files before the window can close and drop the in-memory folder.
      const files = signedIn ? captureFolderFiles(res.folder) : null;
      if (files?.length) {
        const label = res.report.resolvedAddress || address.trim() || selectedMatch.label;
        setSavedCaptureId(saveCaptureToAccount({
          files,
          report: res.report,
          address: label,
          propertyId: keptId,
          linkedProjectIds: captureLinkIds(keptId ?? '', startProjectId),
          onFinished: (job) => {
            if (job.state === 'complete') store.toast(`Capture saved to your account: ${label}`, 'success');
            else if (job.state === 'partial') store.toast(`Capture saved, but ${job.progress.failed} files didn't upload: ${label}`, 'info');
            else store.toast(`Could not save the capture to your account: ${job.error ?? 'unknown error'}`, 'error');
          },
        }));
      }
      if (store.get().capture?.minimized) {
        store.toast(`Property capture finished: ${address.trim() || selectedMatch.label}`, 'success', { label: 'Show', run: () => onMinimize?.(false) });
      }
    } catch (e) {
      setEndedAt(Date.now());
      if ((e as Error)?.name === 'AbortError') {
        setPhase('cancelled');
      } else {
        setErrorMsg(e instanceof Error ? e.message : String(e));
        setPhase('failed');
        if (store.get().capture?.minimized) {
          store.toast('Property capture failed', 'error', { label: 'Show', run: () => onMinimize?.(false) });
        }
      }
    } finally {
      abortRef.current = null;
    }
  };

  // A lead's hand-off: look its address up as soon as the dialog opens, and when the lookup finds exactly one
  // property, start the capture on it. Several matches (or none) wait for the designer to pick.
  const leadAuto = useRef<'search' | 'start' | 'done'>(handoff?.address?.trim() ? 'search' : 'done');
  useEffect(() => {
    if (leadAuto.current !== 'search' || phase !== 'setup') return;
    leadAuto.current = 'start';
    void doSearch(handoff!.address);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);
  useEffect(() => {
    if (leadAuto.current !== 'start' || searching || phase !== 'setup') return;
    if (matches.length === 1 && selectedMatch) {
      leadAuto.current = 'done';
      void startCapture();
    } else if (matches.length > 1 || searchError || suggestions.length) {
      leadAuto.current = 'done';
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [matches, searching, searchError, suggestions, selectedMatch, phase]);

  useEffect(() => {
    if (isTauri() && !baseFolder) void defaultCaptureFolder().then((f) => setBaseFolder(f));
  }, [baseFolder]);

  const chooseFolder = async () => {
    const picked = await pickFolderNative(baseFolder || undefined);
    if (!picked) return;
    setBaseFolder(picked);
    try {
      localStorage.setItem(FOLDER_KEY, picked);
    } catch {
      /* ignore */
    }
  };

  const openDesign = () => {
    if (!design) return;
    const withConcepts = !!handoff?.plan?.options.length;
    void openCapturedProject(design, { handoff }).then(() => {
      // A lead's design opens Design with AI on its saved concepts, ready to build one.
      if (withConcepts && edition.AiDesignDialog) store.set({ dialog: { kind: 'ai-design', data: { mode: 'history' } } });
    });
    store.toast(
      handoff
        ? `Opened ${handoff.clientName}'s design at the Lead stage${withConcepts ? ', with the lead\u2019s three concepts ready to build' : ''}`
        : `Opened ${lastReport?.designFile ?? 'the captured design'} — it's in your projects`,
      'success',
    );
    onClose();
  };

  const loadIntoEditor = async () => {
    if (!selectedMatch) return;
    setLoadingLot(true);
    try {
      const geo = { lat: lastReport?.lat ?? selectedMatch.lat, lon: lastReport?.lon ?? selectedMatch.lon, label: selectedMatch.label };
      const patch = await loadGis(
        store.get().project,
        geo,
        { imagery: true, source: 'esri', terrain: true, buildings: true },
        () => undefined,
      );
      const { houses, ...rest } = patch;
      store.update((p) => {
        Object.assign(p, rest);
        p.info.address = address.trim() || selectedMatch.label;
      });
      if (houses.length) addObjects(houses, false);
      store.toast('Loaded captured lot imagery, terrain, and buildings into editor', 'success');
      onClose();
    } catch (e) {
      store.toast('Failed to load lot into editor: ' + (e instanceof Error ? e.message : String(e)), 'error');
    }
    setLoadingLot(false);
  };

  const progressPct = Math.min(100, Math.round((done / Math.max(1, total)) * 100));
  const check = lastReport?.addressCheck;
  const canMinimize = !!onMinimize && phase !== 'setup';

  if (minimized && canMinimize) {
    const title =
      phase === 'running' ? `Capturing property… ${progressPct}%` : phase === 'finished' ? 'Property capture ready' : phase === 'failed' ? 'Property capture failed' : 'Property capture cancelled';
    return (
      <div className={'capture-pill ' + phase} role="status" aria-live="polite">
        <button className="capture-pill-main" onClick={() => onMinimize(false)} title="Show Property Capture">
          {phase === 'finished' ? <CheckCircle2 size={15} color="#2f9e44" /> : phase === 'failed' ? <AlertTriangle size={15} color="#e03131" /> : <Camera size={15} />}
          <span className="capture-pill-text">
            <span className="capture-pill-title">{title}</span>
            <span className="capture-pill-sub">{phase === 'running' ? statusMsg : address.trim() || selectedMatch?.label}</span>
            {phase === 'running' && (
              <span className="capture-pill-bar">
                <span style={{ width: `${progressPct}%` }} />
              </span>
            )}
          </span>
        </button>
        <button className="icon-btn" onClick={() => onMinimize(false)} aria-label="Show Property Capture" title="Show">
          <Maximize2 size={14} />
        </button>
        {phase === 'running' ? (
          <button className="icon-btn" onClick={() => abortRef.current?.abort()} aria-label="Cancel capture" title="Cancel capture">
            <X size={14} />
          </button>
        ) : (
          <button className="icon-btn" onClick={onClose} aria-label="Close Property Capture" title="Close">
            <X size={14} />
          </button>
        )}
      </div>
    );
  }

  return (
    <Dialog
      title="Capture Property from Address"
      icon={<Camera size={16} />}
      size={phase === 'setup' ? 'lg' : 'xl'}
      className={phase === 'setup' ? undefined : 'capture-modal'}
      canClose={phase !== 'running'}
      headerRight={
        <>
          <span className="muted" style={{ fontSize: 11 }} title={generatorLabel(appBuild())}>
            {appBuild()?.commit ?? 'dev'}
          </span>
          {canMinimize && (
            <button type="button" className="icon-btn" onClick={() => onMinimize(true)} aria-label="Minimize" title="Minimize: keep capturing in the corner while you work">
              <Minus size={16} />
            </button>
          )}
        </>
      }
      onClose={() => (phase === 'running' ? abortRef.current?.abort() : onClose())}
      foot={
        phase === 'setup' ? (
          <>
            <Button onClick={onClose}>Cancel</Button>
            <Button variant="primary" icon={<Camera size={14} />} disabled={!selectedMatch} onClick={startCapture}>
              Start Capture
            </Button>
          </>
        ) : phase === 'running' ? (
          <>
            {canMinimize && (
              <Button icon={<Minus size={14} />} onClick={() => onMinimize(true)}>
                Run in background
              </Button>
            )}
            <span className="grow" />
            <Button variant="danger" onClick={() => abortRef.current?.abort()}>
              Cancel Capture
            </Button>
          </>
        ) : (
          <>
            <Button onClick={() => setPhase('setup')}>New Capture</Button>
            {(lastReport || (outputFolder && isTauri()) || (design && selectedMatch)) && (
              <div style={{ position: 'relative' }}>
                <button
                  ref={moreBtnRef}
                  type="button"
                  className="btn btn-default"
                  aria-haspopup="menu"
                  aria-expanded={moreOpen}
                  onClick={() => setMoreOpen((v) => !v)}
                >
                  <MoreHorizontal size={14} />
                  <span>More</span>
                </button>
                {moreOpen && (
                  <AnchoredMenu anchorRef={moreBtnRef} align="left" className="assistants-menu" role="menu" onClose={() => setMoreOpen(false)}>
                    {lastReport && (
                      <button
                        type="button"
                        role="menuitem"
                        className="assistants-menu-item"
                        onClick={async () => {
                          setMoreOpen(false);
                          try {
                            await navigator.clipboard.writeText(capturePrompt(lastReport));
                            setCopiedPrompt(true);
                            store.toast('Copied the AI prompt to the clipboard', 'success');
                            setTimeout(() => setCopiedPrompt(false), 2000);
                          } catch {
                            store.toast('Could not copy the prompt: open context.md in the capture folder', 'info');
                          }
                        }}
                      >
                        {copiedPrompt ? <Check size={14} /> : <Copy size={14} />}
                        <span>{copiedPrompt ? 'Copied AI prompt' : 'Copy AI prompt'}</span>
                      </button>
                    )}
                    {design && selectedMatch && (
                      <button
                        type="button"
                        role="menuitem"
                        className="assistants-menu-item"
                        disabled={loadingLot}
                        onClick={() => {
                          setMoreOpen(false);
                          void loadIntoEditor();
                        }}
                      >
                        <Layers size={14} />
                        <span>{loadingLot ? 'Loading lot…' : 'Load aerial & lot into current design'}</span>
                      </button>
                    )}
                    {outputFolder && isTauri() && (
                      <>
                        <div className="ctx-sep" role="separator" />
                        <button
                          type="button"
                          role="menuitem"
                          className="assistants-menu-item"
                          onClick={() => {
                            setMoreOpen(false);
                            void openInExplorerNative(`${outputFolder}\\context.md`);
                          }}
                        >
                          <FolderOpen size={14} />
                          <span>Open capture folder</span>
                        </button>
                        <button
                          type="button"
                          role="menuitem"
                          className="assistants-menu-item"
                          onClick={() => {
                            setMoreOpen(false);
                            void openPathDefaultNative(`${outputFolder}\\context.md`);
                          }}
                        >
                          <FileText size={14} />
                          <span>Open context.md</span>
                        </button>
                        <button
                          type="button"
                          role="menuitem"
                          className="assistants-menu-item"
                          onClick={() => {
                            setMoreOpen(false);
                            void openPathDefaultNative(`${outputFolder}\\${CAPTURE_LOG_MD}`);
                          }}
                        >
                          <FileText size={14} />
                          <span>Open capture log</span>
                        </button>
                      </>
                    )}
                  </AnchoredMenu>
                )}
              </div>
            )}
            <span className="grow" />
            {outputFolder && captureFolderFileCount(outputFolder) > 0 && (
              <Button icon={<Download size={14} />} disabled={zipping} onClick={downloadZip}>
                {zipping ? 'Zipping…' : 'Download ZIP'}
              </Button>
            )}
            {design ? (
              <Button variant="primary" icon={<Layers size={14} />} onClick={openDesign}>
                Open in Landscape Logics
              </Button>
            ) : selectedMatch ? (
              <Button variant="primary" icon={<Layers size={14} />} disabled={loadingLot} onClick={loadIntoEditor}>
                {loadingLot ? 'Loading…' : 'Load Lot into Editor'}
              </Button>
            ) : (
              <Button variant="primary" onClick={onClose}>
                Done
              </Button>
            )}
          </>
        )
      }
    >
      <ViewTransition viewKey={phase === 'setup' ? 'setup' : 'progress'}>
      {phase === 'setup' ? (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
          <div className="tip" style={{ marginTop: 0 }}>
            Search a client&apos;s address and confirm the house on the aerial to build a ready-to-edit 3D property with terrain, lot lines, aerials, Street View, and a prompt for a frontier AI model.
          </div>

          <form
            style={{ display: 'flex', gap: 8 }}
            onSubmit={(e) => {
              e.preventDefault();
              void doSearch();
            }}
          >
            <div style={{ flex: 1 }}>
              <input
                className="input"
                aria-label="Property address or coordinates"
                value={address}
                onFocus={() => {
                  if (!selectedMatch && !searching && addressMode === 'paused') setAddressMode('typing');
                }}
                onChange={(event) => changeAddress(event.target.value)}
                placeholder="Street address, city, state or ZIP"
                autoComplete="off"
              />
            </div>
            <Button type="submit" variant="primary" icon={<Search size={14} />} disabled={searching || !address.trim()}>
              {searching ? 'Searching…' : 'Search'}
            </Button>
          </form>

              {(savedMatches.length > 0 || publicSuggestions.length > 0) && (
                <div role="group" aria-label="Address suggestions" style={{ display: 'grid', gap: 4, maxHeight: 220, overflowY: 'auto' }}>
                  {savedMatches.map(({ project, label }) => (
                    <Button key={project.id} type="button" icon={<FolderOpen size={14} />} disabled={searching}
                      style={{ justifyContent: 'flex-start', whiteSpace: 'normal', textAlign: 'left' }}
                      onClick={() => { setAddress(label); void doSearch(label); }}>
                      <span>{label}<small style={{ display: 'block' }}>Saved project · {project.name}</small></span>
                    </Button>
                  ))}
                  {publicSuggestions.map(({ label, key }) => {
                    // A suggestion with no house number is a whole street, which can't be captured as one property:
                    // picking it puts the street in the box and asks for the number instead of failing the search.
                    const wholeStreet = !/^\d/.test(label.trim());
                    return (
                      <Button key={key} type="button" icon={<MapPin size={14} />} disabled={searching}
                        style={{ justifyContent: 'flex-start', whiteSpace: 'normal', textAlign: 'left' }}
                        onClick={() => {
                          if (wholeStreet) {
                            changeAddress(label);
                            setSearchError(`Add the house number in front of ${label.split(',')[0]}, then Search.`);
                          } else {
                            setAddress(label);
                            void doSearch(label, key);
                          }
                        }}>
                        <span>{label}{wholeStreet && <small style={{ display: 'block' }}>Street · add a house number</small>}</span>
                      </Button>
                    );
                  })}
                </div>
              )}

              {searchError && <div style={{ color: '#c92a2a', fontSize: 12 }}>{searchError}</div>}

              {matches.length > 0 && (
                <div style={{ display: 'flex', flexDirection: 'column', gap: 4, maxHeight: 150, flexShrink: 0, overflowY: 'auto', border: '1px solid var(--border)', borderRadius: 6, padding: 6 }}>
                  {matches.map((m) => (
                    <button
                      key={m.id}
                      type="button"
                      aria-pressed={m.id === selectedId}
                      onClick={() => {
                        if (m.id !== selectedId) setTargetPick(undefined);
                        setSelectedId(m.id);
                      }}
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: 8,
                        padding: '6px 8px',
                        borderRadius: 4,
                        border: 0,
                        color: 'inherit',
                        textAlign: 'left',
                        fontSize: 12,
                        cursor: 'pointer',
                        background: m.id === selectedId ? 'rgba(47,107,59,0.18)' : 'transparent',
                      }}
                    >
                      <MapPin size={13} />
                      <span style={{ flex: 1 }}>{m.label}</span>
                      <span style={{ opacity: 0.6, fontSize: 11 }}>{m.lat.toFixed(4)}, {m.lon.toFixed(4)}</span>
                    </button>
                  ))}
                </div>
              )}

              {selectedMatch && (
                <CaptureTargetPicker
                  key={selectedMatch.id}
                  lat={selectedMatch.lat}
                  lon={selectedMatch.lon}
                  address={address.trim() || selectedMatch.label}
                  pick={targetPick}
                  onPick={setTargetPick}
                />
              )}

              <Row label="Detail level">
                <Segmented<CoverageLevel>
                  layoutId="capture-coverage-pill"
                  value={options.coverage}
                  onChange={(v) => setOptions({ ...options, coverage: v })}
                  options={[
                    { value: 'quick', label: 'Quick' },
                    { value: 'standard', label: 'Standard' },
                    { value: 'detailed', label: 'Detailed' },
                  ]}
                />
              </Row>

              <Disclosure
                title="Data sources"
                summary={[
                  options.siteInfo && 'Parcels & 3DEP',
                  options.aerial && 'Aerials',
                  options.streetView && signedIn && 'Street View',
                  options.google3d && signedIn && '3D views',
                  options.lidar && isTauri() && 'LiDAR',
                ].filter(Boolean).join(' · ') || 'Custom'}
                defaultOpen={false}
              >
                  <Row label="Site & records">
                    <Toggle
                      value={options.siteInfo}
                      onChange={(v) => setOptions({ ...options, siteInfo: v })}
                      label="Building outline, county parcel & 1 m elevation"
                    />
                  </Row>
                  {isTauri() && (
                    <Row label="USGS LiDAR (US)">
                      <Toggle
                        value={Boolean(options.lidar)}
                        onChange={(v) => setOptions({ ...options, lidar: v })}
                        label="Roof heights/planes, trees & 1 m mesh (desktop)"
                      />
                    </Row>
                  )}
                  <Row label="Esri aerials">
                    <Toggle value={options.aerial} onChange={(v) => setOptions({ ...options, aerial: v })} label="Top-down, annotated & close-up" />
                  </Row>
                  <Row label="USGS aerial">
                    <Toggle value={options.usgsAerial} onChange={(v) => setOptions({ ...options, usgsAerial: v })} label="Public-domain US orthoimagery" />
                  </Row>
                  <Row label="Street map">
                    <Toggle value={options.osmMap} onChange={(v) => setOptions({ ...options, osmMap: v })} label="300 m OpenStreetMap context map" />
                  </Row>
                  <Row label="Street View">
                    <Toggle
                      value={options.streetView}
                      onChange={(v) => setOptions({ ...options, streetView: v })}
                      label={signedIn ? 'Google Street View' : 'Google Street View (sign in required)'}
                    />
                  </Row>
                  <Row label="Google Satellite">
                    <Toggle
                      value={options.googleSatellite}
                      onChange={(v) => setOptions({ ...options, googleSatellite: v })}
                      label={signedIn ? 'High-zoom Google satellite' : 'High-zoom Google satellite (sign in required)'}
                    />
                  </Row>
                  <Row label="Google 3D views">
                    <Toggle
                      value={Boolean(options.google3d)}
                      onChange={(v) => setOptions({ ...options, google3d: v })}
                      label={signedIn ? 'Photorealistic 3D orbit views' : 'Photorealistic 3D views (sign in required)'}
                    />
                  </Row>
              </Disclosure>

              {!signedIn && (options.streetView || options.googleSatellite || options.google3d) && (
                <div className="tip" style={{ marginTop: -4 }}>
                  Google Street View, Satellite and 3D views come with your Landscape Logics sign-in. Signed out, the capture
                  uses the free public sources only.
                </div>
              )}
              {isTauri() && (
                <Row label="Save folder">
                  <div style={{ display: 'flex', gap: 6, alignItems: 'center', width: '100%' }}>
                    <input className="input" style={{ flex: 1 }} value={baseFolder} readOnly />
                    <Button small icon={<FolderOpen size={13} />} onClick={chooseFolder}>
                      Choose…
                    </Button>
                  </div>
                </Row>
              )}
        </div>
          ) : (
            <CaptureProgressView
              phase={phase}
              address={address.trim() || selectedMatch?.label || ''}
              statusMsg={
                phase === 'running'
                  ? statusMsg
                  : phase === 'finished'
                    ? `Captured ${lastReport?.images.length ?? thumbs.length} images${design ? ' and a Landscape Logics design' : ''}`
                    : phase === 'cancelled'
                      ? 'Capture cancelled. You can still download what was collected.'
                      : `Capture failed: ${errorMsg}`
              }
              done={done}
              total={total}
              thumbs={thumbs}
              stage={stage}
              planned={planned}
              startedAt={startedAt}
              endedAt={endedAt}
              lidarStatus={lidarStatus}
            >
              {phase === 'finished' && check && (
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'flex-start',
                    gap: 8,
                    padding: '8px 10px',
                    borderRadius: 6,
                    fontSize: 12,
                    background:
                      check.verdict === 'confirmed'
                        ? 'rgba(47, 158, 68, 0.14)'
                        : check.verdict === 'mismatch'
                          ? 'rgba(230, 119, 0, 0.16)'
                          : 'rgba(134, 142, 150, 0.14)',
                    border:
                      check.verdict === 'confirmed'
                        ? '1px solid rgba(47, 158, 68, 0.35)'
                        : check.verdict === 'mismatch'
                          ? '1px solid rgba(230, 119, 0, 0.45)'
                          : '1px solid var(--border)',
                  }}
                >
                  {check.verdict === 'confirmed' ? (
                    <CheckCircle2 size={15} color="#2f9e44" style={{ marginTop: 1, flexShrink: 0 }} />
                  ) : (
                    <AlertTriangle
                      size={15}
                      color={check.verdict === 'mismatch' ? '#f08c00' : '#868e96'}
                      style={{ marginTop: 1, flexShrink: 0 }}
                    />
                  )}
                  <div>
                    <div style={{ fontWeight: 600 }}>
                      {check.verdict === 'confirmed'
                        ? 'Address confirmed'
                        : check.verdict === 'mismatch'
                          ? 'This may not be the right house'
                          : 'Address not verified'}
                    </div>
                    <div style={{ opacity: 0.85 }}>{check.summary}</div>
                  </div>
                </div>
              )}

              {phase === 'finished' && health && (
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'flex-start',
                    gap: 8,
                    padding: '8px 10px',
                    borderRadius: 6,
                    fontSize: 12,
                    background: health.severity === 'success' ? 'rgba(47, 158, 68, 0.14)' : health.severity === 'warning' ? 'rgba(230, 119, 0, 0.16)' : 'rgba(224, 49, 49, 0.14)',
                    border: `1px solid ${health.severity === 'success' ? 'rgba(47, 158, 68, 0.35)' : health.severity === 'warning' ? 'rgba(230, 119, 0, 0.45)' : 'rgba(224, 49, 49, 0.4)'}`,
                  }}
                >
                  {health.severity === 'success' ? (
                    <CheckCircle2 size={15} color="#2f9e44" style={{ marginTop: 1, flexShrink: 0 }} />
                  ) : (
                    <AlertTriangle size={15} color={health.severity === 'warning' ? '#f08c00' : '#e03131'} style={{ marginTop: 1, flexShrink: 0 }} />
                  )}
                  <div>
                    <div style={{ fontWeight: 600 }}>{health.title}</div>
                    {health.lines.map((l) => (
                      <div key={l} style={{ opacity: 0.85 }}>• {l}</div>
                    ))}
                    <div style={{ opacity: 0.7, marginTop: 2 }}>
                      Every source, the full errors and the fixes are in <code>{CAPTURE_LOG_MD}</code> in the capture folder.
                    </div>
                  </div>
                </div>
              )}

              {outputFolder && isTauri() && (
                <div className="cap-files">
                  Folder: <code>{outputFolder}</code>
                </div>
              )}
              {outputFolder && phase !== 'running' && captureFolderFileCount(outputFolder) > 0 && (
                <div className="cap-files">
                  {captureFolderFileCount(outputFolder)} files ready to download as <code>{outputFolder}.zip</code>
                </div>
              )}
              {savedCaptureId && <CaptureSaveStatus captureId={savedCaptureId} />}

            </CaptureProgressView>
          )}
      </ViewTransition>
    </Dialog>
  );
}
