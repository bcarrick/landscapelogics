// What the native Home (LandscapeLogics.WinUI/HomePage.cs) asks of Studio: the saved projects and the actions on them.
// The app sends { name: 'page-call', payload: { id, method, args } } and this page answers with a 'page-result'
// message (see PageCalls in HostBridge.cs). Projects live in the page's storage (IndexedDB, synced to the account),
// so the list and every change to it go through Studio's own persistence code.
import { store } from '@landscapelogics/studio/app/store';
import {
  listProjects,
  loadProject,
  latestAutosave,
  renameProject,
  duplicateProject,
  exportSavedProject,
} from '@landscapelogics/studio/app/persistence';
import {
  TRASH_DAYS,
  deleteTrashItemForever,
  emptyTrash,
  listTrash,
  purgeExpiredTrash,
  restoreTrashItem,
  trashDaysLeft,
  trashProject,
} from '@landscapelogics/studio/app/trash';
import { stageMeta } from '@landscapelogics/studio/crm/types';
import { readOpenStacks, writeOpenStack } from '@landscapelogics/studio/crm/projectStacks';
import { buildDemoProject } from '@landscapelogics/studio/demo/demo';
import { desktopAppCheckToken } from '@landscapelogics/studio/cloud/appCheckToken';
import { latestFieldVisits } from '@landscapelogics/studio/cloud/fieldVisits';
import { unreadFieldProjectIds } from '@landscapelogics/studio/cloud/fieldVisitModel';
import { notifyHost, onHostEvent } from './host';
import { captureMethods } from './captureBridge';
import { inspectorMethods } from './inspectorBridge';

/** A project card on the native Home. */
export interface HomeProject {
  id: string;
  name: string;
  modified: number;
  /** data: URL of the last 3D view, if any */
  thumb: string | null;
  client: string | null;
  address: string | null;
  status: string | null;
  statusColor: string | null;
  estimateTotal: number | null;
  objects: number;
  optionLabel: string | null;
  /** good, better or best, for ordering a stack's options */
  optionTier: string | null;
  /** the design Design with AI built this one from: Home shows them as one stack (studio crm/projectStacks.ts) */
  stackOf: string | null;
  /** Just arrived from Field and not opened yet on any device: Home shows a blue "New" dot. */
  unread: boolean;
}

/** A row of the native Home's Trash. */
export interface HomeTrashItem {
  key: string;
  kind: 'project' | 'client';
  name: string;
  detail: string | null;
  trashedAt: number;
  daysLeft: number;
}

async function openSavedProject(id: string): Promise<void> {
  const p = await loadProject(id);
  if (!p) throw new Error('That project is no longer on this computer.');
  // A backup newer than the saved copy means the last session ended before its final save: restore it, and
  // offer to go back to the saved version (as Studio's Home does).
  const auto = await latestAutosave(id);
  if (auto && auto.t > p.modified + 1000) {
    store.loadProject(auto.p);
    store.set({ dirty: true });
    store.toast('Restored changes from your last session', 'info', { label: 'Use saved version', run: () => store.loadProject(p) });
  } else {
    store.loadProject(p);
  }
}

const methods: Record<string, (args: any) => Promise<unknown>> = {
  async listProjects() {
    const list = await listProjects();
    const unread = unreadFieldProjectIds(latestFieldVisits(), new Set(list.map((m) => m.id)));
    return list.map<HomeProject>((m) => {
      const stage = m.status ? stageMeta(m.status) : null;
      return {
        id: m.id,
        name: m.name || 'Untitled',
        modified: m.modified,
        thumb: m.thumb ?? null,
        client: m.client || null,
        address: m.address || null,
        status: stage?.label ?? null,
        statusColor: stage?.color ?? null,
        estimateTotal: typeof m.estimateTotal === 'number' ? m.estimateTotal : null,
        objects: m.objects ?? 0,
        optionLabel: m.optionLabel || null,
        optionTier: m.optionTier || null,
        stackOf: m.stackOf || null,
        unread: unread.has(m.id),
      };
    });
  },
  async openProject(a: { id: string }) {
    await openSavedProject(a.id);
  },
  async renameProject(a: { id: string; name: string }) {
    const name = String(a.name ?? '').trim();
    if (!name) throw new Error('A project needs a name.');
    await renameProject(a.id, name);
  },
  async duplicateProject(a: { id: string }) {
    return duplicateProject(a.id);
  },
  /** Delete moves the project to the Trash for 30 days (app/trash.ts). */
  async deleteProject(a: { id: string }) {
    if (!(await trashProject(a.id))) throw new Error('That project is no longer on this computer.');
  },
  /** A design and the AI options built from it, to the Trash together. Answers how many moved. */
  async deleteProjects(a: { ids: string[] }) {
    let moved = 0;
    for (const id of Array.isArray(a.ids) ? a.ids.map(String) : []) if (await trashProject(id)) moved++;
    if (!moved) throw new Error('Those projects are no longer on this computer.');
    return moved;
  },
  /** The stacks of AI options fanned out on Home, remembered with the page (the same memory as Studio's Projects). */
  async openStacks() {
    return [...readOpenStacks()];
  },
  async setStackOpen(a: { id: string; open: boolean }) {
    writeOpenStack(String(a.id ?? ''), !!a.open);
  },
  /** Home → Trash: what's there, newest first, and how many days each has left. */
  async listTrash() {
    await purgeExpiredTrash().catch(() => undefined);
    const now = Date.now();
    return (await listTrash()).map<HomeTrashItem>((t) => ({
      key: t.key,
      kind: t.kind,
      name: t.name,
      detail: t.detail || null,
      trashedAt: t.trashedAt,
      daysLeft: trashDaysLeft(t.expiresAt, now),
    }));
  },
  async restoreTrashItem(a: { key: string }) {
    await restoreTrashItem(String(a.key ?? ''));
  },
  async deleteTrashItemForever(a: { key: string }) {
    await deleteTrashItemForever(String(a.key ?? ''));
  },
  async emptyTrash() {
    await emptyTrash();
  },
  async trashDays() {
    return TRASH_DAYS;
  },
  async exportProject(a: { id: string }) {
    await exportSavedProject(a.id);
  },
  async openSample() {
    store.loadProject(buildDemoProject());
  },
  /** Help → Copy App Check token for this PC (MainWindow.CopyAppCheckTokenAsync). A secret: returned, never logged. */
  async appCheckDebugToken() {
    const token = desktopAppCheckToken();
    if (!token) throw new Error('This install has no App Check token. Reload the design view and try again.');
    return token;
  },
  ...captureMethods,
  ...inspectorMethods,
};

export function installHomeBridge(): void {
  onHostEvent<{ id: number; method: string; args?: unknown }>('page-call', (call) => {
    if (!call || typeof call.id !== 'number') return;
    const fn = methods[call.method];
    const reply = (body: Record<string, unknown>) => notifyHost('page-result', { id: call.id, ...body });
    if (!fn) {
      reply({ ok: false, error: `Unknown page method: ${call.method}` });
      return;
    }
    fn(call.args ?? {}).then(
      (value) => reply({ ok: true, value: value ?? null }),
      (e: unknown) => reply({ ok: false, error: e instanceof Error ? e.message : String(e) }),
    );
  });
}
