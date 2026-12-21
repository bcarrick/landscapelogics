// Inspector CRM sections: Pipeline stage, Client Directory link, Follow-up reminders,
// Revision / Change-Order checklist, Activity Log, Proposal PDF launcher, and CRM export.
import { useEffect, useRef, useState } from 'react';
import {
  FileText,
  Mail,
  Plus,
  Trash2,
  CheckSquare,
  Square,
  CalendarClock,
  Phone,
  MessageSquare,
  MapPin,
  Sparkles,
  Download,
  UserCheck,
  Flag,
} from 'lucide-react';
import { store, useStore } from '../app/store';
import { uid } from '../lib/random';
import {
  PIPELINE_STAGES,
  LEAD_SOURCES,
  BUDGET_RANGES,
  defaultProjectCrm,
  stageMeta,
  todayISO,
  formatFollowUpBadge,
  type ActivityKind,
  type ClientRecord,
  type OptionTier,
  type ProjectStatus,
} from './types';
import { listClients, onClientListChange, saveClient } from './clients';
import { readAiBrief, readAiPlan, requirementsFor } from './requirements';
import { saveOpenProjectRequirements } from './requirementsActions';
import { SavedDocumentsSection } from './SavedDocuments';
import {
  CRM_EXPORT_PLATFORMS,
  exportProjectForPlatform,
  launchEmailProposal,
  type CrmExportPlatform,
} from './exports';
import { Section, Row, Button, Select, TextInput, cx } from '../ui/kit';
import { edition } from '@landscapelogics/edition';
import { useFeature } from '../app/featureState';
import { fmtMoney } from '../lib/units';

function ensureCrm(d: any) {
  if (!d.crm) d.crm = defaultProjectCrm(d.id);
  return d.crm;
}

function fmtTimestamp(ms: number) {
  try {
    return new Date(ms).toLocaleDateString(undefined, { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
  } catch {
    return '';
  }
}

function activityIcon(kind: ActivityKind) {
  switch (kind) {
    case 'call':
      return <Phone size={11} color="#66d9e8" />;
    case 'email':
      return <Mail size={11} color="#74c0fc" />;
    case 'visit':
      return <MapPin size={11} color="#8ce99a" />;
    case 'proposal':
      return <FileText size={11} color="#ffd43b" />;
    case 'revision':
      return <CheckSquare size={11} color="#b197fc" />;
    case 'status':
      return <Flag size={11} color="#ffa94d" />;
    default:
      return <MessageSquare size={11} color="#a5aeb9" />;
  }
}

/**
 * What the client asked for (shared with the client's other designs when it has a saved client), and the AI brief the
 * Design with AI dialog drafted for this design or built it from.
 */
function RequirementsSection({ crm, client, onSaved }: { crm: ReturnType<typeof defaultProjectCrm>; client: ClientRecord | undefined; onSaved: () => void }) {
  const saved = requirementsFor(crm, client ?? null);
  const [draft, setDraft] = useState(saved);
  const editing = useRef(false);
  useEffect(() => {
    if (!editing.current) setDraft(saved);
  }, [saved]);
  const brief = readAiBrief(crm);
  const plan = readAiPlan(crm);
  const fieldVisits = useFeature('fieldVisits');
  const VisitNotes = fieldVisits ? edition.SiteVisitNotes : null;
  const save = async () => {
    editing.current = false;
    if (draft.trim() === saved) return;
    try {
      await saveOpenProjectRequirements(draft);
      onSaved();
    } catch {
      store.toast('Couldn’t save the requirements. Try again.', 'error');
    }
  };
  return (
    <Section id="crm-requirements" title="Client Requirements" defaultOpen={false} summary={saved ? 'Saved' : undefined}>
      <textarea
        className="input"
        rows={5}
        style={{ width: '100%', resize: 'vertical' }}
        value={draft}
        placeholder="What the client asked for: how they use the yard, must-haves, style, plants they like or hate, kids and pets, problem areas, timeline…"
        onFocus={() => (editing.current = true)}
        onChange={(e) => setDraft(e.target.value)}
        onBlur={() => void save()}
      />
      <div className="crm-empty-mini">
        {client ? `Saved on ${client.name}, so all of their designs share it.` : 'Saved on this design. Link a saved client to share it with their other designs.'} Design with AI starts from it.
      </div>
      {VisitNotes && <VisitNotes />}
      {(brief || plan) && (
        <div className="client-notes-box" style={{ whiteSpace: 'pre-wrap' }}>
          <b>AI brief.</b> {(brief ?? plan)!.brief}
          {brief && (
            <>
              {'\n'}
              <b>Built from:</b> {brief.option.name} ({brief.option.tier}){brief.option.scope.length ? `\n${brief.option.scope.map((x) => `• ${x}`).join('\n')}` : ''}
            </>
          )}
          {!brief && plan && `\n${plan.options.length} drafted option${plan.options.length === 1 ? '' : 's'}: ${plan.options.map((o) => o.name).join(', ')}`}
        </div>
      )}
    </Section>
  );
}

export function ProjectCrmSection() {
  const project = useStore((s) => s.project);
  const crm = { ...defaultProjectCrm(project.id), ...(project.crm ?? {}) };
  const [clients, setClients] = useState<ClientRecord[]>([]);
  const [revText, setRevText] = useState('');
  const [revDelta, setRevDelta] = useState('');
  const [actKind, setActKind] = useState<ActivityKind>('note');
  const [actText, setActText] = useState('');
  const [exportPlatform, setExportPlatform] = useState<CrmExportPlatform>('jobber');

  useEffect(() => {
    void listClients().then(setClients);
  }, [project.id]);
  // Keep the saved clients current (requirements saved from Design with AI, edits from the directory or another device).
  useEffect(() => onClientListChange(() => void listClients().then(setClients)), []);

  const stMeta = stageMeta(crm.status);
  const fuBadge = formatFollowUpBadge(crm.followUpDate);
  const revisions = crm.revisions ?? [];
  const openRevs = revisions.filter((r) => !r.done);
  const openDelta = openRevs.reduce((s, r) => s + (r.costDelta ?? 0), 0);
  const activities = crm.activities ?? [];

  const setStatus = (next: ProjectStatus) => {
    if (next === crm.status) return;
    store.update((d) => {
      const c = ensureCrm(d);
      c.status = next;
      c.activities = [
        { id: uid('act'), date: Date.now(), kind: 'status', text: `Moved stage to ${stageMeta(next).label}` },
        ...(c.activities ?? []),
      ];
    });
  };

  const linkClient = (clientId: string) => {
    const cli = clients.find((c) => c.id === clientId);
    if (!cli) {
      store.update((d) => {
        ensureCrm(d).clientId = undefined;
      });
      return;
    }
    store.update((d) => {
      d.info.client = cli.name;
      d.info.clientPhone = cli.phone;
      d.info.clientEmail = cli.email;
      d.info.address = cli.address || d.info.address;
      const c = ensureCrm(d);
      c.clientId = cli.id;
      if (cli.leadSource) c.leadSource = cli.leadSource;
      if (cli.budgetRange) c.budgetRange = cli.budgetRange;
    });
    store.toast(`Linked client ${cli.name}`, 'success');
  };

  const saveCurrentClientToDirectory = async () => {
    const name = project.info.client.trim();
    if (!name) {
      store.toast('Enter a Client Name first', 'error');
      return;
    }
    const saved = await saveClient({
      id: crm.clientId,
      name,
      phone: project.info.clientPhone,
      email: project.info.clientEmail,
      address: project.info.address,
      leadSource: crm.leadSource ?? '',
      budgetRange: crm.budgetRange ?? '',
    });
    store.update((d) => {
      ensureCrm(d).clientId = saved.id;
    }, { history: false });
    void listClients().then(setClients);
    store.toast(`Saved "${saved.name}" to Client Directory`, 'success');
  };

  const addRevision = () => {
    const text = revText.trim();
    if (!text) return;
    const delta = revDelta.trim() ? Number(revDelta.replace(/[^0-9.\-+]/g, '')) : undefined;
    store.update((d) => {
      const c = ensureCrm(d);
      c.revisions = [
        {
          id: uid('rev'),
          text,
          done: false,
          createdAt: Date.now(),
          ...(delta !== undefined && !isNaN(delta) && delta !== 0 ? { costDelta: delta } : {}),
        },
        ...(c.revisions ?? []),
      ];
      c.activities = [
        { id: uid('act'), date: Date.now(), kind: 'revision', text: `Revision requested: ${text}` },
        ...(c.activities ?? []),
      ];
    });
    setRevText('');
    setRevDelta('');
  };

  const toggleRevision = (id: string) => {
    store.update((d) => {
      const c = ensureCrm(d);
      const item = (c.revisions ?? []).find((r: any) => r.id === id);
      if (item) item.done = !item.done;
    });
  };

  const removeRevision = (id: string) => {
    store.update((d) => {
      const c = ensureCrm(d);
      c.revisions = (c.revisions ?? []).filter((r: any) => r.id !== id);
    });
  };

  const addActivity = () => {
    const text = actText.trim();
    if (!text) return;
    store.update((d) => {
      const c = ensureCrm(d);
      c.activities = [{ id: uid('act'), date: Date.now(), kind: actKind, text }, ...(c.activities ?? [])];
    });
    setActText('');
  };

  return (
    <>
      {/* Pipeline Stage, Option Tier, Follow-up & Quick Proposal Actions */}
      <Section id="crm-pipeline" title="Pipeline & Proposal" defaultOpen={false} summary={stMeta.label}>
        <Row label="Stage">
          <div style={{ display: 'flex', alignItems: 'center', gap: 6, width: '100%' }}>
            <span className="stage-dot" style={{ background: stMeta.color, width: 9, height: 9 }} />
            <Select<ProjectStatus>
              value={crm.status}
              onChange={setStatus}
              options={PIPELINE_STAGES.map((s) => ({ value: s.id, label: s.label }))}
            />
          </div>
        </Row>
        <Row label="Option tier">
          <Select<OptionTier>
            value={crm.optionTier ?? ''}
            onChange={(v) => store.update((d) => void (ensureCrm(d).optionTier = v))}
            options={[
              { value: '', label: 'Standard' },
              { value: 'good', label: 'Good (Option A)' },
              { value: 'better', label: 'Better (Option B)' },
              { value: 'best', label: 'Best (Option C)' },
            ]}
          />
        </Row>
        <Row label="Option label">
          <TextInput
            value={crm.optionLabel ?? ''}
            onChange={(v) => store.update((d) => void (ensureCrm(d).optionLabel = v))}
            placeholder="e.g. Patio + Pergola"
          />
        </Row>
        <Row label="Quote #">
          <TextInput
            value={crm.quoteNumber ?? ''}
            onChange={(v) => store.update((d) => void (ensureCrm(d).quoteNumber = v))}
          />
        </Row>

        <div className="crm-sub-divider" />

        <Row label="Follow-up">
          <div style={{ display: 'flex', alignItems: 'center', gap: 5, width: '100%' }}>
            <input
              className="input"
              type="date"
              value={crm.followUpDate ?? ''}
              onChange={(e) => store.update((d) => void (ensureCrm(d).followUpDate = e.target.value))}
            />
            {fuBadge && <span className={cx('fu-badge', fuBadge.tone)}>{fuBadge.text}</span>}
          </div>
        </Row>
        <div className="crm-quick-dates">
          <CalendarClock size={11} color="var(--text-3)" />
          <button onClick={() => store.update((d) => void (ensureCrm(d).followUpDate = todayISO(1)))}>Tomorrow</button>
          <button onClick={() => store.update((d) => void (ensureCrm(d).followUpDate = todayISO(3)))}>+3d</button>
          <button onClick={() => store.update((d) => void (ensureCrm(d).followUpDate = todayISO(7)))}>+1 wk</button>
          {crm.followUpDate && (
            <button onClick={() => store.update((d) => void ((ensureCrm(d).followUpDate = ''), (ensureCrm(d).followUpNote = '')))}>Clear</button>
          )}
        </div>
        <Row label="Reminder">
          <TextInput
            value={crm.followUpNote ?? ''}
            onChange={(v) => store.update((d) => void (ensureCrm(d).followUpNote = v))}
            placeholder="e.g. Call to review Option B"
          />
        </Row>

        <div className="btn-row" style={{ marginTop: 4 }}>
          <Button
            small
            variant="primary"
            className="grow"
            icon={<Sparkles size={13} />}
            onClick={() => store.set({ dialog: { kind: 'proposal' } })}
          >
            Proposal PDF…
          </Button>
          <Button
            small
            icon={<Mail size={13} />}
            onClick={() => launchEmailProposal(project, store.site())}
          >
            Email
          </Button>
        </div>

        <div className="crm-export-inline">
          <Select<CrmExportPlatform>
            value={exportPlatform}
            onChange={setExportPlatform}
            options={CRM_EXPORT_PLATFORMS.map((p) => ({ value: p.id, label: p.label }))}
          />
          <Button
            small
            icon={<Download size={12} />}
            onClick={() => exportProjectForPlatform(project, store.site(), exportPlatform)}
          >
            Export CSV
          </Button>
        </div>
      </Section>

      <SavedDocumentsSection />

      <RequirementsSection crm={crm} client={clients.find((c) => c.id === crm.clientId)} onSaved={() => void listClients().then(setClients)} />

      {/* Client Directory Link & Lead Info */}
      <Section id="crm-client-link" title="Client Directory Link" defaultOpen={false}>
        <Row label="Saved client">
          <Select
            value={crm.clientId ?? ''}
            onChange={linkClient}
            options={[
              { value: '', label: clients.length ? 'Pick saved client…' : 'No saved clients yet' },
              ...clients.map((c) => ({ value: c.id, label: c.name })),
            ]}
          />
        </Row>
        <Row label="Lead source">
          <Select
            value={crm.leadSource ?? ''}
            onChange={(v) => store.update((d) => void (ensureCrm(d).leadSource = v))}
            options={[{ value: '', label: 'Not set' }, ...LEAD_SOURCES.map((s) => ({ value: s, label: s }))]}
          />
        </Row>
        <Row label="Budget">
          <Select
            value={crm.budgetRange ?? ''}
            onChange={(v) => store.update((d) => void (ensureCrm(d).budgetRange = v))}
            options={[{ value: '', label: 'Not set' }, ...BUDGET_RANGES.map((b) => ({ value: b, label: b }))]}
          />
        </Row>
        <Button small className="btn-block" icon={<UserCheck size={13} />} onClick={() => void saveCurrentClientToDirectory()}>
          {crm.clientId ? 'Update Client in Directory' : 'Save Client to Directory'}
        </Button>
      </Section>

      {/* Client Revision / Change-Order Checklist */}
      <Section id="crm-revisions" title={`Revisions & Change Orders (${openRevs.length} open)`} defaultOpen={false}>
        <div className="crm-rev-add">
          <input
            className="input"
            style={{ flex: 1 }}
            placeholder="Add client request or change order…"
            value={revText}
            onChange={(e) => setRevText(e.target.value)}
            onKeyDown={(e) => e.key === 'Enter' && addRevision()}
          />
          <input
            className="input"
            style={{ width: 62 }}
            placeholder="+$0"
            title="Optional estimated cost impact (e.g. 450 or -200)"
            value={revDelta}
            onChange={(e) => setRevDelta(e.target.value)}
            onKeyDown={(e) => e.key === 'Enter' && addRevision()}
          />
          <button className="btn btn-sm btn-primary" onClick={addRevision} title="Add revision item">
            <Plus size={13} />
          </button>
        </div>

        {revisions.length === 0 ? (
          <div className="crm-empty-mini">Track client feedback like &ldquo;Swap maple for birch&rdquo; or &ldquo;Add 6 path lights&rdquo;.</div>
        ) : (
          <div className="crm-rev-list">
            {revisions.map((r) => (
              <div key={r.id} className={cx('crm-rev-row', r.done && 'done')}>
                <button className="crm-rev-check" onClick={() => toggleRevision(r.id)}>
                  {r.done ? <CheckSquare size={14} color="var(--accent-bright)" /> : <Square size={14} />}
                </button>
                <span className="crm-rev-text">{r.text}</span>
                {r.costDelta !== undefined && r.costDelta !== 0 && (
                  <span className={cx('crm-rev-delta', r.costDelta > 0 ? 'pos' : 'neg')}>
                    {r.costDelta > 0 ? '+' : ''}
                    {fmtMoney(r.costDelta)}
                  </span>
                )}
                <button className="icon-btn" onClick={() => removeRevision(r.id)} title="Remove">
                  <Trash2 size={11} />
                </button>
              </div>
            ))}
          </div>
        )}

        {(openDelta !== 0 || revisions.some((r) => r.done)) && (
          <div className="crm-rev-foot">
            {openDelta !== 0 && (
              <span>
                Open delta:{' '}
                <b>
                  {openDelta > 0 ? '+' : ''}
                  {fmtMoney(openDelta)}
                </b>
              </span>
            )}
            <div className="grow" />
            {revisions.some((r) => r.done) && (
              <button
                className="layer-reset"
                onClick={() =>
                  store.update((d) => {
                    const c = ensureCrm(d);
                    c.revisions = (c.revisions ?? []).filter((r: any) => !r.done);
                  })
                }
              >
                Clear completed
              </button>
            )}
          </div>
        )}
      </Section>

      {/* Timestamped Activity Log */}
      <Section id="crm-activity" title={`Activity Log (${activities.length})`} defaultOpen={false}>
        <div className="crm-act-add">
          <select
            className="input"
            style={{ width: 82 }}
            value={actKind}
            onChange={(e) => setActKind(e.target.value as ActivityKind)}
          >
            <option value="note">Note</option>
            <option value="call">Call</option>
            <option value="email">Email</option>
            <option value="visit">Visit</option>
            <option value="proposal">Quote</option>
            <option value="revision">Rev</option>
          </select>
          <input
            className="input"
            style={{ flex: 1 }}
            placeholder="Log a call, visit, or client note…"
            value={actText}
            onChange={(e) => setActText(e.target.value)}
            onKeyDown={(e) => e.key === 'Enter' && addActivity()}
          />
          <button className="btn btn-sm btn-primary" onClick={addActivity} title="Add log entry">
            <Plus size={13} />
          </button>
        </div>

        {activities.length === 0 ? (
          <div className="crm-empty-mini">No activity logged yet. Stage changes, emails, and proposals are logged automatically.</div>
        ) : (
          <div className="crm-act-list">
            {activities.slice(0, 30).map((a) => (
              <div key={a.id} className="crm-act-item">
                <span className="crm-act-ic">{activityIcon(a.kind)}</span>
                <div className="crm-act-body">
                  <div className="crm-act-text">{a.text}</div>
                  <div className="crm-act-time">{fmtTimestamp(a.date)}</div>
                </div>
              </div>
            ))}
          </div>
        )}
      </Section>
    </>
  );
}
