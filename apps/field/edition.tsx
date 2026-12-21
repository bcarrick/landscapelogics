// Landscape Logics Field's copy of Studio (see editionTypes.ts): projects stay in this browser, and Studio links to the
// Field app and its visit inbox, which server/serve.mjs serves next to it at /field/.
import type { Edition } from '@landscapelogics/studio/app/editionTypes';

export const edition: Edition = {
  id: 'field',
  useAccountGate: () => null,
  cloud: null,
  AccountChip: null,
  fieldVisits: null,
  leads: null,
  FieldSummariesList: null,
  SiteVisitNotes: null,
  AiDesignDialog: null,
  AccessDialog: null,
  ShareButton: null,
  fieldApp: {
    url: '/field/',
    inboxUrl: (projectId) => `/field/inbox?project=${encodeURIComponent(projectId)}`,
  },
};
