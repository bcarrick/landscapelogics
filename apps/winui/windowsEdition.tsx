// Landscape Logics for Windows' edition (see editionTypes.ts), the same as the web app's: Google sign-in (through the default
// browser; see cloud/desktopSignIn.ts) with the access list, projects and clients synced to the account in Firestore,
// the live Field visits inbox, reviewed field summaries and the AI designer.
import { useEffect, useState } from 'react';
import { notifyHost } from './host';
import type { Edition } from '@landscapelogics/studio/app/editionTypes';
import { useAuth, currentUser } from '@landscapelogics/studio/cloud/auth';
import { startUserSession } from '@landscapelogics/studio/cloud/session';
import {
  scheduleProjectUpload,
  deleteCloudProject,
  trashCloudProject,
  downloadTrashedProject,
  purgeCloudProject,
  uploadClient,
  deleteCloudClient,
  useSyncStatus,
} from '@landscapelogics/studio/cloud/sync';
import { automaticFieldVisitImportReady } from '@landscapelogics/studio/cloud/projectSync';
import { useFieldVisits } from '@landscapelogics/studio/cloud/fieldVisits';
import { unreadFieldProjectIds } from '@landscapelogics/studio/cloud/fieldVisitModel';
import { SignIn, SignInBusy } from '@landscapelogics/studio/ui/SignIn';
import { AccountChip } from '@landscapelogics/studio/ui/AccountChip';
import { AccessDialog } from '@landscapelogics/studio/ui/AccessDialog';
import { FieldSummariesList, SiteVisitNotes } from '@landscapelogics/studio/ui/FieldSummaries';
import { FieldVisitsInbox, newVisitCount, useAutomaticFieldVisitImports, useFieldVisitSeen } from '@landscapelogics/studio/ui/FieldVisits';
import { AiDesignDialog } from '@landscapelogics/studio/ai/AiDesignDialog';
import { ShareButton } from '@landscapelogics/studio/share/ShareButton';
import { AppearanceSettings, useStudioTheme } from '@landscapelogics/studio/ui/AppearanceSettings';
import { MapsKeySettings } from '@landscapelogics/studio/ui/MapsKeySettings';
import { LeadIntakeSettings } from '@landscapelogics/studio/ui/LeadIntakeSettings';
import { AIRoutingSettings } from '@landscapelogics/studio/ui/AIRoutingSettings';
import { LeadsInbox } from '@landscapelogics/studio/ui/LeadsInbox';
import { useLeads } from '@landscapelogics/studio/cloud/leads';
import { unreadLeadCount } from '@landscapelogics/studio/cloud/leadModel';
import { saveStudioPreference, stopStudioPreferences, useStudioPreferenceStatus } from '@landscapelogics/studio/cloud/studioPreferences';

function AccountAppearanceSettings() {
  const status = useStudioPreferenceStatus();
  return <AppearanceSettings status={status} saveTheme={saveStudioPreference} />;
}

/** Sign in, then switch to the account's storage and merge with the cloud before showing the projects.
 *  A slow or offline connection doesn't block: after 12 s the app opens and sync carries on. */
function useAccountGate() {
  useStudioTheme();
  const auth = useAuth();
  const userId = auth.status === 'signed-in' ? auth.user?.uid ?? null : null;
  const [readyFor, setReadyFor] = useState<string | null>(null);
  const [progress, setProgress] = useState('Opening your projects…');
  const automaticVisits = useFieldVisits();
  const sync = useSyncStatus();
  // Synced visits land in the projects whether or not the Field visits list is switched on (that switch only hides
  // the list), so a visit saved on a phone is never left waiting for a click.
  useAutomaticFieldVisitImports(
    automaticVisits.uid,
    automaticVisits.state,
    automaticFieldVisitImportReady(true, automaticVisits.uid, readyFor, sync),
  );
  useFieldVisitSeen(automaticVisits.uid, automaticVisits.state);
  // The native Home (HomePage.cs) draws its own cards: tell it to reload when a visit arrives or is opened, so its
  // blue "New" dots stay current.
  const visitKey = automaticVisits.state.status === 'ready'
    ? automaticVisits.state.items.map((v) => `${v.id}:${v.revision}:${v.seenRevision}`).join('|')
    : '';
  useEffect(() => {
    if (visitKey) notifyHost('home-refresh', {});
  }, [visitKey]);
  useEffect(() => {
    if (!userId || !auth.user) {
      stopStudioPreferences();
      setReadyFor(null);
      return;
    }
    let cancelled = false;
    setProgress('Opening your projects…');
    const timeout = new Promise((r) => setTimeout(r, 12_000));
    void Promise.race([startUserSession(auth.user, (m) => !cancelled && setProgress(m)), timeout])
      .catch(() => undefined)
      .finally(() => {
        if (!cancelled) setReadyFor(userId);
      });
    return () => {
      cancelled = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [userId]);

  if (auth.status === 'loading') return <SignInBusy message="Loading…" />;
  if (auth.status !== 'signed-in') return <SignIn auth={auth} />;
  if (readyFor !== userId) return <SignInBusy message={progress} />;
  return null;
}

export const edition: Edition = {
  id: 'windows',
  useAccountGate,
  cloud: {
    scheduleProjectUpload,
    deleteCloudProject,
    trashCloudProject,
    downloadTrashedProject,
    purgeCloudProject,
    uploadClient,
    deleteCloudClient,
    saveStudioTheme: saveStudioPreference,
    useSyncStatus,
    assistantBlockedReason: () => (currentUser() ? null : 'Landscape Logics is signed out. Ask the user to sign in, then try again.'),
  },
  AccountChip,
  AppearanceSettings: AccountAppearanceSettings,
  MapsKeySettings,
  LeadIntakeSettings,
  AIRoutingSettings,
  leads: {
    useInbox() {
      const leads = useLeads();
      return {
        newCount: leads.state.status === 'ready' ? unreadLeadCount(leads.state.items) : 0,
        render: (p) => <LeadsInbox uid={leads.uid} state={leads.state} {...p} />,
      };
    },
  },
  fieldVisits: {
    useInbox(projects) {
      const visits = useFieldVisits();
      const ids = new Set(projects.map((p) => p.id));
      return {
        newCount: newVisitCount(visits.state, projects),
        unreadProjects: visits.state.status === 'ready' ? unreadFieldProjectIds(visits.state.items, ids) : new Set<string>(),
        render: (p) => <FieldVisitsInbox uid={visits.uid} state={visits.state} {...p} />,
      };
    },
  },
  FieldSummariesList,
  SiteVisitNotes,
  AiDesignDialog,
  AccessDialog,
  ShareButton,
  fieldApp: null,
};
