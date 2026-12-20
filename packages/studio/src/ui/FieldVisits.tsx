// "Field visits" on Home: visits saved in Landscape Logics Field on a phone, newest first, each with the CRM project
// it's linked to. Synced visits land in Studio by themselves (useAutomaticFieldVisitImports): a new visit becomes a
// project, a newer revision updates that project, a "New from Field" notice says so and a blue dot stays on the
// project until it's opened on any device (useFieldVisitSeen). Data: cloud/fieldVisits.ts. Import rules:
// app/fieldVisitImport.ts.
import { useEffect, useRef, useState } from 'react';
import { store, useStore } from '../app/store';
import { currentUserStorage, loadProject, type ProjectMeta } from '../app/persistence';
import { FieldVisitImportCancelled, FieldVisitUpdateDeferred, fieldArrivalNotice, importFieldVisit, type ImportDeps, type ImportResult } from '../app/fieldVisitImport';
import { downloadVisitPackage, markVisitSeen, type FieldVisitsState } from '../cloud/fieldVisits';
import { fieldVisitImportsNeeded, importedProjectId, visitForProject, visitIsUnread, visitProjectIds, type FieldVisit } from '../cloud/fieldVisitModel';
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

function isOpenInEditor(projectId: string): boolean {
  const s = store.get();
  return s.screen === 'editor' && s.project.id === projectId;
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
    replaceProject: (project, expected, cancelled) => storage.replaceFieldVisitProject(project, expected, cancelled),
    isOpen: isOpenInEditor,
    addActivityOnce: (id, entry, cancelled) => storage.addActivityOnce(id, entry, cancelled),
    attachMedia: (id, asset, name, cancelled) => storage.attachMedia(id, asset, name, cancelled),
    listMedia: (id) => storage.listMedia(id),
    updateMediaReference: (id, reference, cancelled) => storage.updateFieldVisitMediaReference(id, reference, cancelled),
  };
}

/** How long to wait before trying a revision again after it couldn't go in (open project, download failure). */
export const FIELD_IMPORT_RETRY_MS = 30_000;

/** Keep the live Field inbox flowing into Studio without an Import click: new visits, newer revisions, missed ones. */
export function useAutomaticFieldVisitImports(uid: string | null, state: FieldVisitsState, enabled = true) {
  const started = useRef(new Set<string>());
  const account = useRef(uid);
  const [retry, setRetry] = useState(0);
  if (account.current !== uid) {
    account.current = uid;
    started.current.clear();
  }
  useEffect(() => {
    if (!enabled || !uid || state.status !== 'ready' || state.offline || !state.items.length) return;
    let cancelled = false;
    let retryTimer: ReturnType<typeof setTimeout> | undefined;
    const controller = new AbortController();
    const items = state.items;
    void (async () => {
      if (cancelled) return;
      const deleted = items.flatMap((visit) => visitProjectIds(visit)).filter(cloudProjectWasDeleted);
      for (const visit of fieldVisitImportsNeeded(items, started.current, deleted)) {
        const key = importedProjectId(visit.id, visit.revision);
        started.current.add(key);
        let deps: ImportDeps;
        try {
          deps = defaultDeps(uid, controller.signal);
        } catch {
          started.current.delete(key);
          return;
        }
        const { job, started: first } = runImport(visit, deps);
        try {
          const res = await job;
          const notice = first && !cancelled ? fieldArrivalNotice(res) : null;
          if (notice) {
            const id = res.project.id;
            store.toast(notice, 'success', { label: 'Open', run: () => void loadProject(id).then((p) => p && store.loadProject(p)) });
          }
        } catch (error) {
          // A later live snapshot, or the retry below, tries this revision again.
          started.current.delete(key);
          if (!(error instanceof FieldVisitImportCancelled) && !cancelled) {
            retryTimer ??= setTimeout(() => setRetry((n) => n + 1), FIELD_IMPORT_RETRY_MS);
          }
          if (error instanceof FieldVisitUpdateDeferred) continue;
        }
        if (cancelled || controller.signal.aborted) return;
      }
    })();
    return () => {
      cancelled = true;
      if (retryTimer) clearTimeout(retryTimer);
      controller.abort();
    };
  }, [uid, state, enabled, retry]);
}

/**
 * Clear a Field project's blue dot when it's opened in the editor, on every device: writes the revision it shows as
 * seen on the visit. Signed-out or offline opens try again the next time the project is open with a connection.
 */
export function useFieldVisitSeen(uid: string | null, state: FieldVisitsState) {
  const open = useStore((s) => (s.screen === 'editor' ? s.project.id : null));
  const marked = useRef(new Set<string>());
  useEffect(() => {
    if (!uid || !open || state.status !== 'ready' || state.offline) return;
    const visit = visitForProject(open, state.items);
    if (!visit || !visitIsUnread(visit)) return;
    const key = `${uid}:${visit.id}:${visit.revision}`;
    if (marked.current.has(key)) return;
    marked.current.add(key);
    void markVisitSeen(uid, visit).catch(() => marked.current.delete(key));
  }, [uid, open, state]);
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
      const notice = fieldArrivalNotice(res);
      if (notice) store.toast(notice, 'success', { label: 'Open', run: () => onOpenProject(id) });
      else store.toast(`“${res.project.name}” is already in your projects`, 'info', { label: 'Open', run: () => onOpenProject(id) });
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
