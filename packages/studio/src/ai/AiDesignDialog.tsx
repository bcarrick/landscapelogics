// AI Design dialog (Gemini via Firebase AI Logic).
//   Proposals: idea cards for this yard show at once (instant starters, then fresh ideas from Gemini, ai/ideas.ts);
//              the designer picks some, adds the client's wishes and how the options should differ →
//              Gemini drafts a brief and Good / Better / Best options → you edit or remix them, or add more ideas → each
//              option is built on its own copy of the "before" (the captured design stays untouched), live in
//              the editor, saved as a linked design option for the same client.
//   Edit:      a plain request ("move the patio 4 ft east, add a fire pit") applied to the open design.
//   Saved:     every set of options and every edit, kept with the design (crm/aiHistory.ts): open a set again to
//              edit or build it, show it to the client, or go back to the design as it was before an edit.
// The customer input is kept as the client's requirements and every drafted set of options in the design's history
// as soon as Gemini drafts it, with the designer's edits as they're made, so closing the dialog loses nothing and
// reopening needs no new AI call. Each built option keeps its brief and a link back (crm/requirements.ts).
import { useEffect, useMemo, useRef, useState } from 'react';
import { Sparkles, Square, Check, AlertTriangle, Wrench, FolderOpen, History, MonitorPlay } from 'lucide-react';
import { store, useStore } from '../app/store';
import { flushSave, duplicateProjectAsOption, loadProject, updateSavedProjectCrm } from '../app/persistence';
import { getClient } from '../crm/clients';
import { latestFieldSummary } from '../cloud/fieldSummaries';
import { aiDialogPrefill, makeAiBrief, readAiBrief } from '../crm/requirements';
import {
  addAiEdit,
  addOptionSet,
  markOptionBuilt,
  optionsToBuild,
  readAiEdits,
  readOptionSets,
  removeAiEdit,
  removeOptionSet,
  renameOptionSet,
  setPlan as planOfSet,
  setTitle,
  updateOptionSet,
  MAX_OPTIONS,
  defaultClientPicks,
  type AiEditRecord,
  type AiOptionSet,
} from '../crm/aiHistory';
import { loadVersionProject, saveVersionToAccount } from '../cloud/versions';
import type { DesignVersion } from '../cloud/versionsModel';
import { restoreInto } from '../ui/VersionHistory';
import { OptionSetShowcase, SavedAiEdits, SavedOptionSets, useBuiltDesigns } from './AiHistory';
import { restoreTrashItem, trashKey } from '../app/trash';
import { saveOpenProjectRequirements } from '../crm/requirementsActions';
import { defaultProjectCrm } from '../crm/types';
import { uid } from '../lib/random';
import { Modal } from '../ui/Dialogs';
import { Markdown } from './Markdown';
import { Button, Segmented, ViewTransition, requestConfirm } from '../ui/kit';
import { planProposals, runDesignAgent, optionInstructions, explainAiError, isBillingError, lastModelUsed, modelOrder, suggestIdeas, remixOption, BUILD_MODEL, DEFAULT_PLAN_STYLE, type ProposalPlan, type PlanStyle, type Tier, type AgentEvent } from './gemini';
import { wantedCount } from './designPrompts';
import { IDEAS_FRESH_MS, ideaToOption, readSavedIdeas, starterIdeas, writeSavedIdeas, type DesignIdea, type RemixKind } from './ideas';
import { IdeaBoard, MoreIdeas, OptionBoard, StyleCards, VibeChips, TIER_COLOR as TIER_COLOR_OF, type BuiltNote } from './ProposalIdeas';
import { runAgentTool } from '../agent/agentTools';

type Mode = 'proposals' | 'edit' | 'history';
type Phase = 'input' | 'planning' | 'review' | 'building' | 'done';

const PER_TIER_KEY = 'landscapelogics.aiOptionsPerTier';
const TIER_LABEL: Record<Tier, string> = { good: 'Good', better: 'Better', best: 'Best', custom: 'Custom' };
const STYLE_LABEL: Record<PlanStyle, { label: string; title: string; note: string }> = {
  ideas: { label: 'Different ideas', title: 'A different design idea for each option, at rising budgets', note: 'Different design ideas at rising budgets' },
  sizes: { label: 'One plan, three sizes', title: 'One design at three sizes: each tier keeps the one below and adds to it', note: 'One design at three sizes, each adding to the last' },
};
const TOOL_LABEL: Record<string, string> = {
  get_design: 'Reading the design',
  search_catalog: 'Searching the catalog',
  add_object: 'Adding',
  add_opening: 'Adding a door/window',
  place_plants: 'Planting',
  place_items: 'Placing objects',
  update_object: 'Adjusting',
  delete_objects: 'Removing',
  set_terrain: 'Shaping terrain',
  set_environment: 'Setting the scene',
  render_plan: 'Checking the plan',
  render_3d: 'Checking in 3D',
  get_quantities: 'Pricing it out',
};

function describeCall(name: string, args: any): string {
  const base = TOOL_LABEL[name] ?? name;
  if (name === 'add_object') return `${base} ${args?.name || args?.kind || args?.type || ''}`.trim();
  if (name === 'place_plants') return `${base} ${args?.species ?? ''}`.trim();
  if (name === 'place_items') return `${base}: ${args?.item ?? ''}`.trim();
  if (name === 'search_catalog') return `${base} (${args?.catalog}${args?.query ? `: ${args.query}` : ''})`;
  return base;
}

interface LogLine {
  id: number;
  text: string;
  tone: 'info' | 'ok' | 'err' | 'say';
}
interface BuiltOption {
  id: string;
  name: string;
  summary: string;
  error?: string;
}

export function AiDesignDialog({ onClose, initialMode }: { onClose: () => void; initialMode?: Mode }) {
  const project = useStore((s) => s.project);
  const [mode, setMode] = useState<Mode>(initialMode ?? 'proposals');
  const [phase, setPhase] = useState<Phase>('input');
  const [input, setInput] = useState('');
  const [tiers, setTiers] = useState<Record<Tier, boolean>>({ good: true, better: true, best: true, custom: false });
  const [plan, setPlan] = useState<ProposalPlan | null>(null);
  const [style, setStyle] = useState<PlanStyle>(() => readOptionSets(project.crm)[0]?.style ?? DEFAULT_PLAN_STYLE);
  /** options per tier: 3 drafts nine for the designer, who picks which the client sees (remembered per browser) */
  const [perTier, setPerTierState] = useState<number>(() => {
    try {
      return localStorage.getItem(PER_TIER_KEY) === '1' ? 1 : 3;
    } catch {
      return 3;
    }
  });
  const setPerTier = (n: number) => {
    setPerTierState(n);
    try {
      localStorage.setItem(PER_TIER_KEY, String(n));
    } catch {
      /* ignore */
    }
  };
  const [include, setInclude] = useState<boolean[]>([]);
  const [log, setLog] = useState<LogLine[]>([]);
  const [built, setBuilt] = useState<BuiltOption[]>([]);
  /** set when an AI edit ran without a saved version to go back to (Saved → AI edits has no Go back for it) */
  const [noGoBack, setNoGoBack] = useState(false);
  const [error, setError] = useState('');
  const [status, setStatus] = useState('');
  /** the saved set being reviewed or built, and the design it's saved on */
  const [setId, setSetId] = useState<string | null>(null);
  const setHome = useRef<string | null>(null);
  const [showing, setShowing] = useState<AiOptionSet | null>(null);
  /** on a design option the AI built: the sets on the design it was built from */
  const [sourceSets, setSourceSets] = useState<{ id: string; name: string; sets: AiOptionSet[] } | null>(null);
  const [historyTab, setHistoryTab] = useState<'options' | 'edits'>('options');
  const [clientName, setClientName] = useState<string | undefined>(undefined);
  const abort = useRef<AbortController | null>(null);
  const doneCount = useRef(0);
  const logRef = useRef<HTMLDivElement>(null);
  const nextId = useRef(1);
  const beforeName = useRef(project.name);
  // Idea cards (ai/ideas.ts): instant starters from the design and the input, plus fresh ideas from Gemini, asked
  // for as soon as the form opens and kept on the design (crm.aiIdeas) so reopening shows them with no new call.
  const [designText, setDesignText] = useState('');
  const [aiIdeas, setAiIdeas] = useState<DesignIdea[]>(() => readSavedIdeas(project.crm)?.ideas ?? []);
  const [ideasBusy, setIdeasBusy] = useState(false);
  const [ideasNote, setIdeasNote] = useState('');
  const [picked, setPicked] = useState<DesignIdea[]>([]);
  const [starterInput, setStarterInput] = useState('');
  const [prefilled, setPrefilled] = useState(false);
  const [remixing, setRemixing] = useState<{ index: number; how: RemixKind } | null>(null);
  const [progress, setProgress] = useState<{ name: string; state: 'wait' | 'now' | 'ok' | 'err' }[]>([]);
  const ideasAsked = useRef(false);
  const ideasAbort = useRef<AbortController | null>(null);

  const sets = readOptionSets(project.crm);
  const builtNow = useBuiltDesigns(sets);
  const edits = readAiEdits(project.crm);
  const latest = sets[0] ?? null;
  const brief = readAiBrief(project.crm);
  const sourceId = brief?.sourceId && brief.sourceId !== project.id ? brief.sourceId : null;

  // On a built option with no sets of its own, show the sets of the design it came from.
  useEffect(() => {
    let live = true;
    setSourceSets(null);
    if (!sourceId) return;
    void loadProject(sourceId).then((src) => {
      if (live && src) setSourceSets({ id: src.id, name: src.name, sets: readOptionSets(src.crm) });
    });
    return () => {
      live = false;
    };
  }, [sourceId, project.id]);

  // Start from the client's saved requirements, else what the CRM already knows about the client, plus the site
  // visit brief Dan reviewed on the phone (walk and talk notes, sorted).
  useEffect(() => {
    let live = true;
    void (async () => {
      const crm = project.crm;
      const [cli, visitBrief] = await Promise.all([crm?.clientId ? getClient(crm.clientId) : null, latestFieldSummary(project)]);
      if (live && cli?.name) setClientName(cli.name);
      const text = aiDialogPrefill(project.info.notes, crm, cli, visitBrief);
      if (live && text) setInput((v) => v || text);
    })().finally(() => live && setPrefilled(true));
    return () => {
      live = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    logRef.current?.scrollTo({ top: logRef.current.scrollHeight });
  }, [log]);

  // The design summary the starter ideas read (what the yard has and lacks). A local call, no AI.
  useEffect(() => {
    let live = true;
    setAiIdeas(readSavedIdeas(store.get().project.crm)?.ideas ?? []);
    setPicked([]);
    void runAgentTool('get_design', {})
      .then((r) => live && setDesignText(r.text))
      .catch(() => null);
    return () => {
      live = false;
    };
  }, [project.id]);

  // Starters follow the customer input as it's typed ("kids" brings Play lawn), a moment after the last keystroke.
  useEffect(() => {
    const t = window.setTimeout(() => setStarterInput(input), 350);
    return () => window.clearTimeout(t);
  }, [input]);
  const starters = useMemo(() => starterIdeas(designText, starterInput), [designText, starterInput]);
  /** every idea on screen: picked ones stay even when the input no longer suggests them */
  const allIdeas = useMemo(() => {
    const seen = new Set<string>();
    const key = (i: DesignIdea) => i.name.toLowerCase();
    return [...starters, ...aiIdeas.slice(0, 12), ...picked].filter((i) => (seen.has(key(i)) ? false : (seen.add(key(i)), true)));
  }, [starters, aiIdeas, picked]);
  const latestIdeas = useRef(allIdeas);
  latestIdeas.current = allIdeas;
  const latestAi = useRef(aiIdeas);
  latestAi.current = aiIdeas;

  /** Ask Gemini for fresh ideas; `more` adds a new batch to the ones shown, otherwise they replace the saved ones. */
  const askIdeas = async (more: boolean) => {
    ideasAbort.current?.abort();
    const ctl = (ideasAbort.current = new AbortController());
    const designId = store.get().project.id;
    setIdeasBusy(true);
    setIdeasNote('');
    try {
      const avoid = [...latestIdeas.current, ...latestAi.current].map((i) => i.name);
      const got = await suggestIdeas({ customerInput: input, budget, zone: project.site.zone ?? undefined, avoid }, ctl.signal);
      if (ctl.signal.aborted || store.get().project.id !== designId) return;
      const next = more ? [...got, ...latestAi.current] : got;
      setAiIdeas(next);
      store.update(
        (d) => {
          if (!d.crm) d.crm = defaultProjectCrm(d.id);
          writeSavedIdeas(d.crm, next);
        },
        { history: false },
      );
      void flushSave();
    } catch (e) {
      if ((e as Error)?.name === 'AbortError' || ctl.signal.aborted) return;
      setIdeasNote(explainAiError(e));
    } finally {
      if (ideasAbort.current === ctl) {
        ideasAbort.current = null;
        setIdeasBusy(false);
      }
    }
  };

  // Fresh ideas the moment the options form opens (once the client's requirements are filled in), unless this
  // design already has recent ones.
  useEffect(() => {
    if (!prefilled || mode !== 'proposals' || ideasAsked.current) return;
    ideasAsked.current = true;
    const saved = readSavedIdeas(store.get().project.crm);
    if (saved && Date.now() - saved.created < IDEAS_FRESH_MS) return;
    void askIdeas(false);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [prefilled, mode]);
  useEffect(() => () => ideasAbort.current?.abort(), []);

  const togglePick = (id: string) => {
    const idea = allIdeas.find((i) => i.id === id);
    if (!idea) return;
    setPicked((list) => (list.some((i) => i.id === id) ? list.filter((i) => i.id !== id) : [...list, idea]));
  };

  const budget = project.crm?.budgetRange || (project.crm?.budgetTarget ? `$${project.crm.budgetTarget.toLocaleString()}` : '');
  const pickedTiers = (Object.keys(tiers) as Tier[]).filter((t) => tiers[t]);
  const busy = phase === 'planning' || phase === 'building';

  const push = (text: string, tone: LogLine['tone'] = 'info') => setLog((l) => [...l.slice(-300), { id: nextId.current++, text, tone }]);
  const onEvent = (e: AgentEvent) => {
    if (e.kind === 'tool') push(describeCall(e.name, e.args));
    else if (e.kind === 'tool-result' && !e.ok) push(`${e.name}: ${e.text}`, 'err');
    else if (e.kind === 'text') push(e.text, 'say');
  };

  const fail = (e: unknown, back: Phase) => {
    if ((e as Error)?.name === 'AbortError') {
      push('Stopped.', 'err');
      setPhase(back === 'input' && built.length ? 'done' : back);
      return;
    }
    setError(explainAiError(e));
    setPhase(back);
  };

  /** Keep the designer's edits to the set under review in the design's history, so they outlast the dialog. */
  const keepPlan = (p: ProposalPlan, customerInput: string) => {
    const id = setId;
    if (!id || setHome.current !== store.get().project.id) return;
    store.update(
      (d) => {
        if (!d.crm) d.crm = defaultProjectCrm(d.id);
        updateOptionSet(d.crm, id, p, customerInput);
      },
      { history: false },
    );
  };

  // Edits in the review step are kept as they're made (a moment after the last keystroke, and on close).
  const pendingKeep = useRef<(() => void) | null>(null);
  useEffect(() => {
    if (phase !== 'review' || !plan || !setId) return;
    const run = () => {
      pendingKeep.current = null;
      keepPlan(plan, input);
    };
    pendingKeep.current = run;
    const t = window.setTimeout(run, 700);
    return () => window.clearTimeout(t);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [plan, phase, setId]);
  useEffect(() => () => pendingKeep.current?.(), []);

  // ---- proposals: step 1, plan
  const makePlan = async () => {
    setError('');
    setPhase('planning');
    setStatus(picked.length ? `Turning ${picked.length === 1 ? 'your idea' : `your ${picked.length} ideas`} into options…` : 'Reading the property and coming up with options…');
    const ctl = (abort.current = new AbortController());
    try {
      // The customer input is the client's requirements: keep it before the AI call, so it's saved even if that fails.
      await saveOpenProjectRequirements(input).catch(() => null);
      const picks = picked.map((i) => ({ name: i.name, pitch: i.pitch, scope: i.scope }));
      const drafted = await planProposals({ customerInput: input, tiers: pickedTiers, budget, zone: project.site.zone ?? undefined, style, picks, perTier }, ctl.signal);
      // With several per tier, the first idea at each tier starts as the client's pick; the designer changes it.
      const firstPicks = defaultClientPicks(drafted.options);
      const p: ProposalPlan = { ...drafted, options: drafted.options.map((o, i) => (firstPicks[i] ? { ...o, shown: true } : o)) };
      // Saved in the design's history right away: closing the dialog now loses nothing.
      const id = uid('aiset');
      store.update(
        (d) => {
          if (!d.crm) d.crm = defaultProjectCrm(d.id);
          addOptionSet(d.crm, { id, plan: p, customerInput: input, model: lastModelUsed(), style: p.style ?? style });
        },
        { history: false },
      );
      setHome.current = store.get().project.id;
      setSetId(id);
      void flushSave();
      setPlan(p);
      setInclude(firstPicks.some(Boolean) ? firstPicks : p.options.map(() => true));
      setPhase('review');
    } catch (e) {
      fail(e, 'input');
    } finally {
      abort.current = null;
      setStatus('');
    }
  };

  // ---- proposals: reopen a set drafted earlier (no AI call). Options already built start unticked.
  const openSet = (s: AiOptionSet, only?: number) => {
    setError('');
    setMode('proposals');
    if (s.input.trim()) setInput(s.input);
    setHome.current = project.id;
    setSetId(s.id);
    setPlan(planOfSet(s));
    if (s.style) setStyle(s.style);
    // Options whose design was deleted for good count as not built; one in the Trash can be restored instead.
    setInclude(only === undefined ? optionsToBuild(s, builtNow.states) : s.options.map((_, i) => i === only));
    setPhase('review');
  };

  const restoreBuilt = async (designId: string) => {
    try {
      await restoreTrashItem(trashKey('project', designId));
      store.toast('Restored the design to your projects.', 'success');
    } catch (e) {
      store.toast(e instanceof Error ? e.message : String(e), 'error');
    }
  };

  const openDesign = async (id: string) => {
    setShowing(null);
    pendingKeep.current?.();
    await flushSave();
    const p = await loadProject(id);
    if (p) store.loadProject(p);
    else store.toast('That design is no longer in your projects.', 'error');
  };

  const renameSet = (s: AiOptionSet, title: string) =>
    store.update((d) => d.crm && renameOptionSet(d.crm, s.id, title), { history: false });

  const removeSet = async (s: AiOptionSet) => {
    const ok = await requestConfirm({
      title: 'Remove saved option set?',
      message: `Remove "${setTitle(s)}" from this design's saved options? Any designs already built from it stay in your projects.`,
      confirmLabel: 'Remove',
      danger: true,
    });
    if (!ok) return;
    store.update((d) => d.crm && removeOptionSet(d.crm, s.id), { history: false });
    if (setId === s.id) setSetId(null);
  };

  const removeEdit = (e: AiEditRecord) => store.update((d) => d.crm && removeAiEdit(d.crm, e.id), { history: false });

  const goBackBefore = async (e: AiEditRecord) => {
    if (!e.versionId) return;
    const ok = await requestConfirm({
      title: 'Restore before AI edit?',
      message: `Put the design back the way it was just before "${e.request.slice(0, 140)}"? Everything changed since then goes back too. Your current state is kept in Version history first, and Undo reverses it.`,
      confirmLabel: 'Restore design',
    });
    if (!ok) return;
    try {
      setStatus('Loading the design from before the edit…');
      const version = await loadVersionProject({ id: e.versionId, projectId: project.id } as DesignVersion);
      await restoreInto(version, e.created);
      store.toast('The design is back to how it was before that edit. Undo takes it back.', 'success');
    } catch (err) {
      setError(`Could not go back: ${err instanceof Error ? err.message : String(err)}`);
    } finally {
      setStatus('');
    }
  };

  // ---- proposals: step 2, build each option on a copy of the before
  const buildOptions = async () => {
    if (!plan) return;
    setError('');
    setBuilt([]);
    setLog([]);
    setPhase('building');
    doneCount.current = 0;
    const ctl = (abort.current = new AbortController());
    try {
      pendingKeep.current = null;
      keepPlan(plan, input); // with the designer's edits to names, budgets and scope
      await flushSave();
      const before = store.get().project;
      beforeName.current = before.name;
      const currentSet = setId && setHome.current === before.id ? setId : null;
      const chosen = plan.options.map((opt, at) => ({ opt, at })).filter((_, i) => include[i]);
      setProgress(chosen.map(({ opt }) => ({ name: opt.name, state: 'wait' })));
      const mark = (i: number, state: 'now' | 'ok' | 'err') => setProgress((list) => list.map((x, j) => (j === i ? { ...x, state } : x)));
      for (const [i, { opt, at }] of chosen.entries()) {
        if (ctl.signal.aborted) break;
        setStatus(`Building option ${i + 1} of ${chosen.length}: ${opt.name}`);
        push(`— ${TIER_LABEL[opt.tier]}: ${opt.name} —`, 'ok');
        mark(i, 'now');
        const copy = await duplicateProjectAsOption(before.id, {
          name: `${before.name} – ${opt.name}`,
          optionTier: opt.tier === 'custom' ? '' : opt.tier,
          optionLabel: `${TIER_LABEL[opt.tier]} · ${opt.name}`,
        });
        if (!copy) throw new Error('Could not copy the design. Save it and try again.');
        // The set remembers the design each option was built into, so the history can open it later.
        if (currentSet) {
          await updateSavedProjectCrm(before.id, (crm) => void markOptionBuilt(crm, currentSet, at, { id: copy.id, name: copy.name }));
          await flushSave();
        }
        store.loadProject(copy);
        // The copy says which design it was built from straight away, so it stacks with it on the Projects page
        // even if the build stops part way (crm/projectStacks.ts).
        const from = { sourceId: before.id, ...(currentSet ? { setId: currentSet } : {}) };
        store.update((d) => void (d.crm && (d.crm.aiBrief = makeAiBrief(plan, opt, Date.now(), from))), { history: false });
        try {
          const summary = await runDesignAgent({ instructions: optionInstructions(plan, opt, input), budget: opt.budget, onEvent, signal: ctl.signal });
          push(summary, 'say');
          store.update(
            (d) => {
              if (!d.crm) return;
              d.crm.aiBrief = makeAiBrief(plan, opt, Date.now(), from);
              d.crm.activities = [
                { id: uid('act'), date: Date.now(), kind: 'revision', text: `AI (${lastModelUsed()}) built "${opt.name}" from "${before.name}". ${summary.slice(0, 400)}` },
                ...(d.crm.activities ?? []),
              ];
              d.info.notes = [d.info.notes, `${opt.name}: ${opt.summary}\n${opt.scope.map((s) => `• ${s}`).join('\n')}`].filter(Boolean).join('\n\n');
            },
            { history: false },
          );
          doneCount.current++;
          mark(i, 'ok');
          setBuilt((b) => [...b, { id: copy.id, name: copy.name, summary }]);
        } catch (e) {
          if ((e as Error)?.name === 'AbortError') throw e;
          const msg = explainAiError(e);
          push(msg, 'err');
          mark(i, 'err');
          setBuilt((b) => [...b, { id: copy.id, name: copy.name, summary: '', error: msg }]);
          // Billing, quota, App Check and setup errors will fail every remaining option the same way: stop here.
          if (isBillingError(e) || /\b429\b|RESOURCE_EXHAUSTED|quota|appCheck\/|App attestation|SERVICE_DISABLED/i.test((e as Error)?.message ?? '')) {
            const left = chosen.length - i - 1;
            if (left > 0) push(`Stopped: the remaining ${left} option${left === 1 ? ' was' : 's were'} not started.`, 'err');
            break;
          }
        } finally {
          store.set({ dirty: true });
          await flushSave();
        }
      }
      setPhase('done');
      const ok = doneCount.current;
      if (ok) store.toast(`Built ${ok} AI design option${ok === 1 ? '' : 's'}`, 'success');
    } catch (e) {
      fail(e, 'done');
    } finally {
      abort.current = null;
      setStatus('');
    }
  };

  // ---- edit mode: apply a request to the open design
  // Every edit is kept in the design's history with what Gemini did, and (signed in) a copy of the design from just
  // before it, so it can be put back later even after Undo history is gone.
  const applyEdit = async () => {
    setError('');
    setLog([]);
    setPhase('building');
    setNoGoBack(false);
    const request = input.trim();
    const designId = store.get().project.id;
    setStatus('Keeping a copy of the design first…');
    const ctl = (abort.current = new AbortController());
    const keepEdit = (summary: string, ok: boolean, versionId?: string) => {
      if (store.get().project.id !== designId) return;
      store.update(
        (d) => {
          if (!d.crm) d.crm = defaultProjectCrm(d.id);
          addAiEdit(d.crm, { id: uid('aiedit'), created: Date.now(), request, summary, ok, model: lastModelUsed() || undefined, ...(versionId ? { versionId } : {}) });
        },
        { history: false },
      );
      void flushSave();
    };
    let versionId: string | undefined;
    // The whole AI edit is one undo step (each tool call would otherwise be its own, and push older history out).
    store.begin('AI edit');
    try {
      await flushSave();
      const v = await Promise.race([
        saveVersionToAccount({ project: store.get().project, reason: 'manual', label: `Before AI edit: ${request.slice(0, 80)}` }).catch(() => null),
        new Promise<null>((r) => window.setTimeout(() => r(null), 15000)),
      ]);
      versionId = v?.id;
      setStatus('Editing the design…');
      const summary = await runDesignAgent({
        instructions: `Make these changes to the open design, keeping everything else as it is:\n"""${request}"""`,
        onEvent,
        signal: ctl.signal,
      });
      push(summary, 'say');
      keepEdit(summary, true, versionId);
      setNoGoBack(!versionId);
      setPhase('done');
    } catch (e) {
      const stopped = (e as Error)?.name === 'AbortError';
      keepEdit(stopped ? 'Stopped before it finished. Some changes may have been made.' : explainAiError(e), false, versionId);
      fail(e, 'input');
    } finally {
      store.commit();
      abort.current = null;
      setStatus('');
    }
  };

  const editOption = (i: number, patch: Partial<ProposalPlan['options'][number]>) =>
    setPlan((p) => (p ? { ...p, options: p.options.map((o, j) => (j === i ? { ...o, ...patch } : o)) } : p));

  /** Redraft one option with Gemini (another idea, cheaper, bigger); the rest of the set stays as it is. */
  const remix = async (i: number, how: RemixKind) => {
    if (!plan || remixing) return;
    setError('');
    setRemixing({ index: i, how });
    const ctl = (abort.current = new AbortController());
    try {
      const o = await remixOption(plan, i, how, input, ctl.signal);
      setPlan((p) => (p ? { ...p, options: p.options.map((x, j) => (j === i ? o : x)) } : p));
      setInclude((s) => s.map((x, j) => (j === i ? true : x)));
    } catch (e) {
      if ((e as Error)?.name !== 'AbortError') setError(explainAiError(e));
    } finally {
      if (abort.current === ctl) abort.current = null;
      setRemixing(null);
    }
  };

  /** An idea added to the set as one more option (Custom tier), with no AI call. */
  const addIdea = (idea: DesignIdea) => {
    if (!plan || plan.options.length >= MAX_OPTIONS) return;
    setPlan((p) => (p ? { ...p, options: [...p.options, ideaToOption(idea)] } : p));
    setInclude((s) => [...s, true]);
  };

  // Only an added option nothing built follows can go, so built options keep their place (crm/aiHistory.ts links them by position).
  const canRemove = (i: number) => {
    if (!plan || plan.options[i]?.tier !== 'custom' || plan.options.length < 2) return false;
    const saved = setId && setHome.current === project.id ? sets.find((x) => x.id === setId) : null;
    return !saved?.options.slice(i).some((o) => o.designId);
  };
  const removeOption = (i: number) => {
    setPlan((p) => (p ? { ...p, options: p.options.filter((_, j) => j !== i) } : p));
    setInclude((s) => s.filter((_, j) => j !== i));
  };

  const reviewedSet = setId && setHome.current === project.id ? sets.find((x) => x.id === setId) ?? null : null;

  /** What became of an option already built from the set under review. */
  const builtNote = (i: number): BuiltNote | null => {
    const was = reviewedSet?.options[i];
    if (!plan || !was?.designId || was.tier !== plan.options[i]?.tier) return null;
    const name = was.designName || 'a design option';
    const state = builtNow.states.get(was.designId);
    if (state === 'live') return { tone: 'ok', text: `Built as “${name}”. Tick Build for another copy.`, onOpen: () => void openDesign(was.designId as string) };
    return {
      tone: 'warn',
      text: state === 'trash' ? `Built as “${name}”, now in the Trash. Restore it from Saved, or build a new one.` : `Built as “${name}”, which was deleted. Tick Build to make it again.`,
    };
  };

  /** Ideas not in the set yet, for "Also worth a look". */
  const moreIdeas = (() => {
    if (!plan) return [];
    const used = new Set(plan.options.map((o) => o.name.toLowerCase()));
    for (const p of picked) used.add(p.name.toLowerCase());
    const seen = new Set<string>();
    return [...aiIdeas, ...starters].filter((i) => !used.has(i.name.toLowerCase()) && (seen.has(i.id) ? false : (seen.add(i.id), true))).slice(0, 8);
  })();
  const canStart = mode === 'edit' ? input.trim().length > 3 : pickedTiers.length > 0;

  const foot = (() => {
    if (busy)
      return (
        <>
          <span className="grow muted">{status}</span>
          <Button variant="danger" icon={<Square size={13} />} onClick={() => abort.current?.abort()}>
            Stop
          </Button>
        </>
      );
    if (phase === 'review')
      return (
        <>
          <Button onClick={() => setPhase('input')}>Back</Button>
          {reviewedSet && (
            <span className="muted" style={{ fontSize: 12 }}>
              <Check size={12} style={{ verticalAlign: -1 }} /> Saved with this design
            </span>
          )}
          <span className="grow" />
          <Button variant="primary" icon={<Wrench size={14} />} onClick={() => void buildOptions()} disabled={!include.some(Boolean) || !!remixing}>
            Build {include.filter(Boolean).length} option{include.filter(Boolean).length === 1 ? '' : 's'}
          </Button>
        </>
      );
    if (phase === 'done')
      return (
        <>
          <Button onClick={() => (setPhase('input'), setLog([]))}>{mode === 'edit' ? 'Another change' : 'Start over'}</Button>
          <Button icon={<History size={14} />} onClick={() => (setPhase('input'), setLog([]), setHistoryTab(mode === 'edit' ? 'edits' : 'options'), setMode('history'))}>
            Saved
          </Button>
          <span className="grow" />
          <Button variant="primary" onClick={onClose}>
            Done
          </Button>
        </>
      );
    if (mode === 'history')
      return (
        <>
          <span className="grow muted" style={{ fontSize: 12 }}>
            Kept with this design and synced to your other devices.
          </span>
          <Button onClick={onClose}>Close</Button>
        </>
      );
    return (
      <>
        <span className="grow muted" style={{ fontSize: 12 }}>
          Gemini · {modelOrder().join(' → ')} · layout: {modelOrder(BUILD_MODEL)[0]}
        </span>
        <Button onClick={onClose}>Cancel</Button>
        <Button variant="primary" icon={<Sparkles size={14} />} disabled={!canStart} onClick={() => void (mode === 'edit' ? applyEdit() : makePlan())}>
          {mode === 'edit' ? 'Apply changes' : `Create ${wantedCount(pickedTiers, perTier)} options${picked.length ? ` from ${picked.length} idea${picked.length === 1 ? '' : 's'}` : ''}`}
        </Button>
      </>
    );
  })();

  const savedCount = sets.length + edits.length;

  if (showing) {
    return (
      <OptionSetShowcase
        set={showing}
        propertyName={project.info.address || project.name}
        clientName={clientName}
        onOpenDesign={(id) => void openDesign(id)}
        onClose={() => setShowing(null)}
      />
    );
  }

  return (
    <Modal title="Design with AI" wide canClose={!busy} onClose={onClose} foot={foot}>
      <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
        {phase === 'input' && (
          <Segmented
            layoutId="ai-mode-pill"
            value={mode}
            onChange={setMode}
            options={[
              { value: 'proposals', label: 'Proposal options', title: 'Pick ideas and draft Good / Better / Best options for the client' },
              { value: 'edit', label: 'Edit this design', title: 'Apply a change request to the open design' },
              { value: 'history', label: `Saved${savedCount ? ` (${savedCount})` : ''}`, title: 'Every set of options and every AI edit made on this design' },
            ]}
          />
        )}
        <ViewTransition viewKey={phase === 'input' ? `input:${mode}` : phase}>
        <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
        {phase === 'input' && (
          <>
            {mode === 'edit' && (
              <div className="muted" style={{ fontSize: 12.5, lineHeight: 1.45 }}>
                Gemini edits the open design with the same tools as the Claude connector. The whole change is one undo step (⌘Z).
              </div>
            )}
            {mode === 'proposals' && latest && (
              <div className="ll-form-group" style={{ flexDirection: 'row', alignItems: 'center', gap: 10, padding: '10px 12px', fontSize: 12.5 }}>
                <History size={15} style={{ flexShrink: 0 }} />
                <span className="grow" style={{ lineHeight: 1.4 }}>
                  <b>
                    {sets.length} saved set{sets.length === 1 ? '' : 's'} of options
                  </b>
                  {' · latest '}
                  {setTitle(latest)}.{' '}
                  <span className="muted">{latest.brief.length > 140 ? `${latest.brief.slice(0, 140)}…` : latest.brief}</span>
                </span>
                <Button small icon={<MonitorPlay size={13} />} onClick={() => setShowing(latest)}>
                  Show client
                </Button>
                <Button small onClick={() => openSet(latest)}>
                  Open
                </Button>
                {sets.length > 1 && (
                  <Button small variant="ghost" onClick={() => (setHistoryTab('options'), setMode('history'))}>
                    All
                  </Button>
                )}
              </div>
            )}
            {mode === 'proposals' && (
              <IdeaBoard
                ideas={allIdeas}
                picked={picked.map((i) => i.id)}
                onToggle={togglePick}
                loading={ideasBusy}
                note={ideasNote}
                onMore={() => void askIdeas(true)}
                onClearPicks={() => setPicked([])}
                tiers={wantedCount(pickedTiers, perTier)}
                style={style}
              />
            )}
            {mode === 'history' && (
              <>
                <Segmented
                  layoutId="ai-history-pill"
                  value={historyTab}
                  onChange={setHistoryTab}
                  options={[
                    { value: 'options', label: `Proposal options (${sets.length || sourceSets?.sets.length || 0})` },
                    { value: 'edits', label: `AI edits (${edits.length})` },
                  ]}
                />
                <ViewTransition viewKey={historyTab}>
                  <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
                {historyTab === 'options' &&
                  (sets.length || !sourceSets?.sets.length ? (
                    <SavedOptionSets
                      sets={sets}
                      currentDesignId={project.id}
                      onOpen={openSet}
                      onPresent={setShowing}
                      onOpenDesign={(id) => void openDesign(id)}
                      onRename={renameSet}
                      onRemove={removeSet}
                      onRestore={(id) => void restoreBuilt(id)}
                      onRebuild={(set, i) => openSet(set, i)}
                    />
                  ) : (
                    <>
                      <div className="muted" style={{ fontSize: 12.5, lineHeight: 1.45, display: 'flex', gap: 8, alignItems: 'center' }}>
                        <span className="grow">
                          This design was built from options drafted on “{sourceSets.name}”. To draft more or build another, open that design.
                        </span>
                        <Button small icon={<FolderOpen size={13} />} onClick={() => void openDesign(sourceSets.id)}>
                          Open “{sourceSets.name}”
                        </Button>
                      </div>
                      <SavedOptionSets readOnly sets={sourceSets.sets} currentDesignId={project.id} onPresent={setShowing} onOpenDesign={(id) => void openDesign(id)} onRestore={(id) => void restoreBuilt(id)} />
                    </>
                  ))}
                {historyTab === 'edits' && (
                  <SavedAiEdits
                    edits={edits}
                    onReuse={(text) => (setInput(text), setMode('edit'))}
                    onGoBack={(e) => void goBackBefore(e)}
                    onRemove={removeEdit}
                  />
                )}
                  </div>
                </ViewTransition>
                {status && <div className="muted">{status}</div>}
              </>
            )}
            {mode !== 'history' && (
            <label style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
              <span style={{ fontWeight: 600 }}>{mode === 'proposals' ? 'What does the client want?' : 'What should change?'}</span>
              <textarea
                className="input"
                rows={mode === 'proposals' ? 4 : 7}
                value={input}
                autoFocus={mode === 'edit'}
                onChange={(e) => setInput(e.target.value)}
                placeholder={
                  mode === 'proposals'
                    ? 'In their words: how they use the yard, must-haves, style, plants they love or hate, kids or pets, problem spots, timeline… (saved as the client\'s requirements)'
                    : 'e.g. Make the patio 4 ft deeper, swap the pavers for flagstone, and add a fire pit with four chairs.'
                }
              />
            </label>
            )}
            {mode === 'edit' && edits[0] && (
              <div style={{ display: 'flex', gap: 10, alignItems: 'center', fontSize: 12.5 }}>
                <History size={14} style={{ flexShrink: 0 }} />
                <span className="grow muted" style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                  Last AI edit: “{edits[0].request}”
                </span>
                <Button small variant="ghost" onClick={() => (setHistoryTab('edits'), setMode('history'))}>
                  All {edits.length} saved
                </Button>
              </div>
            )}
            {mode === 'proposals' && <VibeChips input={input} onChange={setInput} />}
            {mode === 'proposals' && (
              <StyleCards style={style} onStyle={setStyle} tiers={tiers} onTier={(t, v) => setTiers((s) => ({ ...s, [t]: v }))} budget={budget} perTier={perTier} onPerTier={setPerTier} />
            )}
            {mode === 'proposals' && (
              <div className="muted" style={{ fontSize: 11.5, lineHeight: 1.4 }}>
                Each option is built on its own copy of “{project.name}”, so this design stays as the “before”.
              </div>
            )}
          </>
        )}

        {phase === 'planning' && (
          <div className="ai-section">
            <div className="muted">{status || 'Drafting options…'}</div>
            <div className="ai-option-grid">
              {pickedTiers.flatMap((t) => Array.from({ length: t === 'custom' ? 1 : perTier }, (_, g) => [t, g] as const)).map(([t, g]) => (
                <div key={`${t}${g}`} className="ai-option" style={{ ['--tier' as string]: TIER_COLOR_OF[t], minHeight: 150 }}>
                  <div className="ai-option-band" />
                  <span className="ai-option-tier" style={{ paddingTop: 6 }}>{TIER_LABEL[t]}</span>
                  <span className="ai-shimmer-line" style={{ width: '60%', height: 14 }} />
                  <span className="ai-shimmer-line" style={{ width: '35%', height: 18 }} />
                  <span className="ai-shimmer-line" style={{ width: '90%' }} />
                  <span className="ai-shimmer-line" style={{ width: '80%' }} />
                </div>
              ))}
            </div>
          </div>
        )}

        {phase === 'review' && plan && (
          <>
            {reviewedSet && (
              <div style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: 12.5 }}>
                <History size={14} />
                <span className="grow muted">
                  {setTitle(reviewedSet)} · kept with this design, with your edits. Untick Build on any you don't want built now.
                </span>
                <Button small icon={<MonitorPlay size={13} />} onClick={() => setShowing({ ...reviewedSet, brief: plan.brief, options: plan.options.map((o, j) => ({ ...reviewedSet.options[j], ...o })) })}>
                  Show client
                </Button>
              </div>
            )}
            <div className="ai-brief">
              <b>Brief.</b> {plan.brief}
              {plan.style && <div className="muted" style={{ fontSize: 12, marginTop: 4 }}>{STYLE_LABEL[plan.style].note}. Click any name, price or line to change it, or remix an option with AI.</div>}
            </div>
            <OptionBoard
              plan={plan}
              include={include}
              onInclude={(i, v) => setInclude((s) => s.map((x, j) => (j === i ? v : x)))}
              onEdit={editOption}
              onRemix={(i, how) => void remix(i, how)}
              remixing={remixing}
              canRemove={canRemove}
              onRemove={removeOption}
              built={builtNote}
            />
            <MoreIdeas
              ideas={moreIdeas}
              onAdd={addIdea}
              full={plan.options.length >= MAX_OPTIONS}
              loading={ideasBusy}
              onMore={() => void askIdeas(true)}
            />
          </>
        )}

        {phase === 'building' && progress.length > 0 && (
          <div className="ai-progress">
            {progress.map((x, i) => (
              <span key={i} className={`ai-progress-step ${x.state}`}>
                {x.state === 'ok' ? <Check size={12} color="#2f9e44" /> : x.state === 'err' ? <AlertTriangle size={12} color="#e03131" /> : x.state === 'now' ? <Sparkles size={12} /> : null}
                {x.name}
              </span>
            ))}
          </div>
        )}

        {(phase === 'building' || (phase === 'done' && log.length > 0)) && (
          <div
            ref={logRef}
            style={{ maxHeight: 280, overflow: 'auto', fontSize: 12.5, lineHeight: 1.5, background: 'rgba(127,127,127,0.08)', borderRadius: 6, padding: 8, whiteSpace: 'pre-wrap' }}
          >
            {log.map((l) => (
              <div key={l.id} style={{ color: l.tone === 'err' ? '#e03131' : l.tone === 'ok' ? '#2f9e44' : undefined, fontWeight: l.tone === 'ok' ? 600 : undefined, margin: l.tone === 'say' ? '6px 0' : undefined }}>
                {l.tone === 'say' ? (
                  <Markdown text={l.text} />
                ) : (
                  <>
                    {l.tone === 'info' ? '· ' : ''}
                    {l.text}
                  </>
                )}
              </div>
            ))}
            {phase === 'building' && <div className="muted">…</div>}
          </div>
        )}

        {phase === 'done' && mode === 'proposals' && built.length > 0 && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
            <b>Options from “{beforeName.current}”</b>
            {built.map((b) => (
              <div key={b.id} style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                {b.error ? <AlertTriangle size={14} color="#e03131" /> : <Check size={14} color="#2f9e44" />}
                <span className="grow">
                  {b.name}
                  {b.error && <span style={{ color: '#e03131', fontSize: 12 }}> — not finished (the copy may be incomplete)</span>}
                </span>
                <Button small icon={<FolderOpen size={13} />} onClick={() => void openDesign(b.id)} disabled={project.id === b.id}>
                  {project.id === b.id ? 'Open now' : 'Open'}
                </Button>
              </div>
            ))}
            <div className="muted" style={{ fontSize: 12 }}>Each option is in your projects with its tier set, ready for Proposal Studio.</div>
          </div>
        )}

        {phase === 'done' && mode === 'edit' && noGoBack && (
          <div className="muted" style={{ display: 'flex', gap: 6, alignItems: 'flex-start', fontSize: 13 }}>
            <AlertTriangle size={15} style={{ flexShrink: 0, marginTop: 2 }} /> A copy from before this edit couldn't be saved to your account, so Saved won't offer Go back for it. Undo (⌘Z) still reverses the whole edit.
          </div>
        )}

        {error && (
          <div style={{ color: 'var(--danger)', display: 'flex', gap: 6, alignItems: 'flex-start', fontSize: 13 }}>
            <AlertTriangle size={15} style={{ flexShrink: 0, marginTop: 2 }} /> {error}
          </div>
        )}
        </div>
        </ViewTransition>
      </div>
    </Modal>
  );
}
