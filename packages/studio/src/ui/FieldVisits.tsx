// "Field visits" inbox on Home: visits saved in Landscape Logics Field on a phone, newest first, each with the CRM
// project it's linked to and an Import / Open button for its design. Data: cloud/fieldVisits.ts. Import rules
// (idempotent per revision, never overwrites a project): app/fieldVisitImport.ts.
import { useEffect, useRef, useState } from 'react';
import { store } from '../app/store';
import { currentUserStorage, type ProjectMeta } from '../app/persistence';
import { FieldVisitImportCancelled, importFieldVisit, type ImportDeps, type ImportResult } from '../app/fieldVisitImport';
import { downloadVisitPackage, type FieldVisitsState } from '../cloud/fieldVisits';
import { fieldVisitImportsNeeded, importedProjectId, type FieldVisit } from '../cloud/fieldVisitModel';
import { cloudProjectWasDeleted } from '../cloud/sync';
import { FieldVisitsView } from './FieldVisitsView';

export { newVisitCount } from './FieldVisitsView';

// One import per visit revision at a time, across every inbox render (double clicks, re-mounts).
const inflight = new Map<string, Promise<ImportResult>>();
/** `started` is false when this call joined an import already running (so only the first caller reports it). */
function runImport(visit: FieldVisit, deps: ImportDeps): { job: Promise<ImportResult>; started: boolean } {
  const key = `${deps.accountId ?? 'default'}:${deps.sessionKey ?? 'current'}:${importedProjectId(visit.id, visit.revision)}`;
  const running = inflight.get(key);
  if (running) return { job: running, started: false };
  const job = importFieldVisit(visit, deps).finally(() => inflight.delete(key));
  inflight.set(key, job);
  return { job, started: true };
}

function defaultDeps(uid: string, signal?: AbortSignal): ImportDeps {
  const storage = currentUserStorage(uid);
  return {
    accountId: uid,
    sessionKey: storage.generation,
    signal,
    isActive: () => storage.isCurrent() && !signal?.aborted,
    getProject: (id) => storage.getProject(id),
    download: (visit) => downloadVisitPackage(uid, visit),
    saveNewProject: (project, cancelled) => storage.saveNewProject(project, cancelled),
    addActivityOnce: (id, entry, cancelled) => storage.addActivityOnce(id, entry, cancelled),
    attachMedia: (id, asset, name, cancelled) => storage.attachMedia(id, asset, name, cancelled),
    listMedia: (id) => storage.listMedia(id),
    updateMediaReference: (id, reference, cancelled) => storage.updateFieldVisitMediaReference(id, reference, cancelled),
  };
}

/** Keep the live Field inbox flowing into Studio without requiring a visit to be opened or manually exported. */
export function useAutomaticFieldVisitImports(uid: string | null, state: FieldVisitsState, enabled = true) {
  const started = useRef(new Set<string>());
  const account = useRef(uid);
  if (account.current !== uid) {
    account.current = uid;
    started.current.clear();
  }
  useEffect(() => {
    if (!enabled || !uid || state.status !== 'ready' || state.offline || !state.items.length) return;
    let cancelled = false;
    const controller = new AbortController();
    const items = state.items;
    void (async () => {
      if (cancelled) return;
      const deleted = items
        .map((visit) => importedProjectId(visit.id, visit.revision))
        .filter(cloudProjectWasDeleted);
      for (const visit of fieldVisitImportsNeeded(items, started.current, deleted)) {
        const key = importedProjectId(visit.id, visit.revision);
        started.current.add(key);
        const { job } = runImport(visit, defaultDeps(uid, controller.signal));
        try {
          await job;
        } catch {
          // A later live snapshot (including reconnect after package upload retry) can try this revision again.
          started.current.delete(key);
        }
        if (cancelled || controller.signal.aborted) return;
      }
    })();
    return () => {
      cancelled = true;
      controller.abort();
    };
  }, [uid, state, enabled]);
}

export interface FieldVisitsInboxProps {
  uid: string | null;
  state: FieldVisitsState;
  projects: ProjectMeta[];
  query: string;
  onOpenProject: (id: string) => void;
  /** Reload the project list after an import. */
  onRefresh: () => void;
  /** Override storage access (dev harness and tests). Defaults to this account's Storage + local projects. */
  deps?: Partial<ImportDeps>;
}

export function FieldVisitsInbox({ uid, state, projects, query, onOpenProject, onRefresh, deps }: FieldVisitsInboxProps) {
  const [busy, setBusy] = useState<Record<string, boolean>>({});
  const [errors, setErrors] = useState<Record<string, string>>({});
  const controllers = useRef(new Map<string, AbortController>());
  const selectedUid = useRef(uid);
  if (selectedUid.current !== uid) {
    for (const controller of controllers.current.values()) controller.abort();
    controllers.current.clear();
    selectedUid.current = uid;
  }

  const onImport = async (visit: FieldVisit) => {
    const key = importedProjectId(visit.id, visit.revision);
    if (!uid && !deps?.download) return;
    setBusy((b) => ({ ...b, [key]: true }));
    setErrors(({ [key]: _, ...rest }) => rest);
    const controller = new AbortController();
    controllers.current.set(key, controller);
    try {
      const importDeps = (uid
        ? { ...defaultDeps(uid, controller.signal), ...deps }
        : { ...deps }) as ImportDeps;
      const { job, started } = runImport(visit, importDeps);
      const res = await job;
      onRefresh();
      if (!started) return;
      const id = res.project.id;
      if (res.status === 'imported') store.toast(`Imported “${res.project.name}” into your projects`, 'success', { label: 'Open', run: () => onOpenProject(id) });
      else store.toast(`“${res.project.name}” was already imported`, 'info', { label: 'Open', run: () => onOpenProject(id) });
    } catch (e) {
      if (!(e instanceof FieldVisitImportCancelled) && !controller.signal.aborted && (e as { name?: string }).name !== 'AbortError') {
        setErrors((m) => ({ ...m, [key]: e instanceof Error ? e.message : String(e) }));
      }
    } finally {
      if (controllers.current.get(key) === controller) controllers.current.delete(key);
      setBusy(({ [key]: _, ...rest }) => rest);
    }
  };

  return <FieldVisitsView state={state} projects={projects} query={query} busy={busy} errors={errors} onImport={(v) => void onImport(v)} onOpenProject={onOpenProject} />;
}
