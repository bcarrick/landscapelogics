// What differs between the Landscape Logics apps that share this code: the web app, Landscape Logics for Windows, and Landscape Logics
// Field's copy of Studio. Each app in apps/ has an edition.tsx, imported here as '@landscapelogics/edition', that
// implements this interface (account sign-in and cloud sync, the Field visits inbox, the AI designer, links to the
// Field app). Platform services (file dialogs, disk access, native HTTP) are in each app's platform.ts instead,
// imported as '@landscapelogics/platform'.
import type { ComponentType, ReactNode } from 'react';
import type { ClientRecord } from '../crm/types';
import type { ProjectMeta } from './persistence';
import type { Project } from '../model/types';
import type { StudioTheme } from './themes';

export type SyncStatus = 'off' | 'syncing' | 'synced' | 'offline' | 'error';

/** Projects and clients saved to the signed-in account. */
export interface CloudSync {
  scheduleProjectUpload(id: string, accountId?: string): void;
  deleteCloudProject(id: string, accountId?: string): Promise<void>;
  uploadClient(c: ClientRecord, accountId?: string): Promise<void>;
  deleteCloudClient(id: string, accountId?: string, previousModified?: number): Promise<void>;
  /**
   * Trash (app/trash.ts): delete a project in the account but keep its newest design so another device can restore
   * it. Returns the kept chunks, 'none' when a newer delete is already there, or null when it couldn't run.
   * Editions without it fall back to deleteCloudProject (no restore from other devices).
   */
  trashCloudProject?(id: string, project: Project, meta: ProjectMeta, accountId?: string): Promise<{ version: number; chunks: number } | 'none' | null>;
  /** Read a trashed project's kept design from the account (restore on a device that didn't trash it). */
  downloadTrashedProject?(id: string, kept: { version: number; chunks: number }, accountId?: string): Promise<Project | null>;
  /** Empty a trashed project's kept design out of the account; false when it's no longer deleted there. */
  purgeCloudProject?(id: string, accountId?: string): Promise<boolean>;
  /** Account-owned Studio appearance; apps without a signed-in account can omit it. */
  saveStudioTheme?(theme: StudioTheme, accountId?: string): Promise<void>;
  /** A hook: where the account's copies stand. */
  useSyncStatus(): { status: SyncStatus; error: string | null; uid: string | null; initialComplete: boolean };
  /** Why the AI assistants can't edit right now (for example, signed out), or null. */
  assistantBlockedReason(): string | null;
}

/** The visits Landscape Logics Field synced to the account, listed live on Home. */
export interface FieldVisitsInbox {
  /** A hook: how many visit revisions are unread, the projects holding them (blue dots on Home), and the list to show
   *  when Field visits is picked on Home. */
  useInbox(projects: ProjectMeta[]): {
    newCount: number;
    unreadProjects: ReadonlySet<string>;
    render(p: { projects: ProjectMeta[]; query: string; onOpenProject: (id: string) => void; onRefresh: () => void }): ReactNode;
  };
}

/** Estimate requests from the designer's own website form (users/{uid}/leads), listed live on Home. */
export interface LeadsInbox {
  /** A hook: how many leads nobody has looked at yet (the blue count), and the inbox to show when Leads is picked on Home. */
  useInbox(): {
    newCount: number;
    render(p: { clients: ClientRecord[]; query: string; onRefresh: () => void; onOpenClients: () => void }): ReactNode;
  };
}

export interface Edition {
  id: 'web' | 'windows' | 'field';
  /** A hook: the screen to show before the app (sign-in, then the first sync with the account), or null once ready. */
  useAccountGate(): ReactNode | null;
  cloud: CloudSync | null;
  /** The signed-in account on Home (sign out, manage access). */
  AccountChip: ComponentType | null;
  /** Appearance preferences provided by the web app. */
  AppearanceSettings?: ComponentType;
  /** Settings → Google Maps key: the signed-in person's own Maps key (editions with the cloud account). */
  MapsKeySettings?: ComponentType;
  fieldVisits: FieldVisitsInbox | null;
  /** Home → Leads: website estimate requests (editions with the cloud account). */
  leads: LeadsInbox | null;
  /** Settings → Website leads: the intake key for the website form (editions with the cloud account). */
  LeadIntakeSettings?: ComponentType;
  /** Settings → AI Routing: Gemini or the designer's own endpoint for each AI feature (editions with the cloud account). */
  AIRoutingSettings?: ComponentType;
  /** Field note summaries reviewed in Landscape Logics Field, for the open project. */
  FieldSummariesList: ComponentType<{ variant?: 'desktop' | 'mobile' }> | null;
  /** The newest of those, sorted with the visit's photos, in the client's Requirements (editions with the cloud account). */
  SiteVisitNotes?: ComponentType | null;
  AiDesignDialog: ComponentType<{ onClose: () => void; initialMode?: 'proposals' | 'edit' }> | null;
  /** Who may use this Landscape Logics (admins only). */
  AccessDialog: ComponentType<{ onClose: () => void }> | null;
  /** "Share with homeowner" on a client's page: a no-account proposal link (src/share/). Needs the cloud account. */
  ShareButton: ComponentType<{ client: ClientRecord; options: ProjectMeta[]; onRefresh: () => void }> | null;
  /** Landscape Logics Field's Studio: the Field app and its visit inbox, served next to this copy. */
  fieldApp: { url: string; inboxUrl(projectId: string): string } | null;
}
